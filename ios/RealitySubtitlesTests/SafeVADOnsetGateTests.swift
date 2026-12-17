import CoreML
import XCTest
@testable import RealitySubtitles

@MainActor
final class SafeVADOnsetGateTests: XCTestCase {
    func testBudgetReleasesAllContentAndRebases() throws {
        let gate = SafeVADOnsetGate { _ in false }
        XCTAssertTrue(gate.consume(Array(repeating: 0, count: 3200)).isEmpty)
        let block = [Float(0.00001)] + Array(repeating: Float.zero, count: 800)
        XCTAssertTrue(gate.consume(block).isEmpty)
        let tail = Array(repeating: Float(0.00002), count: 800)
        XCTAssertEqual(gate.consume(tail), Array(repeating: 0, count: 1600) + block + tail)
        XCTAssertEqual(gate.snapshot().reason, .budget)
        XCTAssertEqual(gate.snapshot().analyzerStartSample, 1600)
        XCTAssertEqual(gate.originalRange(0..<10), 1600..<1610)
        XCTAssertEqual(gate.consume([0,1]), [0,1])
    }

    func testVoiceAndPredictionFailureOpenWithoutDiscardingContent() {
        let positive = SafeVADOnsetGate { $0.contains { $0 != 0 } }
        XCTAssertEqual(positive.consume([0,0,0.001]), [0,0,0.001])
        XCTAssertEqual(positive.snapshot().reason, .voice)
        let broken = SafeVADOnsetGate { _ in throw CocoaError(.fileReadCorruptFile) }
        XCTAssertTrue(broken.consume([0,0]).isEmpty)
        XCTAssertEqual(broken.consume([0.000001]), [0,0,0.000001])
        XCTAssertEqual(broken.snapshot().reason, .predictorFailure)
        XCTAssertEqual(broken.snapshot().predictorCalls, 1)
    }

    func testFinalFlushAndSilentOnly() {
        let gate = SafeVADOnsetGate { _ in false }
        XCTAssertTrue(gate.consume([0,0,0.0001]).isEmpty)
        XCTAssertEqual(gate.consume([0], isLast: true), [0,0,0.0001,0])
        XCTAssertEqual(gate.snapshot().reason, .endOfInput)
        let silent = SafeVADOnsetGate { _ in true }
        XCTAssertTrue(silent.consume(Array(repeating: 0, count: 2000), isLast: true).isEmpty)
        XCTAssertEqual(silent.snapshot().reason, .digitalSilenceOnly)
        XCTAssertEqual(silent.snapshot().bufferedSamples, 0)
    }

    func testExactSuffixAcrossDevelopmentStressMatrix() throws {
        let corpus = try CaptionCorpus.bundled()
        let model = try SileroStreamingVAD.loadModel(bundle: Bundle(for: Self.self))
        var cases = 0
        for clip in corpus.clips where clip.partition == .development {
            for condition in CaptionOnsetStress.Condition.allCases {
                let input = try CaptionOnsetStress.make(corpus: corpus, clipID: clip.id, condition: condition).input
                let predictor = try SileroStreamingVAD(model: model)
                let gate = SafeVADOnsetGate { samples in
                    try predictor.consume(samples).contains { $0.probability >= SafeVADOnsetGate.threshold }
                }
                let source = input.blocks.flatMap(\.samples)
                var forwarded: [Float] = []
                for block in input.blocks {
                    forwarded += gate.consume(block.samples, isLast: block.endSample == input.sampleCount)
                }
                let snapshot = gate.snapshot()
                let offset = try XCTUnwrap(snapshot.analyzerStartSample)
                XCTAssertTrue(source.prefix(offset).allSatisfy { $0 == 0 })
                XCTAssertEqual(forwarded, Array(source.dropFirst(offset)))
                XCTAssertEqual(snapshot.bufferedSamples, 0)
                XCTAssertLessThanOrEqual(snapshot.peakRetainedSamples, 3199)
                XCTAssertLessThanOrEqual(try XCTUnwrap(snapshot.openedAtInputSample) - (try XCTUnwrap(snapshot.firstNonzeroSample)), 3199)
                cases += 1
            }
        }
        XCTAssertEqual(cases, 24)
    }
}
