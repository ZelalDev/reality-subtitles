import AVFoundation
import Combine
import Foundation
import OSLog
import Speech
import WhisperKit

// The capture callback appends while the decoder reads on a separate task.
nonisolated final class LiveWindow: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var rejected = 0
    private var closed = false
    private var voiceEnd = 0
    private var observedAt: TimeInterval?
    private var offset = 0
    static let rate = 16_000
    static let capacity = rate * 30

    func append(_ input: [Float], voiced: Bool = true) {
        lock.withLock {
            guard !closed else { return }
            if !input.isEmpty { observedAt = ProcessInfo.processInfo.systemUptime }
            guard rejected == 0, input.count <= Self.capacity - samples.count else {
                rejected += input.count
                return
            }
            samples.append(contentsOf: input)
            if voiced { voiceEnd = offset + samples.count }
        }
    }

    var capturePosition: (captured: Int, voiceEnd: Int) {
        lock.withLock { (offset + samples.count, voiceEnd) }
    }

    func feedback(after completedEnd: Int) -> AdaptiveFeedback.Audio? {
        lock.withLock {
            guard let observedAt, !closed else { return nil }
            return .init(observedAt: observedAt,
                         quietDuration: Double(offset + samples.count - voiceEnd) / Double(Self.rate),
                         pendingVoice: Double(max(0, voiceEnd - completedEnd)) / Double(Self.rate))
        }
    }

    func snapshot(after end: Int, minimumNewSamples: Int = LiveWindow.rate, windowAware: Bool = false) throws -> (audio: [Float], offset: Int, trailingSilence: Int)? {
        try lock.withLock {
            if rejected > 0 { throw WindowError.overloaded }
            let newSamples = offset + samples.count - end
            let silence = offset + samples.count - voiceEnd
            let reachedPause = voiceEnd > offset && end < voiceEnd + Self.rate && silence >= Self.rate
            // Growing unresolved windows are expensive to decode again. Keep all PCM and
            // preserve the one-second pause trigger; only throttle redundant requests.
            let threshold = windowAware && samples.count >= 6 * Self.rate
                ? max(minimumNewSamples, min(4 * Self.rate, samples.count / 4))
                : minimumNewSamples
            guard newSamples >= max(1, threshold) || reachedPause else { return nil }
            if voiceEnd <= offset {
                let stale = max(0, samples.count - Self.rate / 2)
                samples.removeFirst(stale)
                offset += stale
                return nil
            }
            return (samples, offset, offset + samples.count - voiceEnd)
        }
    }

    // Called after the tap is removed and any in-flight decode has consumed
    // its confirmed prefix. Include even a sub-second tail, without padding.
    func finalSnapshot() throws -> (audio: [Float], offset: Int, trailingSilence: Int)? {
        try lock.withLock {
            if rejected > 0 { throw WindowError.overloaded }
            guard !closed, voiceEnd > offset else { return nil }
            closed = true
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

    func finish() -> (unresolved: Int, rejected: Int) {
        lock.withLock {
            closed = true
            let unresolved = voiceEnd > offset ? samples.count : 0
            samples.removeAll()
            return (unresolved, rejected)
        }
    }

    enum WindowError: LocalizedError {
        case overloaded
        var errorDescription: String? { "Altyazılar yetişemedi. Tekrar denemek için Başlat’a dokunun." }
    }
}

@MainActor
final class LiveCaptions: ObservableObject {
    enum Engine: String {
        case appleSpeech = "Apple Speech"
        case whisper = "Whisper"
    }

    @Published private(set) var active = false
    @Published private(set) var recordingEngine: Engine?
    var recording: Bool { recordingEngine != nil }
    @Published private(set) var status = ""
    @Published private(set) var partial = ""
    @Published private(set) var lines: [String] = []
    var text: String { (lines + (partial.isEmpty ? [] : [partial])).joined(separator: "\n") }
    private var task: Task<Void, Never>?
    @Published private(set) var isFinishing = false
    private var finishTimeout: Task<Void, Never>?
    private var capture: AudioProcessor?
    private let stereo = StereoCapture()
    private var requestedDirection = false
    var directionAvailable: Bool? { recording && requestedDirection ? stereo.available : nil }
    func soundSide(at time: Double) -> SoundSide? { stereo.side(at: time) }

    private func startInput(_ processor: AudioProcessor, callback: @escaping ([Float]) -> Void) throws {
        requestedDirection = UserDefaults.standard.bool(forKey: "realitySubtitles.soundDirection")
        if requestedDirection && stereo.start(processor, callback: callback) { return }
        // Install the callback before the engine can deliver mid-sentence audio.
        try processor.setupAudioSessionForDevice()
        processor.audioBufferCallback = callback
        processor.audioEngine = try processor.setupEngine()
    }
    private var window: LiveWindow?
    private var appleAnalyzer: SpeechAnalyzer?
    private var appleMonitor: Task<Void, Never>?
    private var appleLocale: Locale?
    private var warmup: Task<ReadyApple?, Never>?

    @MainActor
    private final class ReadyApple {
        let locale: Locale
        let module: DictationTranscriber
        let analyzer: SpeechAnalyzer
        let adapter: AppleSpeechInput

        init(locale: Locale) async throws {
            self.locale = locale
            let module = LiveCaptions.appleModule(locale)
            self.module = module
            analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .whileInUse))
            adapter = try await AppleSpeechInput(for: module)
            try await adapter.prepare(analyzer)
        }
    }

    // Only warm installed assets. Do not open an audio session or request permission.
    func warmUpIfIdle() {
        guard !active, warmup == nil, AVAudioApplication.shared.recordPermission == .granted else { return }
        let previous = task
        warmup = Task {
            await previous?.value
            guard !Task.isCancelled,
                  let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "tr-TR")),
                  await DictationTranscriber.installedLocales.contains(locale),
                  !Task.isCancelled else { return nil }
            return try? await ReadyApple(locale: locale)
        }
    }

    func cancelWarmup() {
        warmup?.cancel()
        warmup = nil
    }
    private var appleStream: AsyncThrowingStream<AnalyzerInput, Error>.Continuation?
    private var completedEnd = 0
    var feedbackAudio: AdaptiveFeedback.Audio? { recording ? window?.feedback(after: completedEnd) : nil }
    private var stabilizer = CaptionStabilizer()
    private var commitContext = WhisperCommitContext()
    private var retryConfidence = WhisperRetryConfidence()
    private let whisperPolicy: WhisperStreamingPolicy
    private let experimentalAppleOnsetPolicy: AppleSpeechOnsetGate.Policy?

    init(whisperPolicy: WhisperStreamingPolicy = .segmentAgreement, experimentalAppleOnsetPolicy: AppleSpeechOnsetGate.Policy? = nil) {
        self.whisperPolicy = whisperPolicy
        self.experimentalAppleOnsetPolicy = experimentalAppleOnsetPolicy
    }
    private var sessionID = 0
    private var sequence = 0
    private let events = PassthroughSubject<CaptionEvent, Never>()
    var captionEvents: AnyPublisher<CaptionEvent, Never> { events.eraseToAnyPublisher() }
    private var prepared: (WhisperModel, WhisperKit)?
    private var generation = 0
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "RealitySubtitles", category: "LiveCaptions")

    func start(model: WhisperModel, movie: CaptionMovie? = nil, permission: @escaping () async -> Bool = { await AudioProcessor.requestRecordPermission() },
               onAllowed: @escaping () -> Void) {
        guard !active else { return }
        active = true
        generation += 1
        let id = generation
        sessionID = id
        sequence = 0
        stabilizer = CaptionStabilizer()
        commitContext = WhisperCommitContext()
        retryConfidence = WhisperRetryConfidence()
        lines = []
        partial = ""
        emit(.started)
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
            status = "Altyazılar hazırlanıyor…"
            do {
                let ready = await warmup?.value
                guard generation == id else { return }
                warmup = nil
                if let ready {
                    appleLocale = ready.locale
                    prepared = nil
                }
                // Let an in-flight load finish so a rapid resume can reuse it.
                try await Task {
                    do { try await prepareModel(model) }
                    catch is CancellationError { throw CancellationError() }
                    catch { throw ModelPreparationFailure() }
                }.value
                guard generation == id else { return }
                if let appleLocale {
                    do {
                        try await runApple(locale: appleLocale, ready: ready, id: id, movie: movie)
                        if generation == id { stop() }
                        return
                    } catch {
                        guard generation == id else { return }
                        // Once speech is flowing, surface interruptions instead of losing the conversation.
                        if recording || isFinishing { throw error }
                        // Recheck Turkish assets on the next start after a failed Apple setup.
                        self.appleLocale = nil
                        capture?.stopRecording()
                        stereo.reset()
                        capture = nil
                        _ = window?.finish()
                        window = nil
                        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                        logger.notice("Apple speech capture unavailable; preparing Whisper")
                        try await prepareWhisper(model)
                    }
                }
                guard generation == id, let kit = prepared?.1 else { return }
                let window = LiveWindow()
                self.window = window
                completedEnd = 0
                let input = AudioProcessor()
                capture = input
                try startInput(input, callback: Self.callback(input, window, movie: movie))
                recordingEngine = .whisper
                status = ""
                var end = 0
                var lastDecodeSeconds = 0.0
                let decodeClock = ContinuousClock()
                while generation == id {
                    try await Task.sleep(for: .milliseconds(200))
                    guard generation == id else { return }
                    let finalPass = isFinishing
                    let pending = try finalPass ? window.finalSnapshot() : window.snapshot(
                        after: end, minimumNewSamples: whisperPolicy.minimumNewSamples(
                            lastDecodeSeconds: lastDecodeSeconds, rate: LiveWindow.rate),
                        windowAware: whisperPolicy == .windowAwareCadence)
                    guard let snapshot = pending else {
                        if finalPass { stop(); return }
                        continue
                    }
                    end = snapshot.offset + snapshot.audio.count
                    let decodeStart = decodeClock.now
                    let results: [TranscriptionResult] = try await kit.transcribe(audioArray: snapshot.audio,
                        decodeOptions: whisperDecodeOptions(kit: kit, offset: snapshot.offset, sampleCount: snapshot.audio.count, trailingSilence: snapshot.trailingSilence, endOfInput: finalPass))
                    let elapsed = decodeStart.duration(to: decodeClock.now).components
                    lastDecodeSeconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                    guard generation == id else { return }
                    let segments = results.flatMap(\.segments)
                    let consumed = apply(segments, offset: snapshot.offset, sampleCount: snapshot.audio.count,
                                         trailingSilence: snapshot.trailingSilence, endOfInput: finalPass)
                    window.consume(consumed)
                    completedEnd = end
                    if finalPass {
                        stop(message: consumed == 0 && partial.isEmpty ? "Son bölüm tanınamadı." : "")
                        return
                    }
                }
            } catch {
                guard generation == id else { return }
                switch error {
                case is ModelPreparationFailure:
                    stop(message: "Altyazılar hazırlanamadı. İnternet bağlantınızı kontrol edip Başlat’a tekrar dokunun.")
                case let overflow as LiveWindow.WindowError:
                    stop(message: overflow.localizedDescription)
                case is CancellationError:
                    stop()
                default:
                    logger.error("Live transcription failed: \(String(reflecting: error), privacy: .private)")
                    stop(message: "Canlı altyazı durdu. Yeniden denemek için Başlat’a dokunun.")
                }
            }
        }
    }

    func prepareModel(_ model: WhisperModel,
                      report: @Sendable (WhisperModel.Preparation) async -> Void = { _ in }) async throws {
        if appleLocale != nil { return }
        try await Self.prepareAppleFirst {
            guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "tr-TR")) else {
                return false
            }
            let module = Self.appleModule(locale)
            if let install = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                await report(.downloading)
                try await install.downloadAndInstall()
            }
            try Task.checkCancellation()
            guard !(await module.availableCompatibleAudioFormats).isEmpty else { return false }
            appleLocale = locale
            prepared = nil
            await report(.modelAvailable)
            return true
        } whisper: {
            logger.notice("Apple Turkish dictation assets unavailable; preparing Whisper")
            try await prepareWhisper(model, report: report)
        }
    }

    static func prepareAppleFirst(apple: () async throws -> Bool, whisper: () async throws -> Void) async throws {
        try Task.checkCancellation()
        do {
            if try await apple() { return }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Asset installation can fail offline. A cached Whisper model may still work.
        }
        try Task.checkCancellation()
        try await whisper()
    }

    private func prepareWhisper(_ model: WhisperModel,
                                report: @Sendable (WhisperModel.Preparation) async -> Void = { _ in }) async throws {
        guard prepared?.0 != model else { return }
        prepared = nil
        do {
            let kit = try await model.load(report: report)
            try Task.checkCancellation()
            prepared = (model, kit)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            logger.error("WhisperKit model preparation failed: \(String(reflecting: error), privacy: .private)")
            throw error
        }
    }

    static func appleModule(_ locale: Locale) -> DictationTranscriber {
        DictationTranscriber(locale: locale, contentHints: [.farField], transcriptionOptions: [.punctuation],
                             reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [])
    }

    private func runApple(locale: Locale, ready: ReadyApple?, id: Int, movie: CaptionMovie?) async throws {
        let session: ReadyApple
        if let ready { session = ready }
        else { session = try await ReadyApple(locale: locale) }
        try Task.checkCancellation()
        let module = session.module
        let analyzer = session.analyzer
        appleAnalyzer = analyzer
        defer {
            appleAnalyzer = nil
            if !isFinishing && generation == id { Task { await analyzer.cancelAndFinishNow() } }
        }
        let adapter = session.adapter
        let (stream, sink) = AsyncThrowingStream<AnalyzerInput, Error>.makeStream(bufferingPolicy: .bufferingOldest(32))
        defer { sink.finish(); appleStream = nil }
        try await analyzer.start(inputSequence: stream)
        try Task.checkCancellation()
        guard generation == id else { return }

        let input = AudioProcessor()
        let meter = LiveWindow()
        capture = input
        window = meter
        completedEnd = 0
        appleStream = sink
        let captureStarted = ProcessInfo.processInfo.systemUptime
        let onsetGate = experimentalAppleOnsetPolicy.map { AppleSpeechOnsetGate(policy: $0) }
        try startInput(input, callback: Self.callback(input, meter, movie: movie, streaming: { samples in
            do {
                let forwarded = onsetGate?.consume(samples) ?? samples
                guard !forwarded.isEmpty else { return }
                if case .dropped = sink.yield(try adapter.convert(forwarded)) {
                    sink.finish(throwing: LiveWindow.WindowError.overloaded)
                }
            } catch { sink.finish(throwing: error) }
        }))
        recordingEngine = .appleSpeech
        status = ""
        appleMonitor = Task { [weak self] in
            var monitor = AppleResultMonitor()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, generation == id, recordingEngine == .appleSpeech else { return }
                let position = meter.capturePosition
                guard monitor.needsFinalization(captured: position.captured, voiceEnd: position.voiceEnd,
                                                resultEnd: completedEnd) else { continue }
                do {
                    // Ask for consumed audio only. The stream and microphone stay open.
                    try await analyzer.finalize(through: nil)
                } catch {
                    guard !Task.isCancelled, generation == id else { return }
                    logger.error("Apple Speech could not finalize pending audio: \(String(reflecting: error), privacy: .private)")
                }
            }
        }
        defer { appleMonitor?.cancel(); appleMonitor = nil }
        var captions = AppleCaptionUpdates()
        for try await result in module.results {
            guard generation == id else { return }
            let start = CMTimeConvertScale(result.range.start, timescale: Int32(LiveWindow.rate), method: .default)
            let end = CMTimeConvertScale(result.range.end, timescale: Int32(LiveWindow.rate), method: .default)
            var range: Range<Int>?
            if start.isNumeric, end.isNumeric, start.value >= 0, end.value > start.value {
                let raw = Int(start.value)..<Int(end.value)
                if let onsetGate {
                    guard let original = onsetGate.originalRange(raw) else { continue }
                    range = original
                } else { range = raw }
            }
            guard let update = captions.receive(String(result.text.characters), range: range,
                                                final: result.isFinal) else { continue }
            if let range {
                let latency = (ProcessInfo.processInfo.systemUptime - captureStarted - Double(range.upperBound) / Double(LiveWindow.rate)) * 1_000
                logger.debug("Apple speech result final=\(result.isFinal) audio-end latency=\(Int(latency)) ms")
            }
            completedEnd = captions.audioEnd
            lines.append(contentsOf: update.finalized.map(\.text))
            partial = update.provisional
            emit(.recognition(update, audioEnd: completedEnd), reachedSilenceEndpoint: false, replacesDraft: true)
        }
    }

    private struct ModelPreparationFailure: Error {}

    func whisperDecodeOptions(kit: WhisperKit, offset: Int, sampleCount: Int, trailingSilence: Int, endOfInput: Bool = false) -> DecodingOptions {
        let tokens = commitContext.text(at: offset).flatMap { kit.tokenizer?.encode(text: " " + $0) }
        return whisperPolicy.decodeOptions(promptTokens: tokens.map { Array($0.suffix(64)) }, reachedSilenceEndpoint: endOfInput || trailingSilence >= LiveWindow.rate,
            confidentPreviousWindows: retryConfidence.permitsReducedBudget(offset: offset, count: sampleCount, rate: LiveWindow.rate))
    }

    func apply(_ segments: [TranscriptionSegment], offset: Int = 0, sampleCount: Int, trailingSilence: Int, endOfInput: Bool = false) -> Int {
        let hypotheses = whisperPolicy.hypotheses(segments)
        let update = stabilizer.apply(hypotheses, offset: offset, count: sampleCount,
                                      trailingSilence: trailingSilence, rate: LiveWindow.rate, endOfInput: endOfInput)
        if whisperPolicy == .contextualWordGroups { commitContext.record(update, offset: offset, trailingSilence: trailingSilence, rate: LiveWindow.rate) }
        if whisperPolicy == .confidenceAwareRetries {
            retryConfidence.observe(segments, offset: offset, count: sampleCount, resolvedSamples: update.resolvedSamples, trailingSilence: trailingSilence, rate: LiveWindow.rate)
        }
        if !update.finalized.isEmpty { lines.append(contentsOf: update.finalized.map(\.text)) }
        if partial != update.provisional { partial = update.provisional }
        emit(.recognition(update, audioEnd: offset + sampleCount),
             reachedSilenceEndpoint: endOfInput || trailingSilence >= LiveWindow.rate)
        if update.unrecognizedSamples > 0 {
            recordDiscard(update.unrecognizedSamples, reason: .noRecognition)
        }
        return update.resolvedSamples
    }

    private func recordDiscard(_ count: Int, reason: CaptionEvent.DiscardReason) {
        logger.notice("Live audio discarded: \(count, privacy: .public) samples (\(reason.rawValue, privacy: .public))")
        emit(.audioDiscarded(samples: count, reason: reason))
    }

    private func emit(_ payload: CaptionEvent.Payload, reachedSilenceEndpoint: Bool? = nil, replacesDraft: Bool = false) {
        events.send(CaptionEvent(session: sessionID, sequence: sequence, payload: payload,
                                 reachedSilenceEndpoint: reachedSilenceEndpoint, replacesDraft: replacesDraft))
        sequence += 1
    }

    nonisolated static func callback(_ processor: AudioProcessor, _ window: LiveWindow, movie: CaptionMovie?,
                                             streaming: (([Float]) -> Void)? = nil) -> ([Float]) -> Void {
        { [weak processor, weak movie] buffer in
            movie?.appendAudio(buffer)
            window.append(buffer, voiced: (processor?.audioEnergy.last?.rel ?? 0) > 0.3)
            if let streaming, !buffer.isEmpty {
                window.consume(buffer.count)
                streaming(buffer)
            }
            // WhisperKit appends before calling us on the same capture thread.
            processor?.purgeAudioSamples(keepingLast: 0)
            if let processor, processor.audioEnergy.count > 20 { processor.audioEnergy.removeFirst() }
        }
    }

    private func stopInput() {
        appleMonitor?.cancel()
        capture?.stopRecording()
        stereo.reset()
        if capture != nil { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        capture = nil
        recordingEngine = nil
    }

    // A user stop closes input immediately but keeps this session alive until
    // its result loop has delivered the final transcript to history.
    func finishRecording() {
        guard !isFinishing else { return }
        guard recording else { stop(); return }
        isFinishing = true
        status = "Son altyazılar tamamlanıyor…"
        stopInput()
        let id = generation
        finishTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            guard let self, generation == id, isFinishing else { return }
            stop(message: "Son bölüm zamanında tamamlanamadı. Geçmişi kontrol edin.")
        }
        // Whisper drains in its existing loop to avoid concurrent model calls.
        guard let analyzer = appleAnalyzer else { return }
        let monitor = appleMonitor
        appleStream?.finish()
        Task { [weak self] in
            await monitor?.value
            guard self?.generation == id, self?.isFinishing == true else { return }
            do {
                try await analyzer.finalizeAndFinishThroughEndOfInput()
                // runApple owns the results sequence and ends the session.
            } catch {
                guard let self, generation == id, isFinishing else { return }
                stop(message: "Son bölüm tamamlanamadı. Geçmişi kontrol edin.")
            }
        }
    }

    func stop(message: String = "") {
        generation += 1
        finishTimeout?.cancel()
        finishTimeout = nil
        isFinishing = false
        task?.cancel()
        stopInput()
        appleStream?.finish()
        if let appleAnalyzer { Task { await appleAnalyzer.cancelAndFinishNow() } }
        if let dropped = window?.finish(), dropped.unresolved + dropped.rejected > 0 {
            let count = dropped.unresolved + dropped.rejected
            let reason: CaptionEvent.DiscardReason = dropped.rejected > 0 ? .overflow : .stopped
            recordDiscard(count, reason: reason)
        }
        window = nil
        if active { emit(.ended(unfinalized: partial)) }
        partial = ""
        active = false
        status = message
    }
}
