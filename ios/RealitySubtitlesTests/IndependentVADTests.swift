import CoreML
import CryptoKit
import Foundation
import XCTest
@testable import RealitySubtitles

@MainActor
final class IndependentVADTests: XCTestCase {
    struct CaseReport: Codable {
        let id: String
        let sourceClipID: String?
        let sampleCount: Int
        let inputPCMHash: String
        let knownNonSpeechRanges: [[Int]]
        let frames: [SileroStreamingVAD.Frame]
        let totalProcessingMs: Double
    }

    struct Report: Encodable {
        let schemaVersion = 1
        let model = SileroStreamingVAD.modelName
        let revision = SileroStreamingVAD.revision
        let sampleRate = SileroStreamingVAD.sampleRate
        let frameSamples = SileroStreamingVAD.frameSamples
        let contextSamples = SileroStreamingVAD.contextSamples
        let computeUnits = "cpuOnly"
        let deviceModel: String
        let osVersion: String
        let environment: String
        let thermalStart: Int
        let thermalEnd: Int
        let cases: [CaseReport]
    }

    private func evaluate(_ probe: CaptionVADProbe.Case, model: MLModel) throws -> CaseReport {
        let stream = try SileroStreamingVAD(model: model)
        let clock = ContinuousClock()
        let start = clock.now
        var frames: [SileroStreamingVAD.Frame] = []
        var hash = SHA256()
        for block in probe.input.blocks {
            frames += try stream.consume(block.samples)
            for sample in block.samples {
                var bits = sample.bitPattern.littleEndian
                withUnsafeBytes(of: &bits) { hash.update(bufferPointer: $0) }
            }
        }
        frames += try stream.finish()
        let elapsed = start.duration(to: clock.now).secondsValue * 1000
        XCTAssertEqual(frames.first?.startSample, 0)
        XCTAssertEqual(frames.last?.endSample, probe.input.sampleCount)
        XCTAssertEqual(frames.count, (probe.input.sampleCount + 511) / 512)
        XCTAssertTrue(zip(frames, frames.dropFirst()).allSatisfy { $0.endSample == $1.startSample })
        return CaseReport(id: probe.id, sourceClipID: probe.clipID, sampleCount: probe.input.sampleCount,
            inputPCMHash: hash.finalize().map { String(format: "%02x", $0) }.joined(),
            knownNonSpeechRanges: probe.nonSpeechRanges.map { [$0.lowerBound, $0.upperBound] },
            frames: frames, totalProcessingMs: elapsed)
    }

    // Real model with different feeder chunk boundaries must make equivalent decisions.
    func testSileroStreamingChunkInvariance() throws {
        let model = try SileroStreamingVAD.loadModel(bundle: Bundle(for: Self.self))
        let corpus = try CaptionCorpus.bundled()
        let pcm = try corpus.input(for: "corpus-fleurs-005").blocks.flatMap(\.samples)
        let single = try SileroStreamingVAD(model: model)
        let expected = try single.consume(pcm) + single.finish()
        let chunked = try SileroStreamingVAD(model: model)
        var actual: [SileroStreamingVAD.Frame] = []
        for offset in stride(from: 0, to: pcm.count, by: 317) {
            actual += try chunked.consume(Array(pcm[offset..<min(offset + 317, pcm.count)]))
        }
        actual += try chunked.finish()
        XCTAssertEqual(expected.count, actual.count)
        for (a, b) in zip(expected, actual) {
            XCTAssertEqual(a.startSample, b.startSample)
            XCTAssertEqual(a.endSample, b.endSample)
            XCTAssertEqual(a.probability, b.probability, accuracy: 0.0001)
        }
        XCTAssertThrowsError(try chunked.consume([0]))
        let invalid = try SileroStreamingVAD(model: model)
        XCTAssertThrowsError(try invalid.consume([Float.nan]))
        XCTAssertTrue(try invalid.finish().isEmpty)
    }

    func testSileroDevelopmentProbe() throws {
        let model = try SileroStreamingVAD.loadModel(bundle: Bundle(for: Self.self))
        let corpus = try CaptionCorpus.bundled()
        let thermalStart = ProcessInfo.processInfo.thermalState.rawValue
        var reports: [CaseReport] = []
        for clip in corpus.clips where clip.partition == .development {
            let clean = try corpus.input(for: clip.id)
            var probes = [CaptionVADProbe.Case(id: "clean-" + clip.id, clipID: clip.id, input: clean,
                                                nonSpeechRanges: CaptionVADProbe.padding(clean))]
            for condition in CaptionOnsetStress.Condition.allCases {
                let stress = try CaptionOnsetStress.make(corpus: corpus, clipID: clip.id, condition: condition)
                probes.append(.init(id: condition.rawValue + "-" + clip.id, clipID: clip.id, input: stress.input,
                                    nonSpeechRanges: CaptionVADProbe.padding(stress.input)))
            }
            let pcm = clean.blocks.flatMap(\.samples)
            let source = Array(pcm[clean.leadingPaddingSampleCount..<(clean.leadingPaddingSampleCount + clean.speechSampleCount)])
            let mixed = CaptionReplayInput(speech: CaptionReplayNoise.mix(source))
            probes.append(.init(id: "mixedNoise-" + clip.id, clipID: clip.id, input: mixed,
                                nonSpeechRanges: CaptionVADProbe.padding(mixed)))
            for probe in probes { reports.append(try evaluate(probe, model: model)) }
        }
        for control in try CaptionVADProbe.cases(corpus: corpus) where control.clipID == nil {
            reports.append(try evaluate(control, model: model))
        }
        let identity = CaptionBenchmarkReport.replaySession(engine: .appleSpeech, model: nil,
            locale: "tr-TR", input: CaptionReplayInput(speech: [0]), closingMethod: .finalizeAndFinishThroughEndOfInput)
        let report = Report(deviceModel: identity.deviceModel, osVersion: identity.osVersion,
                            environment: identity.environment.rawValue, thermalStart: thermalStart,
                            thermalEnd: ProcessInfo.processInfo.thermalState.rawValue, cases: reports)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let attachment = XCTAttachment(data: try encoder.encode(report), uniformTypeIdentifier: "public.json")
        attachment.name = "Silero-development-probe.json"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(reports.count, 38)
    }
}
