import AVFoundation
import Speech

// AudioProcessor supplies 16 kHz mono floats, which are also the caption timeline units.
nonisolated final class AppleSpeechInput {
    enum FormatError: Error { case unavailable, allocation, conversion }
    private let source: AVAudioFormat
    private let target: AVAudioFormat
    private let converter: AVAudioConverter

    init(for module: DictationTranscriber, detector: SpeechDetector? = nil,
         fixedFormat: AVAudioFormat? = nil) async throws {
        let preferred = await module.availableCompatibleAudioFormats.first
        let target: AVAudioFormat?
        if let fixedFormat {
            target = fixedFormat
        } else if let detector {
            target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module, detector], considering: preferred)
        } else { target = preferred }
        guard let source = AVAudioFormat(standardFormatWithSampleRate: Double(LiveWindow.rate), channels: 1),
              let target,
              let converter = AVAudioConverter(from: source, to: target) else {
            throw FormatError.unavailable
        }
        self.source = source
        self.target = target
        self.converter = converter
    }

    var analyzerSampleRate: Double { target.sampleRate }
    var analyzerChannels: UInt32 { target.channelCount }
    var analyzerFormat: AVAudioFormat { target }

    func prepare(_ analyzer: SpeechAnalyzer) async throws {
        try await analyzer.prepareToAnalyze(in: target)
    }

    func convert(_ samples: [Float]) throws -> AnalyzerInput {
        AnalyzerInput(buffer: try convertPCM(samples))
    }

    // Keep the actual converted buffer available for test-only quantization audits.
    func convertPCM(_ samples: [Float]) throws -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(samples.count)
        guard let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: frames),
              let channel = input.floatChannelData?[0] else { throw FormatError.allocation }
        input.frameLength = frames
        channel.update(from: samples, count: samples.count)
        if source == target { return input }
        let capacity = AVAudioFrameCount(ceil(Double(frames) * target.sampleRate / source.sampleRate)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            throw FormatError.allocation
        }
        var error: NSError?
        var supplied = false
        let status = converter.convert(to: output, error: &error) { _, state in
            state.pointee = supplied ? .noDataNow : .haveData
            if supplied { return nil }
            supplied = true
            return input
        }
        if let error { throw error }
        guard status != .error, output.frameLength > 0 else { throw FormatError.conversion }
        return output
    }
}

// Use the capture clock so a long silence or a stalled microphone cannot trigger a flush.
nonisolated struct AppleResultMonitor {
    private var pendingSince: Int?
    private var lastRequest = 0
    private var lastResult = 0

    mutating func needsFinalization(captured: Int, voiceEnd: Int, resultEnd: Int) -> Bool {
        if resultEnd > lastResult {
            lastResult = resultEnd
            pendingSince = nil
        }
        guard voiceEnd > max(lastResult, lastRequest) else {
            pendingSince = nil
            return false
        }
        guard let since = pendingSince else {
            pendingSince = captured
            return false
        }
        guard captured - since >= 3 * LiveWindow.rate else { return false }
        lastRequest = captured
        pendingSince = nil
        return true
    }
}

nonisolated struct AppleCaptionUpdates {
    private var drafts: [(range: Range<Int>, text: String)] = []
    private var committedEnd = 0
    private var nextID = 0
    private(set) var audioEnd = 0

    mutating func receive(_ text: String, range: Range<Int>?, final: Bool) -> CaptionStabilizer.Update? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range, !range.isEmpty, range.lowerBound >= 0 else {
            // An untimed first hypothesis can be shown, but cannot supply an SRT cue.
            guard nextID == 0, drafts.isEmpty, !words.isEmpty else { return nil }
            return .init(finalized: [], stable: "", provisional: words, resolvedSamples: 0, unrecognizedSamples: 0)
        }
        guard range.lowerBound >= committedEnd else { return nil }
        audioEnd = max(audioEnd, range.upperBound)
        let previous = drafts.map(\.text).joined(separator: " ").split(whereSeparator: \.isWhitespace)
        drafts.removeAll { $0.range.overlaps(range) || (final && $0.range.upperBound <= range.lowerBound) }
        var finalized: [CaptionStabilizer.Finalized] = []
        if final {
            committedEnd = range.upperBound
            if !words.isEmpty {
                finalized.append(.init(id: nextID, text: words, samples: range))
                nextID += 1
            }
        } else if !words.isEmpty {
            drafts.append((range, words))
            drafts.sort { $0.range.lowerBound < $1.range.lowerBound }
        }
        let provisional = drafts.map(\.text).joined(separator: " ")
        // Only confirm whole words shared by successive hypotheses. The trailing
        // token may still be growing, even when two callbacks agree on it.
        let tokens = provisional.split(whereSeparator: \.isWhitespace)
        let agreed = final ? 0 : zip(previous, tokens.dropLast()).prefix { $0 == $1 }.count
        return .init(finalized: finalized, stable: tokens.prefix(agreed).joined(separator: " "), provisional: provisional,
                     resolvedSamples: 0, unrecognizedSamples: 0, draftStartSample: drafts.first?.range.lowerBound)
    }
}
