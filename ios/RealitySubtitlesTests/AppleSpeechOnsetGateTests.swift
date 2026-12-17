import XCTest
@testable import RealitySubtitles

final class AppleSpeechOnsetGateTests: XCTestCase {
    func testRetainsPreRollAndRebasesRange() {
        let gate = AppleSpeechOnsetGate()
        XCTAssertTrue(gate.consume(Array(repeating: 0, count: 16_000)).isEmpty)
        let signal: [Float] = [0.01, -0.02, 0.03]
        XCTAssertEqual(gate.consume(signal), Array(repeating: 0, count: 1_600) + signal)
        XCTAssertEqual(gate.snapshot().analyzerStartSample, 14_400)
        XCTAssertEqual(gate.originalRange(0..<1603), 14_400..<16_003)
        XCTAssertEqual(gate.snapshot().forwardedSamples, 1_603)
    }

    func testImmediateSpeechAndLaterSilenceUnchanged() {
        let gate = AppleSpeechOnsetGate()
        let first: [Float] = [0.004, 0, -0.01]
        XCTAssertEqual(gate.consume(first), first)
        let pause = Array(repeating: Float.zero, count: 32_000)
        XCTAssertEqual(gate.consume(pause), pause)
        XCTAssertEqual(gate.snapshot().omittedPrefixSamples, 0)
    }

    func testMidBlockOnsetPreservesExactSuffixAcrossBoundaries() {
        let gate = AppleSpeechOnsetGate()
        let quiet = Array(repeating: Float(0.0005), count: 1_000)
        XCTAssertTrue(gate.consume(quiet).isEmpty)
        let next = quiet + [0.002, 0.0002]
        XCTAssertEqual(gate.consume(next), Array(repeating: Float(0.0005), count: 1_600) + [0.002, 0.0002])
        XCTAssertEqual(gate.snapshot().analyzerStartSample, 400)
        XCTAssertEqual(gate.snapshot().inputSamples, 2_002)
        XCTAssertEqual(gate.snapshot().forwardedSamples, 1_602)
    }

    func testLongSilenceBoundedAndNoRange() {
        let gate = AppleSpeechOnsetGate()
        for _ in 0..<100 { XCTAssertTrue(gate.consume(Array(repeating: 0, count: 1_600)).isEmpty) }
        XCTAssertNil(gate.originalRange(0..<1))
        XCTAssertEqual(gate.snapshot().bufferedSamples, 1_600)
        XCTAssertEqual(gate.snapshot().forwardedSamples, 0)
    }

    func testShortQuietPrefixIsNotDiscarded() {
        let gate = AppleSpeechOnsetGate()
        XCTAssertTrue(gate.consume([0, 0.0002]).isEmpty)
        XCTAssertEqual(gate.consume([-0.001, 0.005]), [0, 0.0002, -0.001, 0.005])
        XCTAssertEqual(gate.snapshot().analyzerStartSample, 0)
    }
}

extension AppleSpeechOnsetGateTests {
    func testZeroOnlyPreservesSubthresholdAndNonfiniteSamples() {
        let gate = AppleSpeechOnsetGate(policy: .digitalSilenceOnly)
        XCTAssertTrue(gate.consume(Array(repeating: 0, count: 16_000)).isEmpty)
        let weak: [Float] = [Float.leastNonzeroMagnitude, -0.000001, 0]
        XCTAssertEqual(gate.consume(weak), Array(repeating: 0, count: 1_600) + weak)
        XCTAssertEqual(gate.snapshot().analyzerStartSample, 14_400)
        let invalid = AppleSpeechOnsetGate(policy: .digitalSilenceOnly)
        XCTAssertTrue(invalid.consume([.nan]).first?.isNaN == true)
        XCTAssertEqual(invalid.snapshot().analyzerStartSample, 0)
    }

    func testCorpusStressMatrixPreservesAllNonzeroSamplesInZeroOnlyPolicy() throws {
        let corpus = try CaptionCorpus.bundled()
        var report: [[String: Any]] = []
        var v1LostNonzero = 0
        var v1NeverOpened = 0
        for clip in corpus.clips where clip.partition == .development {
            for condition in CaptionOnsetStress.Condition.allCases {
                let item = try CaptionOnsetStress.make(corpus: corpus, clipID: clip.id, condition: condition)
                let samples = item.input.blocks.flatMap(\.samples)
                let expectedNonzero = samples.firstIndex { $0 != 0 }
                XCTAssertNotNil(expectedNonzero)
                for policy in [AppleSpeechOnsetGate.Policy.amplitude, .digitalSilenceOnly] {
                    let gate = AppleSpeechOnsetGate(policy: policy)
                    let output = item.input.blocks.flatMap { gate.consume($0.samples) }
                    let snapshot = gate.snapshot()
                    let start = snapshot.analyzerStartSample
                    let omitted = start ?? samples.count // no onset: never forwarded any samples
                    let nonzeroOmitted = samples.prefix(omitted).filter { $0 != 0 }.count
                    if let start {
                        XCTAssertEqual(output, Array(samples[start...]), "\(item.id) \(policy.rawValue)")
                        XCTAssertEqual(snapshot.forwardedSamples, samples.count - start)
                        XCTAssertEqual(gate.originalRange(0..<1), start..<(start+1))
                    } else {
                        XCTAssertTrue(output.isEmpty)
                    }
                    if policy == .digitalSilenceOnly {
                        XCTAssertEqual(start, expectedNonzero.map { max(0, $0 - AppleSpeechOnsetGate.preRollSamples) })
                        XCTAssertEqual(nonzeroOmitted, 0, item.id)
                    } else {
                        if nonzeroOmitted > 0 { v1LostNonzero += 1 }
                        if start == nil { v1NeverOpened += 1 }
                    }
                    report.append(["case": item.id, "policy": policy.rawValue,
                                   "inputSamples": snapshot.inputSamples, "forwardedSamples": snapshot.forwardedSamples,
                                   "analyzerStartSample": (start as Any?) ?? NSNull(),
                                   "nonzeroOmittedSamples": nonzeroOmitted])
                }
            }
        }
        XCTAssertEqual(report.count, 48)
        XCTAssertGreaterThan(v1LostNonzero, 0)
        XCTAssertEqual(v1NeverOpened, 6)
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]), uniformTypeIdentifier: "public.json")
        attachment.name = "Onset-stress-matrix.json"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
