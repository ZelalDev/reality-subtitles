import XCTest
@testable import RealitySubtitles

@MainActor
final class CaptionAcousticProbeTests: XCTestCase {
    func testBaselineIsBitExactAndSilencePreserved() throws {
        var baseline = CaptionBlockGain(policy: .baseline)
        let samples: [Float] = [0, -0.000001, 0.8, -0.4]
        XCTAssertEqual(try baseline.process(samples).samples.map(\.bitPattern), samples.map(\.bitPattern))
        var gain = CaptionBlockGain(policy: .boundedGain)
        _ = try gain.process(Array(repeating: 0.0001, count: 1600))
        XCTAssertTrue(try gain.process(Array(repeating: 0, count: 1600)).samples.allSatisfy { $0 == 0 })
    }

    func testQuietGainAndLoudTransitionStayBounded() throws {
        var gain = CaptionBlockGain(policy: .boundedGain)
        let quiet = try gain.process(Array(repeating: 0.0001, count: 1600))
        XCTAssertEqual(quiet.targetGain, 128)
        XCTAssertEqual(quiet.samples.last!, 0.0128, accuracy: 0.000001)
        let loud = try gain.process(Array(repeating: 0.8, count: 1600))
        XCTAssertTrue(loud.samples.allSatisfy { abs($0) <= 0.900001 })
        XCTAssertEqual(loud.targetGain, 1)
        XCTAssertEqual(loud.samples.last!, 0.8)
    }

    func testVeryLowSignalNotAmplifiedAndInvalidRejected() throws {
        var gain = CaptionBlockGain(policy: .boundedGain)
        let tiny = try gain.process([0.000001, -0.000001])
        XCTAssertEqual(tiny.targetGain, 1)
        XCTAssertThrowsError(try gain.process([.nan]))
        XCTAssertThrowsError(try gain.process([1.1]))
    }
}
