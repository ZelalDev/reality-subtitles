import Combine
import Foundation
import WhisperKit
import XCTest
@testable import RealitySubtitles

@MainActor
final class TurkishReplayTests: XCTestCase {
    // Opt in by staging offline assets in the development app container.
    func testTurkishCaptionReplay() async throws {
        try await runWhisperReplay(.short)
    }

    func testTurkishCaptionReplayLong() async throws {
        try await runWhisperReplay(.long)
    }

    func testTurkishCaptionReplayNoisy() async throws {
        try await runWhisperReplay(.noisy)
    }

    func testTurkishCaptionReplayLongWordGroups() async throws {
        try await runWhisperReplay(.long, policy: .timedWordGroups)
    }

    func testTurkishCaptionReplayNoisyWordGroups() async throws {
        try await runWhisperReplay(.noisy, policy: .timedWordGroups)
    }

    func testTurkishCaptionReplayLongAdaptiveCadence() async throws {
        try await runWhisperReplay(.long, policy: .adaptiveCadence)
    }

    func testTurkishCaptionReplayNoisyAdaptiveCadence() async throws {
        try await runWhisperReplay(.noisy, policy: .adaptiveCadence)
    }

    func testTurkishCaptionReplayLongContextualWordGroups() async throws {
        try await runWhisperReplay(.long, policy: .contextualWordGroups)
    }

    func testTurkishCaptionReplayLongWindowAwareCadence() async throws {
        try await runWhisperReplay(.long, policy: .windowAwareCadence)
    }

    func testTurkishCaptionReplayLongBoundedDecoderRetries() async throws {
        try await runWhisperReplay(.long, policy: .boundedDecoderRetries)
    }

    func testTurkishCaptionReplayNoisyBoundedDecoderRetries() async throws {
        try await runWhisperReplay(.noisy, policy: .boundedDecoderRetries)
    }

    func testTurkishCaptionReplayLongConfidenceAwareRetries() async throws {
        try await runWhisperReplay(.long, policy: .confidenceAwareRetries)
    }

    func testTurkishCaptionReplayNoisyConfidenceAwareRetries() async throws {
        try await runWhisperReplay(.noisy, policy: .confidenceAwareRetries)
    }

    // WhisperKit stage timings overlap: decodingLoop encloses audio processing,
    // encoder and decoding; fallback and non-prediction are diagnostic, not additive.
    private static func profile(_ t: TranscriptionTimings) -> [String: Double] {
        [
            "pipelineSeconds": t.fullPipeline,
            "audioProcessingSeconds": t.audioProcessing,
            "logMelSeconds": t.logmels,
            "encoderSeconds": t.encoding,
            "decoderInitSeconds": t.decodingInit,
            "decoderPredictionSeconds": t.decodingPredictions,
            "decoderNonPredictionSeconds": t.decodingNonPrediction,
            "decoderFallbackSeconds": t.decodingFallback,
            "decoderWindowingSeconds": t.decodingWindowing,
            "wordTimestampSeconds": t.decodingWordTimestamps,
            "enclosingLoopSeconds": t.decodingLoop,
            "encoderRuns": t.totalEncodingRuns,
            "decoderIterations": t.totalDecodingLoops,
            "reportedFallbackIndex": t.totalDecodingFallbacks,
            "decodingWindows": t.totalDecodingWindows
        ]
    }

    func testWhisperCorpusDevelopment() async throws {
        let corpus = try CaptionCorpus.bundled()
        for clip in corpus.clips where clip.partition == .development {
            try await runWhisperReplay(input: corpus.input(for: clip.id), corpusID: clip.id)
        }
    }

    private func runWhisperReplay(_ recording: CaptionReplayFixture.Recording,
                                  policy: WhisperStreamingPolicy = .segmentAgreement) async throws {
        try await runWhisperReplay(input: CaptionReplayFixture.load(recording), policy: policy)
    }

    private func runWhisperReplay(input: CaptionReplayInput, policy: WhisperStreamingPolicy = .segmentAgreement,
                                  corpusID: String? = nil) async throws {
        let root = CaptionReplayFixture.directory
        let model = WhisperModel.liveDefault
        // Prefer a staged offline fixture; otherwise reuse the application's model cache.
        // Model preparation (including a first download if required) precedes replay timing.
        if let seed = Bundle(for: Self.self).url(forResource: "ReplaySeed", withExtension: "bundle") {
            for relative in ["models/argmaxinc/whisperkit-coreml/\(model.modelName)", "models/openai/whisper-\(model.rawValue)"] {
                let target = root.appendingPathComponent(relative)
                if !FileManager.default.fileExists(atPath: target.path) {
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: seed.appendingPathComponent(relative), to: target)
                }
            }
        }
        let modelBase: URL? = WhisperModel.hasModel(at: model.cachedModel(downloadBase: root)) ? root : nil
        let preparationClock = ContinuousClock()
        let preparationStart = preparationClock.now
        let kit = try await model.load(downloadBase: modelBase)
        let modelPreparationSeconds = preparationStart.duration(to: preparationClock.now).secondsValue
        XCTAssertEqual(kit.modelFolder?.lastPathComponent, model.modelName)
        XCTAssertTrue(kit.textDecoder.isModelMultilingual)
        let rate = CaptionReplayInput.sampleRate
        var energies: [Float] = []
        let voiced = input.blocks.map { block in
            let relative = AudioProcessor.calculateRelativeEnergy(of: block.samples, relativeTo: energies.min() ?? .infinity)
            energies.append(AudioProcessor.calculateAverageEnergy(of: block.samples))
            if energies.count > 20 { energies.removeFirst() }
            return relative > 0.3
        }
        let live = LiveCaptions(whisperPolicy: policy)
        let window = LiveWindow()
        var initialUsage = rusage()
        getrusage(RUSAGE_SELF, &initialUsage)
        let initialThermal = ProcessInfo.processInfo.thermalState.rawValue
        let clock = ContinuousClock()
        let start = clock.now
        let inputDeadline = start.advanced(by: input.duration)
        var now: Double { start.duration(to: clock.now).secondsValue }
        async let feeding = input.feed(from: start) { block in
            window.append(block.samples, voiced: voiced[block.index])
            return true
        }
        var deliveries: [CaptionReplayInput.Delivery]?
        var decodedEnd = 0
        var decodeSeconds = 0.0
        var lastDecodeSeconds = 0.0
        var events: [[String: Any]] = []
        var observations: [CaptionBenchmarkCalculator.Observation] = []
        var processedWindow = 0
        var stableAt: Double?
        var stableRevisions = 0
        var unrecognizedSamples = 0
        var previousStable = ""
        var recognition: CaptionStabilizer.Update?
        var natural = CaptionPresentation()
        var rolling = CaptionPresentation(mode: .rollingText)
        let started = CaptionEvent(session: 0, sequence: 0, payload: .started)
        natural.receive(started, now: 0)
        rolling.receive(started, now: 0)
        var firstNatural: Double?
        var firstRolling: Double?
        let subscription = live.captionEvents.sink {
            if case .recognition(let update, _) = $0.payload { recognition = update }
        }
        defer { subscription.cancel() }
        while deliveries == nil {
            try await clock.sleep(until: min(clock.now.advanced(by: .milliseconds(200)), inputDeadline))
            if clock.now >= inputDeadline { deliveries = try await feeding }
            let snapshot: (audio: [Float], offset: Int, trailingSilence: Int)?
            do {
                snapshot = try window.snapshot(after: decodedEnd, minimumNewSamples: policy.minimumNewSamples(lastDecodeSeconds: lastDecodeSeconds, rate: rate), windowAware: policy == .windowAwareCadence)
            } catch LiveWindow.WindowError.overloaded {
                // Finish feeding so the attachment includes the entire rejected suffix.
                deliveries = try await feeding
                break
            }
            guard let snapshot else { continue }
            decodedEnd = snapshot.offset + snapshot.audio.count
            let began = now
            let options = live.whisperDecodeOptions(kit: kit, offset: snapshot.offset, sampleCount: snapshot.audio.count, trailingSilence: snapshot.trailingSilence)
            let results: [TranscriptionResult] = try await kit.transcribe(audioArray: snapshot.audio, decodeOptions: options)
            let decodeDuration = now - began
            decodeSeconds += decodeDuration
            lastDecodeSeconds = decodeDuration
            processedWindow += snapshot.audio.count
            let segments = results.flatMap(\.segments)
            window.consume(live.apply(segments, offset: snapshot.offset, sampleCount: snapshot.audio.count,
                                      trailingSilence: snapshot.trailingSilence))
            let arrived = now
            let update = try XCTUnwrap(recognition)
            for finalized in update.finalized {
                observations.append(.init(type: .final, text: finalized.text,
                    receivedAt: .seconds(arrived), audioSamples: finalized.samples))
            }
            // The draft may span multiple segments; the decode window is not its precise range.
            let draft = update.provisional
            observations.append(.init(type: .partial, text: draft, receivedAt: .seconds(arrived), audioSamples: nil))
            let event = CaptionEvent(session: 0, sequence: events.count + 1,
                                     payload: .recognition(update, audioEnd: decodedEnd),
                                     reachedSilenceEndpoint: snapshot.trailingSilence >= rate)
            while let deadline = natural.deadline, deadline <= arrived { natural.advance(now: deadline) }
            while let deadline = rolling.deadline, deadline <= arrived { rolling.advance(now: deadline) }
            natural.receive(event, now: arrived)
            rolling.receive(event, now: arrived)
            if firstNatural == nil, natural.visible != nil { firstNatural = arrived }
            if firstRolling == nil, rolling.visible != nil { firstRolling = arrived }
            if stableAt == nil, !update.finalized.isEmpty || !update.stable.isEmpty { stableAt = now }
            if !previousStable.isEmpty, update.finalized.isEmpty,
               !update.stable.hasPrefix(previousStable) { stableRevisions += 1 }
            previousStable = update.stable
            unrecognizedSamples += update.unrecognizedSamples
            events.append(["hypotheses": segments.map(\.text), "stable": update.stable,
                           "provisional": update.provisional,
                           "finalized": update.finalized.map { ["id": $0.id, "text": $0.text,
                                                               "startSample": $0.samples.lowerBound,
                                                               "endSample": $0.samples.upperBound] },
                           "naturalPresentation": natural.visible?.text ?? "",
                           "rollingPresentation": rolling.visible?.text ?? "",
                           "at": arrived, "audioEnd": Double(decodedEnd) / Double(rate),
                           "decodeSeconds": decodeDuration,
                           "temperatureFallbackBudget": options.temperatureFallbackCount,
                           "segmentConfidenceAccepted": segments.map { WhisperRetryConfidence.confident($0) },
                           "reachedSilenceEndpoint": snapshot.trailingSilence >= rate,
                           "inferenceProfile": results.map { Self.profile($0.timings) },
                           "windowInputSeconds": Double(snapshot.audio.count) / Double(rate),
                           "audioAgeAtDecodeStartSeconds": began - Double(decodedEnd) / Double(rate),
                           "text": live.text,
                           "committed": live.lines.count])
        }
        let completedFeed = try XCTUnwrap(deliveries)
        let inputEndedAt = try XCTUnwrap(completedFeed.last).actual
        for index in events.indices {
            let arrival = try XCTUnwrap(events[index]["at"] as? Double)
            events[index]["phase"] = CaptionReplayInput.phase(at: arrival, inputEndedAt: inputEndedAt)
        }
        var finalUsage = rusage()
        getrusage(RUSAGE_SELF, &finalUsage)
        func cpuSeconds(_ usage: rusage) -> Double {
            Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
                + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        }
        while let deadline = natural.deadline { natural.advance(now: deadline) }
        while let deadline = rolling.deadline { rolling.advance(now: deadline) }
        let presentation: [String: Any] = [
            "naturalFlow": ["firstStateSeconds": (firstNatural as Any?) ?? NSNull(),
                            "peakQueued": natural.peakQueueSize, "maximumQueueDelay": natural.maximumQueueDelay,
                            "skippedPhrases": natural.skippedPhrases, "draftRevisions": natural.draftRevisions],
            "rollingText": ["firstStateSeconds": (firstRolling as Any?) ?? NSNull(),
                            "peakQueued": rolling.peakQueueSize, "maximumQueueDelay": rolling.maximumQueueDelay,
                            "skippedPhrases": rolling.skippedPhrases, "draftRevisions": rolling.draftRevisions]
        ]
        let pending = window.finish()
        let session = CaptionBenchmarkReport.replaySession(engine: .whisperKit, model: model.modelName,
            locale: "tr-TR", input: input, closingMethod: .lastEligibleSnapshotThenFinishWindow, configuration: policy.rawValue)
        let benchmark = CaptionBenchmarkCalculator.measure(session: session, observations: observations,
            inputEndedAt: .seconds(inputEndedAt),
            rejectedBlockCount: CaptionBenchmarkCalculator.rejectedBlocks(input: input, deliveries: completedFeed,
                                                                          rejectedSuffixSamples: pending.rejected))
        let benchmarkAttachment = try benchmark.attachment()
        if let corpusID { benchmarkAttachment.name = "Caption-benchmark-whisperKit-\(corpusID).json" }
        add(benchmarkAttachment)
        let report: [String: Any] = ["engine": "whisperKit", "model": model.modelName, "configuration": policy.rawValue,
            "input": input.report(completedFeed, rejectedSuffixSamples: pending.rejected),
            "closePolicy": "lastEligibleSnapshotThenFinishWindow", "presentation": presentation, "firstStableSeconds": (stableAt as Any?) ?? NSNull(),
            "stableRevisionEvents": stableRevisions, "unrecognizedSamples": unrecognizedSamples,
            "unresolvedSamplesAtEnd": pending.unresolved, "rejectedSamples": pending.rejected,
            "cpuSeconds": cpuSeconds(finalUsage) - cpuSeconds(initialUsage),
            "processPeakRSSBytes": finalUsage.ru_maxrss, "thermalStart": initialThermal,
            "thermalEnd": ProcessInfo.processInfo.thermalState.rawValue, "text": live.text, "events": events, "decodeSeconds": decodeSeconds,
            "inferenceProfileVersion": 1, "modelPreparationSeconds": modelPreparationSeconds,
            "inputSeconds": input.duration.secondsValue, "decodedSeconds": Double(processedWindow) / Double(rate),
            "speechFileSeconds": Double(input.speechSampleCount) / Double(rate)]
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted]),
                                       uniformTypeIdentifier: "public.json")
        attachment.name = corpusID.map { "Turkish-replay-\($0).json" } ?? "Turkish-replay.json"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(pending.rejected, 0, "Whisper replay window overflowed")
        XCTAssertFalse(live.text.isEmpty)
    }
}
