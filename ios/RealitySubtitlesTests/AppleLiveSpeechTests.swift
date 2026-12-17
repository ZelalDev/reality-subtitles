import AVFoundation
import Darwin
import CoreML
import Speech
import XCTest
@testable import RealitySubtitles

@MainActor
final class AppleLiveSpeechTests: XCTestCase {
    func testMidSentenceAppleCaptionsContinueAfterFinalization() async throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Requires Turkish dictation on a physical device")
        #else
        let source = try CaptionCorpus.bundled().input(for: "corpus-media-000")
        let rate = LiveWindow.rate
        let samples = source.blocks.flatMap(\.samples).dropFirst(source.leadingPaddingSampleCount + 2 * rate)
        let input = CaptionReplayInput(speech: Array(samples.prefix(10 * rate)), leading: [], trailing: [])
        let supported = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "tr-TR"))
        let module = LiveCaptions.appleModule(try XCTUnwrap(supported))
        let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .whileInUse))
        let adapter = try await AppleSpeechInput(for: module)
        try await adapter.prepare(analyzer)
        let (stream, sink) = AsyncThrowingStream<AnalyzerInput, Error>.makeStream(bufferingPolicy: .bufferingOldest(32))
        try await analyzer.start(inputSequence: stream)
        let clock = ContinuousClock()
        let start = clock.now
        let reader = Task {
            var updates = AppleCaptionUpdates()
            let display = CaptionPresentationDriver()
            display.receive(.init(session: 1, sequence: 0, payload: .started))
            var sequence = 0
            var first: Double?
            var continued = false
            for try await result in module.results {
                let lower = CMTimeConvertScale(result.range.start, timescale: Int32(rate), method: .default)
                let upper = CMTimeConvertScale(result.range.end, timescale: Int32(rate), method: .default)
                let range = lower.isNumeric && upper.isNumeric && upper.value > lower.value
                    ? Int(lower.value)..<Int(upper.value) : nil
                guard let update = updates.receive(String(result.text.characters), range: range, final: result.isFinal) else { continue }
                sequence += 1
                display.receive(.init(session: 1, sequence: sequence, payload: .recognition(update, audioEnd: updates.audioEnd), replacesDraft: true))
                let elapsed = start.duration(to: clock.now).secondsValue
                if !display.text.isEmpty {
                    if first == nil { first = elapsed }
                    if updates.audioEnd > 6 * rate && elapsed < 10 { continued = true }
                }
            }
            return (first, continued)
        }
        defer { sink.finish(); reader.cancel(); Task { await analyzer.cancelAndFinishNow() } }
        var flush: Task<Void, Error>?
        for block in input.blocks {
            try await clock.sleep(until: start.advanced(by: block.deliveryOffset))
            guard case .enqueued = sink.yield(try adapter.convert(block.samples)) else { return XCTFail("Dropped input") }
            // Exercise the recovery API even when this recording produces timely partials.
            if block.endSample == 4 * rate { flush = Task { try await analyzer.finalize(through: nil) } }
        }
        try await flush?.value
        sink.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        let (first, continued) = try await reader.value
        let onset = try XCTUnwrap(first)
        print("Mid-sentence first caption: \(onset) s, continued: \(continued)")
        XCTAssertLessThan(onset, 6)
        XCTAssertTrue(continued)
        #endif
    }

    func testStreamingRevisionsAndShorterFinalKeepLaterDraft() throws {
        var updates = AppleCaptionUpdates()
        _ = updates.receive("Vapur", range: 0..<10, final: false)
        _ = updates.receive("kalkacak", range: 10..<20, final: false)
        let revision = try XCTUnwrap(updates.receive("Vapuru", range: 0..<10, final: false))
        XCTAssertEqual(revision.provisional, "Vapuru kalkacak")
        let final = try XCTUnwrap(updates.receive("Vapuru", range: 0..<9, final: true))
        XCTAssertEqual(final.finalized.first?.samples, 0..<9)
        XCTAssertEqual(final.provisional, "kalkacak")
        XCTAssertEqual(updates.audioEnd, 20)
        XCTAssertNil(updates.receive("Vapuru", range: 0..<9, final: true))
        XCTAssertEqual(updates.receive("", range: 10..<20, final: false)?.provisional, "")
    }

    func testAppleTurkishStreamingReplay() async throws {
        try await runAppleReplay(.short)
    }

    func testAppleTurkishStreamingReplayLong() async throws {
        try await runAppleReplay(.long)
    }

    func testAppleTurkishStreamingReplayNoisy() async throws {
        try await runAppleReplay(.noisy)
    }

    func testAppleCorpusDevelopment() async throws {
        let corpus = try CaptionCorpus.bundled()
        for clip in corpus.clips where clip.partition == .development {
            try await runAppleReplay(input: corpus.input(for: clip.id), corpusID: clip.id)
        }
    }

    func testAppleCorpusDevelopmentOnsetGate() async throws {
        let corpus = try CaptionCorpus.bundled()
        for clip in corpus.clips where clip.partition == .development {
            try await runAppleReplay(input: corpus.input(for: clip.id), corpusID: clip.id, onsetPolicy: .amplitude)
        }
    }

    func testAppleOnsetStressPaired() async throws {
        let corpus = try CaptionCorpus.bundled()
        let cases = try CaptionOnsetStress.deviceCases(corpus: corpus)
        // Rotate policy order over cases to reduce, not eliminate, run-order bias.
        let orders: [[AppleSpeechOnsetGate.Policy?]] = [
            [nil, .amplitude, .digitalSilenceOnly],
            [.amplitude, .digitalSilenceOnly, nil],
            [.digitalSilenceOnly, nil, .amplitude]
        ]
        for (index, item) in cases.enumerated() {
            for policy in orders[index] {
                let policyID = policy?.rawValue ?? "baseline"
                try await runAppleReplay(input: item.input,
                    corpusID: item.id + "-" + policyID, onsetPolicy: policy, stressCase: item)
            }
        }
    }

    func testAppleVADPairedProbe() async throws {
        let corpus = try CaptionCorpus.bundled()
        for (index, item) in try CaptionVADProbe.cases(corpus: corpus).enumerated() {
            for enabled in index.isMultiple(of: 2) ? [false, true] : [true, false] {
                try await runAppleReplay(input: item.input,
                    corpusID: item.id + (enabled ? "-detector" : "-baseline"),
                    vadEnabled: enabled, vadProbe: item)
            }
        }
    }

    // Only select a single format shared by all arms; never fall back per run.
    func testAppleVADFixedFormat() async throws {
        let corpus = try CaptionCorpus.bundled()
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "tr-TR")) else {
            throw XCTSkip("Apple Turkish dictation is unavailable")
        }
        let module = LiveCaptions.appleModule(locale)
        let low = SpeechDetector(detectionOptions: .init(sensitivityLevel: .low), reportResults: true)
        let medium = SpeechDetector(detectionOptions: .init(sensitivityLevel: .medium), reportResults: true)
        let transcriberFormats = await module.availableCompatibleAudioFormats
        let natural = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        print("Transcriber formats: \(transcriberFormats); low: \(low.availableCompatibleAudioFormats); medium: \(medium.availableCompatibleAudioFormats)")
        // Ask the analyzer for joint compatibility instead of intersecting
        // individual format arrays (a detector can report an empty list).
        let lowFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module, low], considering: natural)
        let mediumFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module, medium], considering: natural)
        let proposals = [lowFormat, mediumFormat].compactMap { $0 } + transcriberFormats
        var shared: AVAudioFormat?
        for proposal in proposals where proposal.channelCount == 1 {
            let baseline = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module], considering: proposal)
            let lowResult = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module, low], considering: proposal)
            let mediumResult = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module, medium], considering: proposal)
            if baseline == proposal && lowResult == proposal && mediumResult == proposal {
                shared = proposal
                break
            }
        }
        let format = try XCTUnwrap(shared, "No common mono analyzer format validated for all three policies")
        print("Fixed analyzer format: \(format)")
        let policyOrders: [[String]] = [
            ["baseline", "low", "medium"], ["low", "medium", "baseline"], ["medium", "baseline", "low"]
        ]
        let selected = try CaptionVADProbe.cases(corpus: corpus).filter {
            ["vad-clean","vad-quiet","vad-mixedNoise","vad-silenceOnly","vad-noiseOnly"].contains($0.id)
        }
        for (index, item) in selected.enumerated() {
            for policy in policyOrders[index % policyOrders.count] {
                try await runAppleReplay(input: item.input,
                    corpusID: "fixed-" + item.id + "-" + policy, vadEnabled: policy != "baseline",
                    vadProbe: item, vadSensitivity: policy == "medium" ? .medium : .low,
                    fixedFormat: format, fixedVADPolicy: policy)
            }
        }
    }

    func testAppleSafeVADOnsetPaired() async throws {
        let corpus = try CaptionCorpus.bundled()
        let model = try SileroStreamingVAD.loadModel(bundle: Bundle(for: Self.self))
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "tr-TR")) else {
            throw XCTSkip("Apple Turkish dictation is unavailable")
        }
        let module = LiveCaptions.appleModule(locale)
        let natural = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let proposed = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module], considering: natural)
        let format = try XCTUnwrap(proposed)
        XCTAssertEqual(format.sampleRate, 16_000)
        let extreme = try CaptionOnsetStress.make(corpus: corpus, clipID: "corpus-fleurs-005", condition: .extremeQuiet)
        let probes = try CaptionVADProbe.cases(corpus: corpus).filter {
            ["vad-clean","vad-quiet","vad-leadingNoise","vad-mixedNoise","vad-silenceOnly","vad-noiseOnly"].contains($0.id)
        } + [CaptionVADProbe.Case(id: "vad-extremeQuiet", clipID: extreme.clipID, input: extreme.input,
                                  nonSpeechRanges: CaptionVADProbe.padding(extreme.input))]
        let orders = [["baseline","zeroOnly","safe"], ["safe","baseline","zeroOnly"], ["zeroOnly","safe","baseline"]]
        for (index, item) in probes.enumerated() {
            for policy in orders[index % orders.count] {
                let gate: SafeVADOnsetGate?
                if policy == "safe" {
                    let predictor = try SileroStreamingVAD(model: model)
                    gate = SafeVADOnsetGate { samples in
                        try predictor.consume(samples).contains { $0.probability >= SafeVADOnsetGate.threshold }
                    }
                } else { gate = nil }
                try await runAppleReplay(input: item.input,
                    corpusID: "safe-" + item.id + "-" + policy,
                    onsetPolicy: policy == "zeroOnly" ? .digitalSilenceOnly : nil,
                    vadProbe: item, fixedFormat: format, safeGate: gate, safePolicy: policy)
            }
        }
    }

    func testAppleAcousticGainPaired() async throws {
        let corpus = try CaptionCorpus.bundled()
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "tr-TR")) else {
            throw XCTSkip("Apple Turkish dictation is unavailable")
        }
        let module = LiveCaptions.appleModule(locale)
        let natural = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let proposal = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module], considering: natural)
        let format = try XCTUnwrap(proposal)
        guard format.sampleRate == 16_000, format.channelCount == 1, format.commonFormat == .pcmFormatInt16 else {
            throw AppleSpeechInput.FormatError.unavailable
        }
        let extreme = try CaptionOnsetStress.make(corpus: corpus, clipID: "corpus-fleurs-005", condition: .extremeQuiet)
        let probes = try CaptionVADProbe.cases(corpus: corpus).filter {
            ["vad-clean","vad-quiet","vad-leadingNoise","vad-mixedNoise","vad-silenceOnly","vad-noiseOnly"].contains($0.id)
        } + [CaptionVADProbe.Case(id: "vad-extremeQuiet", clipID: extreme.clipID, input: extreme.input,
                                  nonSpeechRanges: CaptionVADProbe.padding(extreme.input))]
        for (index, item) in probes.enumerated() {
            let policies: [CaptionBlockGain.Policy] = index.isMultiple(of: 2) ? [.baseline,.boundedGain] : [.boundedGain,.baseline]
            for policy in policies {
                try await runAppleReplay(input: item.input,
                    corpusID: "acoustic-" + item.id + "-" + policy.rawValue,
                    vadProbe: item, fixedFormat: format, acousticPolicy: policy)
            }
        }
    }

    func testApplePrivateAcousticFourWay() async throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Private acoustic experiment requires a physical device")
        #else
        let corpus = try PrivateAcousticCorpus.bundled()
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "tr-TR")) else {
            throw XCTSkip("Apple Turkish dictation is unavailable")
        }
        let natural = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let proposed = await SpeechAnalyzer.bestAvailableAudioFormat(
            compatibleWith: [LiveCaptions.appleModule(locale)], considering: natural)
        let format = try XCTUnwrap(proposed)
        guard format.sampleRate == 16_000, format.channelCount == 1, format.commonFormat == .pcmFormatInt16 else {
            throw AppleSpeechInput.FormatError.unavailable
        }
        // Freeze all five inputs before the first recognition run.
        let inputs = try corpus.clips.map { ($0, try corpus.input(for: $0)) }
        let policies = PrivateAcousticPolicy.allCases
        for repeatIndex in 0..<2 {
            for (index, item) in inputs.enumerated() {
                let rotation = (index + repeatIndex * 2) % policies.count
                let order = (0..<policies.count).map { policies[($0 + rotation) % policies.count] }
                for policy in order {
                    try await runAppleReplay(input: item.1,
                        corpusID: "private-acoustic-\(item.0.id)-r\(repeatIndex + 1)-\(policy.rawValue)",
                        onsetPolicy: policy.gated ? .digitalSilenceOnly : nil,
                        fixedFormat: format, acousticPolicy: policy.gain,
                        privatePolicy: policy)
                }
            }
        }
        #endif
    }

    private func runAppleReplay(_ recording: CaptionReplayFixture.Recording) async throws {
        try await runAppleReplay(input: CaptionReplayFixture.load(recording))
    }

    private func runAppleReplay(input: CaptionReplayInput, corpusID: String? = nil,
                                onsetPolicy: AppleSpeechOnsetGate.Policy? = nil,
                                stressCase: CaptionOnsetStress.Case? = nil,
                                vadEnabled: Bool = false, vadProbe: CaptionVADProbe.Case? = nil,
                                vadSensitivity: SpeechDetector.SensitivityLevel = .low,
                                fixedFormat: AVAudioFormat? = nil, fixedVADPolicy: String? = nil,
                                safeGate: SafeVADOnsetGate? = nil, safePolicy: String? = nil,
                                acousticPolicy: CaptionBlockGain.Policy? = nil,
                                privatePolicy: PrivateAcousticPolicy? = nil) async throws {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "tr-TR")) else {
            throw XCTSkip("Apple Turkish dictation is unavailable on this device")
        }
        let module = LiveCaptions.appleModule(locale)
        let detector = vadEnabled ? SpeechDetector(detectionOptions: .init(sensitivityLevel: vadSensitivity), reportResults: true) : nil
        var modules: [any SpeechModule] = [module]
        if let detector { modules.append(detector) }
        if let install = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            try await install.downloadAndInstall()
        }
        #if targetEnvironment(simulator)
        let formats = await module.availableCompatibleAudioFormats
        try XCTSkipIf(formats.isEmpty, "Simulator has no Apple Turkish dictation audio format")
        #endif
        let analyzer = SpeechAnalyzer(modules: modules)
        if let fixedFormat {
            let verified = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules, considering: fixedFormat)
            guard verified == fixedFormat else {
                XCTFail("Fixed format changed for policy \(fixedVADPolicy ?? "unknown")")
                throw AppleSpeechInput.FormatError.unavailable
            }
        }
        let adapter = try await AppleSpeechInput(for: module, detector: detector, fixedFormat: fixedFormat)
        try await adapter.prepare(analyzer)
        let (stream, sink) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)
        var initialUsage = rusage()
        getrusage(RUSAGE_SELF, &initialUsage)
        let thermalStart = ProcessInfo.processInfo.thermalState.rawValue
        let onsetGate = onsetPolicy.map { AppleSpeechOnsetGate(policy: $0) }
        let trace = (safePolicy != nil || privatePolicy != nil) ? SafeOnsetForwardTrace() : nil
        let acoustic = acousticPolicy.map { CaptionAcousticProbe(policy: $0, retainPCM: privatePolicy == nil) }
        let clock = ContinuousClock()
        let start = clock.now
        let vadReader = Task { () throws -> [CaptionVADProbe.Observation] in
            guard let detector else { return [] }
            var events: [CaptionVADProbe.Observation] = []
            for try await result in detector.results {
                let received = start.duration(to: clock.now).secondsValue
                let lower = CMTimeConvertScale(result.range.start, timescale: Int32(CaptionReplayInput.sampleRate), method: .default)
                let upper = CMTimeConvertScale(result.range.end, timescale: Int32(CaptionReplayInput.sampleRate), method: .default)
                let valid = lower.isNumeric && upper.isNumeric && lower.value >= 0 && upper.value > lower.value
                events.append(.init(speechDetected: result.speechDetected,
                    startSample: valid ? Int(lower.value) : nil, endSample: valid ? Int(upper.value) : nil,
                    receivedAtSeconds: received))
            }
            return events
        }
        let reader = Task {
            var results: [(at: Double, text: String, final: Bool, samples: Range<Int>?)] = []
            for try await result in module.results {
                let received = start.duration(to: clock.now)
                let lower = CMTimeConvertScale(result.range.start, timescale: Int32(CaptionReplayInput.sampleRate), method: .default)
                let upper = CMTimeConvertScale(result.range.end, timescale: Int32(CaptionReplayInput.sampleRate), method: .default)
                let samples: Range<Int>? = lower.isNumeric && upper.isNumeric && lower.value >= 0 && upper.value > lower.value
                    ? Int(lower.value)..<Int(upper.value) : nil
                let original: Range<Int>?
                if let safeGate {
                    guard safeGate.snapshot().analyzerStartSample != nil else { continue }
                    original = samples.flatMap { safeGate.originalRange($0) }
                } else if let onsetGate {
                    // A result without forwarded input is not eligible for the gated path.
                    guard onsetGate.snapshot().analyzerStartSample != nil else { continue }
                    original = samples.flatMap { onsetGate.originalRange($0) }
                } else { original = samples }
                results.append((received.secondsValue, String(result.text.characters), result.isFinal, original))
            }
            return results
        }
        defer { sink.finish(); reader.cancel(); vadReader.cancel(); Task { await analyzer.cancelAndFinishNow() } }

        // Only the serial feeder accesses the converter once the analyzer is prepared.
        nonisolated(unsafe) let replayAdapter = adapter
        let deliveries = try await input.feed(from: start) { block in
            let forwarded = safeGate?.consume(block.samples, isLast: block.endSample == input.sampleCount)
                ?? onsetGate?.consume(block.samples) ?? block.samples
            // Quiet-prefix omission is intentional, not a rejected input block.
            if forwarded.isEmpty { return true }
            let analyzerInput: AnalyzerInput
            if let acoustic {
                let buffer = try acoustic.process(forwarded, index: block.index, adapter: replayAdapter)
                analyzerInput = AnalyzerInput(buffer: buffer)
            } else {
                analyzerInput = try replayAdapter.convert(forwarded)
            }
            if case .enqueued = sink.yield(analyzerInput) {
                trace?.record(forwarded, at: start.duration(to: clock.now).secondsValue)
                return true
            }
            return false
        }
        sink.finish()
        let noForwardedInput = trace?.snapshot().forwardedSamples == 0
        let closing: CaptionBenchmarkReport.ClosingMethod
        let results: [(at: Double, text: String, final: Bool, samples: Range<Int>?)]
        if noForwardedInput {
            // No recognition run is possible with no submitted audio. Cancel explicitly
            // and report that outcome rather than claiming an empty final.
            closing = .cancelWithoutForwardedInput
            await analyzer.cancelAndFinishNow()
            reader.cancel()
            _ = try? await reader.value
            results = []
        } else {
            closing = .finalizeAndFinishThroughEndOfInput
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            results = try await reader.value
        }
        let vadEvents = try await vadReader.value
        var finalUsage = rusage()
        getrusage(RUSAGE_SELF, &finalUsage)
        func cpuSeconds(_ usage: rusage) -> Double {
            Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
                + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        }
        let thermalEnd = ProcessInfo.processInfo.thermalState.rawValue
        let inputEndedAt = try XCTUnwrap(deliveries.last).actual
        let events: [[String: Any]] = results.map { result in
            ["at": result.at, "text": result.text, "final": result.final,
             "phase": CaptionReplayInput.phase(at: result.at, inputEndedAt: inputEndedAt)]
        }
        let final = results.filter(\.final).map(\.text).joined(separator: " ")
        var report: [String: Any] = [
            "engine": "appleSpeech", "locale": locale.identifier, "input": input.report(deliveries),
            "closePolicy": closing.rawValue,
            "events": events, "text": final,
            "cpuSeconds": cpuSeconds(finalUsage) - cpuSeconds(initialUsage),
            "processPeakRSSBytes": finalUsage.ru_maxrss,
            "thermalStart": thermalStart, "thermalEnd": thermalEnd,
            "resourceScope": "replay test process only; excludes separate speech service processes"
        ]
        if let onsetGate {
            let gate = onsetGate.snapshot()
            report["onsetGate"] = ["policy": onsetGate.policy.rawValue,
                                   "threshold": onsetGate.policy == .amplitude ? AppleSpeechOnsetGate.amplitudeThreshold : 0,
                                   "preRollSamples": AppleSpeechOnsetGate.preRollSamples,
                                   "inputSamples": gate.inputSamples, "forwardedSamples": gate.forwardedSamples,
                                   "omittedPrefixSamples": gate.omittedPrefixSamples,
                                   "bufferedSamples": gate.bufferedSamples,
                                   "analyzerStartSample": (gate.analyzerStartSample as Any?) ?? NSNull()]
        }
        if let vadProbe {
            var details: [String: Any] = [
                "id": vadProbe.id, "sourceClipID": (vadProbe.clipID as Any?) ?? NSNull(),
                "knownNonSpeechRanges": vadProbe.nonSpeechRanges.map { ["startSample": $0.lowerBound, "endSample": $0.upperBound] },
                "detectorEnabled": vadEnabled, "sensitivity": vadEnabled ? (vadSensitivity == .medium ? "medium" : "low") : "none",
                "analyzerSampleRate": adapter.analyzerSampleRate, "analyzerChannels": adapter.analyzerChannels,
                "events": try JSONSerialization.jsonObject(with: JSONEncoder().encode(vadEvents))
            ]
            if let fixedVADPolicy {
                let format = adapter.analyzerFormat
                let asbd = format.streamDescription.pointee
                details["fixedPolicy"] = fixedVADPolicy
                details["detectorResultSemantics"] = "documented-error-reporting-only"
                details["fixedAnalyzerFormat"] = [
                    "sampleRate": format.sampleRate, "channels": format.channelCount,
                    "commonFormat": format.commonFormat.rawValue, "interleaved": format.isInterleaved,
                    "formatID": asbd.mFormatID, "formatFlags": asbd.mFormatFlags,
                    "bytesPerPacket": asbd.mBytesPerPacket, "framesPerPacket": asbd.mFramesPerPacket,
                    "bytesPerFrame": asbd.mBytesPerFrame, "bitsPerChannel": asbd.mBitsPerChannel
                ] as [String: Any]
            }
            report["vadProbe"] = details
        }
        if let safePolicy, let trace {
            let format = adapter.analyzerFormat
            let asbd = format.streamDescription.pointee
            var details: [String: Any] = [
                "policy": safePolicy,
                "forwardTrace": try JSONSerialization.jsonObject(with: JSONEncoder().encode(trace.snapshot())),
                "analyzerFormat": [
                    "sampleRate": format.sampleRate, "channels": format.channelCount,
                    "commonFormat": format.commonFormat.rawValue, "interleaved": format.isInterleaved,
                    "formatID": asbd.mFormatID, "formatFlags": asbd.mFormatFlags,
                    "bytesPerPacket": asbd.mBytesPerPacket, "framesPerPacket": asbd.mFramesPerPacket,
                    "bytesPerFrame": asbd.mBytesPerFrame, "bitsPerChannel": asbd.mBitsPerChannel
                ] as [String: Any]
            ]
            if let safeGate {
                details["gate"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(safeGate.snapshot()))
                details["threshold"] = SafeVADOnsetGate.threshold
                details["preRollSamples"] = SafeVADOnsetGate.preRollSamples
                details["waitBudgetSamples"] = SafeVADOnsetGate.waitBudgetSamples
                details["modelRevision"] = SileroStreamingVAD.revision
            }
            report["safeOnset"] = details
        }
        if let privatePolicy, let trace {
            report["privateAcoustic"] = [
                "policy": privatePolicy.rawValue,
                "forwardTrace": try JSONSerialization.jsonObject(with: JSONEncoder().encode(trace.snapshot())),
                "conditioningOrder": "zeroOnlyBeforeGain",
                "rawPCMRetained": false
            ] as [String: Any]
        }
        if let acousticPolicy, let acoustic {
            let format = adapter.analyzerFormat
            let asbd = format.streamDescription.pointee
            report["acousticProbe"] = [
                "policy": acousticPolicy.rawValue,
                "targetRMS": CaptionBlockGain.targetRMS,
                "maxGain": CaptionBlockGain.maxGain,
                "peakCeiling": CaptionBlockGain.peakCeiling,
                "minimumRMS": CaptionBlockGain.minimumRMS,
                "rampSamples": CaptionBlockGain.rampSamples,
                "trace": try JSONSerialization.jsonObject(with: JSONEncoder().encode(acoustic.snapshot())),
                "analyzerFormat": [
                    "sampleRate": format.sampleRate, "channels": format.channelCount,
                    "commonFormat": format.commonFormat.rawValue, "interleaved": format.isInterleaved,
                    "formatID": asbd.mFormatID, "formatFlags": asbd.mFormatFlags,
                    "bytesPerPacket": asbd.mBytesPerPacket, "framesPerPacket": asbd.mFramesPerPacket,
                    "bytesPerFrame": asbd.mBytesPerFrame, "bitsPerChannel": asbd.mBitsPerChannel
                ] as [String: Any]
            ] as [String: Any]
        }
        if let stressCase {
            report["stressCase"] = ["condition": stressCase.condition.rawValue, "sourceClipID": stressCase.clipID,
                                    "sourceSignalStart": stressCase.sourceSignalStart, "sourceSignalEnd": stressCase.sourceSignalEnd]
        }
        let configuration: String?
        if let privatePolicy { configuration = "privateAcoustic-" + privatePolicy.rawValue + "-v1" }
        else if let acousticPolicy { configuration = "acoustic-" + acousticPolicy.rawValue + "-v1" }
        else if let safePolicy { configuration = "safeVadOnset-" + safePolicy + "-v1" }
        else if let fixedVADPolicy { configuration = "appleSpeechDetector-fixed-" + fixedVADPolicy + "-v1" }
        else { configuration = vadEnabled ? "appleSpeechDetector-low-v1" : onsetPolicy?.rawValue }
        let session = CaptionBenchmarkReport.replaySession(engine: .appleSpeech, model: nil,
            locale: locale.identifier, input: input, closingMethod: closing, configuration: configuration)
        let observations = results.map { result in
            CaptionBenchmarkCalculator.Observation(type: result.final ? .final : .partial,
                text: result.text, receivedAt: .seconds(result.at), audioSamples: result.samples)
        }
        let benchmark = CaptionBenchmarkCalculator.measure(session: session, observations: observations,
            inputEndedAt: .seconds(inputEndedAt),
            rejectedBlockCount: CaptionBenchmarkCalculator.rejectedBlocks(input: input, deliveries: deliveries))
        let benchmarkAttachment = try benchmark.attachment()
        if let corpusID { benchmarkAttachment.name = "Caption-benchmark-appleSpeech-\(corpusID).json" }
        add(benchmarkAttachment)
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted]),
                                       uniformTypeIdentifier: "public.json")
        attachment.name = corpusID.map { "Apple-Turkish-replay-\($0).json" } ?? "Apple-Turkish-replay.json"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(deliveries.allSatisfy(\.accepted))
        if corpusID == nil {
            XCTAssertTrue(results.contains { !$0.final && !$0.text.isEmpty }, "Expected a streaming partial")
            XCTAssertFalse(final.isEmpty)
        }
    }
}
