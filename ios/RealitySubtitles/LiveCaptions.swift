import AVFoundation
import Combine
import Foundation
import WhisperKit

// The capture callback appends while the decoder reads on a separate task.
nonisolated final class LiveWindow: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var overflow = false
    private var voiceEnd = 0
    private var offset = 0
    static let rate = 16_000
    static let capacity = rate * 30

    func append(_ input: [Float], voiced: Bool = true) {
        lock.withLock {
            guard !overflow else { return }
            guard samples.count + input.count <= Self.capacity else {
                overflow = true
                return
            }
            samples.append(contentsOf: input)
            if voiced { voiceEnd = offset + samples.count }
        }
    }

    func snapshot(after end: Int) throws -> (audio: [Float], offset: Int, trailingSilence: Int)? {
        try lock.withLock {
            if overflow { throw WindowError.overloaded }
            guard offset + samples.count - end >= Self.rate else { return nil }
            if voiceEnd <= offset {
                let stale = max(0, samples.count - Self.rate / 2)
                samples.removeFirst(stale)
                offset += stale
                return nil
            }
            return (samples, offset, offset + samples.count - voiceEnd)
        }
    }

    func consume(_ count: Int) {
        lock.withLock {
            let length = min(max(0, count), samples.count)
            samples.removeFirst(length)
            offset += length
        }
    }

    enum WindowError: LocalizedError {
        case overloaded
        var errorDescription: String? { "Cihaz konuşmaya yetişemedi. Tiny modeliyle yeniden başlatabilirsiniz." }
    }
}

@MainActor
final class LiveCaptions: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var recording = false
    @Published private(set) var status = ""
    @Published private(set) var partial = ""
    @Published private(set) var lines: [String] = []
    var text: String { (lines + (partial.isEmpty ? [] : [partial])).joined(separator: "\n") }
    private var task: Task<Void, Never>?
    private var capture: AudioProcessor?
    private var prepared: (WhisperModel, WhisperKit)?
    private var generation = 0

    func start(model: WhisperModel, permission: @escaping () async -> Bool = { await AudioProcessor.requestRecordPermission() },
               onAllowed: @escaping () -> Void) {
        guard !active else { return }
        active = true
        generation += 1
        let id = generation
        status = "Mikrofon izni bekleniyor…"
        let previousTask = task
        task = Task {
            // A cancelled decode may still be using the cached model.
            await previousTask?.value
            guard generation == id else { return }
            guard await permission() else {
                if generation == id { stop(); status = "Ayarlar’dan mikrofon erişimini açın." }
                return
            }
            guard generation == id else { return }
            onAllowed()
            status = "Türkçe model hazırlanıyor…"
            do {
                if prepared?.0 != model {
                    prepared = nil
                    // Let an in-flight load finish so a rapid resume can reuse it.
                    try await Task<Void, Error> {
                        let kit = try await WhisperKit(WhisperKitConfig(model: model.modelName, load: true, download: true))
                        prepared = (model, kit)
                    }.value
                }
                guard generation == id, let kit = prepared?.1 else { return }
                let window = LiveWindow()
                let input = AudioProcessor()
                capture = input
                try input.startRecordingLive(callback: Self.callback(input, window))
                recording = true
                status = ""
                var end = 0
                while generation == id {
                    try await Task.sleep(for: .milliseconds(200))
                    guard let snapshot = try window.snapshot(after: end) else { continue }
                    end = snapshot.offset + snapshot.audio.count
                    let results: [TranscriptionResult] = try await kit.transcribe(audioArray: snapshot.audio,
                        decodeOptions: DecodingOptions(task: .transcribe, language: "tr", detectLanguage: false, skipSpecialTokens: true))
                    guard generation == id else { return }
                    let segments = results.flatMap(\.segments)
                    // Keep the trailing hypothesis for the next overlapping decode.
                    let consumed = apply(segments, sampleCount: snapshot.audio.count,
                                         trailingSilence: snapshot.trailingSilence)
                    window.consume(consumed)
                }
            } catch {
                if generation == id { stop(); status = error.localizedDescription }
            }
        }
    }

    // Return the prefix represented by committed text, in samples of this snapshot.
    func apply(_ segments: [TranscriptionSegment], sampleCount: Int, trailingSilence: Int) -> Int {
        if !segments.isEmpty && trailingSilence >= LiveWindow.rate {
            update(confirmed: segments.map(\.text), pending: "")
            return sampleCount
        }

        var consumed = 0
        let duration = Float(sampleCount) / Float(LiveWindow.rate)
        let mature = sampleCount >= LiveWindow.rate * 15
        let candidates = mature ? segments[...] : segments.dropLast()
        let confirmed = candidates.prefix { segment in
            guard segment.end.isFinite, segment.end >= 0, segment.end <= duration else { return false }
            let end = Int(segment.end * Float(LiveWindow.rate))
            guard end > consumed else { return false }
            consumed = end
            return true
        }
        update(confirmed: confirmed.map(\.text), pending: segments.dropFirst(confirmed.count).map(\.text).joined())
        if mature && consumed == 0 { return sampleCount - LiveWindow.rate }
        return consumed
    }

    nonisolated private static func callback(_ processor: AudioProcessor, _ window: LiveWindow) -> ([Float]) -> Void {
        { [weak processor] buffer in
            window.append(buffer, voiced: (processor?.audioEnergy.last?.rel ?? 0) > 0.3)
            // WhisperKit appends before calling us on the same capture thread.
            processor?.purgeAudioSamples(keepingLast: 0)
            if let processor, processor.audioEnergy.count > 20 { processor.audioEnergy.removeFirst() }
        }
    }

    func update(confirmed: [String], pending: String) {
        for text in confirmed { commit(text) }
        let trimmed = pending.trimmingCharacters(in: .whitespacesAndNewlines)
        if partial != trimmed { partial = trimmed }
    }

    private func commit(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { lines.append(trimmed) }
    }

    func stop(message: String = "") {
        generation += 1
        task?.cancel()
        capture?.stopRecording()
        if capture != nil { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        capture = nil
        commit(partial)
        partial = ""
        active = false
        recording = false
        status = message
    }
}
