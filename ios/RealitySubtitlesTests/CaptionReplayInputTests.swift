import Foundation
import Synchronization
import XCTest

final class CaptionReplayInputTests: XCTestCase {
    func testNoiseIsDeterministicAndHasTenDecibelSNR() {
        let speech = (0..<16000).map { Float(sin(Double($0) * 0.1) * 0.1) }
        let mixed = CaptionReplayNoise.mix(speech)
        XCTAssertEqual(mixed, CaptionReplayNoise.mix(speech))
        XCTAssertEqual(mixed.count, speech.count)
        let signal = speech.reduce(0.0) { $0 + Double($1) * Double($1) }
        let noise = zip(mixed, speech).reduce(0.0) {
            let d = Double($1.0) - Double($1.1)
            return $0 + d * d
        }
        XCTAssertEqual(10 * log10(signal / noise), 10, accuracy: 0.0001)
        XCTAssertTrue(CaptionReplayNoise.mix(speech.map { $0 * 10 }).allSatisfy { abs($0) <= 0.99 })
        XCTAssertEqual(CaptionReplayNoise.mix([]), [])
    }

    func testBothReplaysUseIdenticalPCMAndPreserveTheShortLastBlock() {
        let speech = (1...1_607).map(Float.init)
        let apple = CaptionReplayInput(speech: speech)
        let whisper = CaptionReplayInput(speech: speech)
        let expected = Array(repeating: Float.zero, count: 16_000) + speech
            + Array(repeating: Float.zero, count: 64_000)

        for input in [apple, whisper] {
            XCTAssertEqual(input.blocks.flatMap(\.samples), expected)
            XCTAssertEqual(input.sampleCount, 81_607)
            XCTAssertEqual(input.duration.secondsValue, 81_607.0 / 16_000, accuracy: 1e-9)
            XCTAssertEqual(input.blocks.count, 52)
            XCTAssertTrue(input.blocks.dropLast().allSatisfy { $0.samples.count == 1_600 })
            XCTAssertEqual(input.blocks.last?.samples.count, 7)
        }
        XCTAssertEqual(apple.blocks.map(\.samples), whisper.blocks.map(\.samples))
    }

    func testOverdueFeedKeepsAbsoluteDeadlinesAndDeliversEveryBlockInOrder() async throws {
        let input = CaptionReplayInput(speech: (1...1_607).map(Float.init))
        let clock = ContinuousClock()
        let start = clock.now.advanced(by: .seconds(-6))
        let received = Mutex<[CaptionReplayInput.Block]>([])
        let deliveries = try await input.feed(from: start) { block in
            received.withLock { $0.append(block) }
            return block.index != 1
        }
        let blocks = received.withLock { $0 }
        XCTAssertEqual(blocks.map(\.index), Array(input.blocks.indices))
        XCTAssertEqual(blocks.flatMap(\.samples), input.blocks.flatMap(\.samples))
        XCTAssertEqual(deliveries.count, input.blocks.count)
        XCTAssertEqual(deliveries.filter { !$0.accepted }.count, 1)
        XCTAssertEqual(deliveries.filter(\.caughtUp).count, input.blocks.count - 1)

        for (index, delivery) in deliveries.enumerated() {
            let endSample = min((index + 1) * 1_600, 81_607)
            XCTAssertEqual(delivery.planned, Double(endSample) / 16_000, accuracy: 1e-9)
            XCTAssertGreaterThanOrEqual(delivery.actual, delivery.planned)
            if index > 0 {
                XCTAssertGreaterThan(delivery.planned, deliveries[index - 1].planned)
                XCTAssertGreaterThanOrEqual(delivery.actual, deliveries[index - 1].actual)
            }
        }
    }

    func testInputEndSeparatesFeedingFromClosingResults() {
        XCTAssertEqual(CaptionReplayInput.phase(at: 0.9, inputEndedAt: 1), "feeding")
        XCTAssertEqual(CaptionReplayInput.phase(at: 1, inputEndedAt: 1), "closing")
        XCTAssertEqual(CaptionReplayInput.phase(at: 1.1, inputEndedAt: 1), "closing")
    }
}
