import Foundation
import WhisperKit

/// Experimental word-aligned commits: never infer word timing from a segment.
nonisolated enum WhisperStreamingPolicy: String, Sendable {
    case segmentAgreement
    case timedWordGroups
    case adaptiveCadence
    case contextualWordGroups
    case windowAwareCadence
    case boundedDecoderRetries
    case confidenceAwareRetries

    /// Keep the first decode and pause trigger unchanged; back off only after expensive decodes.
    func minimumNewSamples(lastDecodeSeconds: Double, rate: Int) -> Int {
        guard self == .adaptiveCadence, lastDecodeSeconds.isFinite else { return rate }
        return Int((min(3, max(1, lastDecodeSeconds)) * Double(rate)).rounded(.up))
    }

    func decodeOptions(promptTokens: [Int]? = nil, reachedSilenceEndpoint: Bool = false, confidentPreviousWindows: Bool = false) -> DecodingOptions {
        var options = DecodingOptions(task: .transcribe, language: "tr", detectLanguage: false,
              skipSpecialTokens: true, wordTimestamps: self == .timedWordGroups || self == .contextualWordGroups,
              promptTokens: self == .contextualWordGroups ? promptTokens : nil)
        // Preserve the full retry budget at the existing silence endpoint.
        if !reachedSilenceEndpoint && (self == .boundedDecoderRetries || (self == .confidenceAwareRetries && confidentPreviousWindows)) {
            options.temperatureFallbackCount = 2
        }
        return options
    }

    func hypotheses(_ segments: [TranscriptionSegment]) -> [CaptionStabilizer.Hypothesis] {
        segments.flatMap { segment in
            let fallback = CaptionStabilizer.Hypothesis(start: segment.start, end: segment.end, text: segment.text)
            guard self == .timedWordGroups || self == .contextualWordGroups, let words = segment.words, !words.isEmpty else { return [fallback] }
            // Word text must reproduce the segment exactly apart from whitespace.
            func normalized(_ text: String) -> String {
                text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
            guard normalized(words.map(\.word).joined()) == normalized(segment.text) else { return [fallback] }
            var previousEnd = segment.start
            for word in words {
                guard word.start.isFinite, word.end.isFinite,
                      word.start >= previousEnd, word.end > word.start,
                      word.end <= segment.end,
                      word.word.split(whereSeparator: \.isWhitespace).count == 1
                else { return [fallback] }
                previousEnd = word.end
            }
            // Keep phrases readable while permitting agreement before a long segment ends.
            return stride(from: 0, to: words.count, by: 4).map { start in
                let group = words[start..<min(start + 4, words.count)]
                return .init(start: group.first!.start, end: group.last!.end,
                             text: normalized(group.map(\.word).joined()))
            }
        }
    }
}

/// Only finalized text may enter the bounded prompt; reset after a silence or a discontinuity.
nonisolated struct WhisperCommitContext {
    private var words: [String] = []
    private var nextOffset: Int?

    mutating func record(_ update: CaptionStabilizer.Update, offset: Int, trailingSilence: Int, rate: Int) {
        if trailingSilence >= rate || update.unrecognizedSamples > 0 {
            self = .init()
            return
        }
        guard !update.finalized.isEmpty else { return }
        if nextOffset != offset { words = [] }
        words += update.finalized.flatMap { $0.text.split(whereSeparator: \.isWhitespace).map(String.init) }
        words = Array(words.suffix(16))
        nextOffset = offset + update.resolvedSamples
    }

    func text(at offset: Int) -> String? {
        guard nextOffset == offset, !words.isEmpty else { return nil }
        return words.joined(separator: " ")
    }
}


// A conservative, session-local gate. Scores are model diagnostics, not calibrated
// probabilities of a correct transcript or a measurement of ambient SNR.
nonisolated struct WhisperRetryConfidence {
    private var previousOffset: Int?
    private var previousEnd: Int?
    private var consecutive = 0

    mutating func observe(_ segments: [TranscriptionSegment], offset: Int, count: Int,
                          resolvedSamples: Int, trailingSilence: Int, rate: Int) {
        guard count > 0, resolvedSamples == 0, trailingSilence < rate,
              !segments.isEmpty, segments.allSatisfy(Self.confident)
        else { self = .init(); return }
        let end = offset + count
        let contiguous = previousOffset == offset && previousEnd.map { end > $0 && end - $0 <= 2 * rate } == true
        consecutive = contiguous ? min(2, consecutive + 1) : 1
        previousOffset = offset
        previousEnd = end
    }

    func permitsReducedBudget(offset: Int, count: Int, rate: Int) -> Bool {
        guard consecutive == 2, previousOffset == offset, let previousEnd else { return false }
        let end = offset + count
        return end > previousEnd && end - previousEnd <= 2 * rate
    }

    static func confident(_ segment: TranscriptionSegment) -> Bool {
        !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !segment.tokens.isEmpty &&
        segment.avgLogprob.isFinite && (-0.8...0).contains(segment.avgLogprob) &&
        segment.noSpeechProb.isFinite && (0...0.35).contains(segment.noSpeechProb) &&
        segment.compressionRatio.isFinite && segment.compressionRatio > 0 && segment.compressionRatio <= 2 &&
        segment.temperature.isFinite && (0...0.2).contains(segment.temperature)
    }
}
