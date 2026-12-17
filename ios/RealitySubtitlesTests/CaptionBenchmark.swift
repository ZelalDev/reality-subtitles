import Foundation
import Darwin
import CryptoKit

struct CaptionBenchmarkReport: Codable, Equatable, Sendable {
    enum Engine: String, Codable, Sendable {
        case appleSpeech, whisperKit
    }

    enum Environment: String, Codable, Sendable {
        case simulator, physicalDevice, synthetic
    }

    enum ClosingMethod: String, Codable, Sendable {
        case finalizeAndFinishThroughEndOfInput
        case cancelWithoutForwardedInput
        case lastEligibleSnapshotThenFinishWindow
    }

    enum EventType: String, Codable, Sendable {
        case partial, final
    }

    struct Session: Codable, Equatable, Sendable {
        let sessionID: UUID
        let engine: Engine
        let model: String?
        let locale: String
        let deviceModel: String
        let osVersion: String
        let environment: Environment
        let inputPCMHash: String?
        let inputSampleCount: Int
        let sampleRate: Int
        let inputDurationSeconds: Double
        let blockCount: Int
        let closingMethod: ClosingMethod
        let configuration: String?

        init(sessionID: UUID = UUID(), engine: Engine, model: String?, locale: String,
             deviceModel: String, osVersion: String, environment: Environment, input: CaptionReplayInput,
             closingMethod: ClosingMethod, configuration: String? = nil) {
            self.sessionID = sessionID
            self.engine = engine
            self.model = model
            self.locale = locale
            self.deviceModel = deviceModel
            self.osVersion = osVersion
            self.environment = environment
            var hash = SHA256()
            for block in input.blocks {
                let bits = block.samples.map { $0.bitPattern.littleEndian }
                bits.withUnsafeBytes { hash.update(data: Data($0)) }
            }
            inputPCMHash = hash.finalize().map { String(format: "%02x", $0) }.joined()
            inputSampleCount = input.sampleCount
            sampleRate = CaptionReplayInput.sampleRate
            inputDurationSeconds = input.duration.secondsValue
            blockCount = input.blocks.count
            self.closingMethod = closingMethod
            self.configuration = configuration
        }
    }

    struct Event: Codable, Equatable, Sendable {
        enum TimingAnomaly: String, Codable, Sendable {
            case negativeAudioEndLatency
        }

        let eventIndex: Int
        let eventType: EventType
        let phase: CaptionReplayInput.Phase
        let text: String
        let audioStartSample: Int?
        let audioEndSample: Int?
        let receivedAtSeconds: Double
        let estimatedAudioEndLatencyMs: Double?
        let timingAnomaly: TimingAnomaly?
    }

    struct Summary: Codable, Equatable, Sendable {
        let firstNonEmptyPartialSeconds: Double?
        let firstNonEmptyFinalSeconds: Double?
        let firstResultSeconds: Double?
        let partialEventCount: Int
        let finalEventCount: Int
        let finalizedTranscript: String
        let rejectedBlockCount: Int
    }

    let schemaVersion: Int
    let session: Session
    let inputEndedAtSeconds: Double
    let events: [Event]
    let summary: Summary
}

enum CaptionBenchmarkCalculator {
    struct Observation: Sendable {
        let type: CaptionBenchmarkReport.EventType
        let text: String
        // Elapsed time from the common monotonic replay start.
        let receivedAt: Duration
        // Supply an input-relative sample range only when it describes this recognition result.
        let audioSamples: Range<Int>?
    }

    static func measure(session: CaptionBenchmarkReport.Session, observations: [Observation],
                        inputEndedAt: Duration, rejectedBlockCount: Int) -> CaptionBenchmarkReport {
        let inputEndedAtSeconds = inputEndedAt.secondsValue
        let events = observations.enumerated().map { index, observation in
            let receivedAt = observation.receivedAt.secondsValue
            let samples = observation.audioSamples.flatMap { range in
                validAudioRange(range, session: session)
            }
            let latency = samples.map { (receivedAt - Double($0.upperBound) / Double(session.sampleRate)) * 1_000 }
            return CaptionBenchmarkReport.Event(
                eventIndex: index, eventType: observation.type,
                phase: .init(at: receivedAt, inputEndedAt: inputEndedAtSeconds),
                text: observation.text, audioStartSample: samples?.lowerBound, audioEndSample: samples?.upperBound,
                receivedAtSeconds: receivedAt, estimatedAudioEndLatencyMs: latency,
                timingAnomaly: latency.flatMap { $0 < 0 ? .negativeAudioEndLatency : nil }
            )
        }

        var firstPartial: Double?
        var firstFinal: Double?
        var partialCount = 0
        var finalTexts: [String] = []
        for event in events {
            let text = event.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            switch event.eventType {
            case .partial:
                partialCount += 1
                firstPartial = min(firstPartial ?? event.receivedAtSeconds, event.receivedAtSeconds)
            case .final:
                finalTexts.append(text)
                firstFinal = min(firstFinal ?? event.receivedAtSeconds, event.receivedAtSeconds)
            }
        }

        let summary = CaptionBenchmarkReport.Summary(
            firstNonEmptyPartialSeconds: firstPartial, firstNonEmptyFinalSeconds: firstFinal,
            firstResultSeconds: [firstPartial, firstFinal].compactMap { $0 }.min(),
            partialEventCount: partialCount, finalEventCount: finalTexts.count,
            finalizedTranscript: finalTexts.joined(separator: " "), rejectedBlockCount: rejectedBlockCount
        )
        return CaptionBenchmarkReport(schemaVersion: 1, session: session, inputEndedAtSeconds: inputEndedAtSeconds,
                                      events: events, summary: summary)
    }

    private static func validAudioRange(_ range: Range<Int>, session: CaptionBenchmarkReport.Session) -> Range<Int>? {
        guard session.sampleRate > 0, !range.isEmpty, range.lowerBound >= 0,
              range.upperBound <= session.inputSampleCount else { return nil }
        return range
    }
}


extension CaptionBenchmarkReport {
    static func replaySession(engine: Engine, model: String?, locale: String, input: CaptionReplayInput,
                              closingMethod: ClosingMethod, configuration: String? = nil) -> Session {
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { bytes in
            String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        #if targetEnvironment(simulator)
        let environment: Environment = .simulator
        let device = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine
        #else
        let environment: Environment = .physicalDevice
        let device = machine
        #endif
        return Session(engine: engine, model: model, locale: locale, deviceModel: device,
                       osVersion: ProcessInfo.processInfo.operatingSystemVersionString, environment: environment,
                       input: input, closingMethod: closingMethod, configuration: configuration)
    }


}

extension CaptionBenchmarkCalculator {
    static func rejectedBlocks(input: CaptionReplayInput, deliveries: [CaptionReplayInput.Delivery],
                               rejectedSuffixSamples: Int = 0) -> Int {
        zip(input.blocks, deliveries).filter { block, delivery in
            !delivery.accepted || block.endSample > input.sampleCount - rejectedSuffixSamples
        }.count
    }
}
