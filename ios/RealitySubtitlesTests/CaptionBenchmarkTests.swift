import Foundation
import XCTest

final class CaptionBenchmarkTests: XCTestCase {
    func testNormalPartialThenFinalUsesReplayTimeAndAudioEndLatency() throws {
        let report = measure([
            .init(type: .partial, text: "Vapur", receivedAt: .milliseconds(1_250), audioSamples: 8_000..<16_000),
            .init(type: .final, text: "Vapur kalktı.", receivedAt: .milliseconds(1_750), audioSamples: 8_000..<24_000)
        ])

        XCTAssertEqual(report.events.map(\.eventIndex), [0, 1])
        XCTAssertEqual(report.events.map(\.eventType), [.partial, .final])
        XCTAssertEqual(report.events[0].audioStartSample, 8_000)
        XCTAssertEqual(report.events[0].audioEndSample, 16_000)
        XCTAssertEqual(report.events[0].receivedAtSeconds, 1.25)
        XCTAssertEqual(try XCTUnwrap(report.events[0].estimatedAudioEndLatencyMs), 250, accuracy: 1e-9)
        XCTAssertNil(report.events[0].timingAnomaly)
        XCTAssertEqual(report.summary.firstNonEmptyPartialSeconds, 1.25)
        XCTAssertEqual(report.summary.firstNonEmptyFinalSeconds, 1.75)
        XCTAssertEqual(report.summary.firstResultSeconds, 1.25)
        XCTAssertEqual(report.summary.partialEventCount, 1)
        XCTAssertEqual(report.summary.finalEventCount, 1)
    }

    func testFirstResultCanBeFinalAndTranscriptContainsOnlyFinalText() {
        let report = measure([
            .init(type: .final, text: " İlk. ", receivedAt: .seconds(1), audioSamples: nil),
            .init(type: .partial, text: "taslak", receivedAt: .seconds(2), audioSamples: nil),
            .init(type: .final, text: "İkinci.", receivedAt: .seconds(3), audioSamples: nil)
        ])

        XCTAssertEqual(report.summary.firstResultSeconds, 1)
        XCTAssertEqual(report.summary.firstNonEmptyFinalSeconds, 1)
        XCTAssertEqual(report.summary.firstNonEmptyPartialSeconds, 2)
        XCTAssertEqual(report.summary.finalizedTranscript, "İlk. İkinci.")
    }

    func testBlankEventsStayInTraceAndAreIgnoredInSummary() {
        let report = measure([
            .init(type: .partial, text: "", receivedAt: .seconds(1), audioSamples: nil),
            .init(type: .final, text: " \n\t", receivedAt: .seconds(2), audioSamples: nil),
            .init(type: .partial, text: "İlk metin", receivedAt: .seconds(3), audioSamples: nil),
            .init(type: .final, text: "\n", receivedAt: .seconds(4), audioSamples: nil)
        ])

        XCTAssertEqual(report.events.count, 4)
        XCTAssertEqual(report.summary.firstResultSeconds, 3)
        XCTAssertEqual(report.summary.firstNonEmptyPartialSeconds, 3)
        XCTAssertNil(report.summary.firstNonEmptyFinalSeconds)
        XCTAssertEqual(report.summary.partialEventCount, 1)
        XCTAssertEqual(report.summary.finalEventCount, 0)
        XCTAssertEqual(report.summary.finalizedTranscript, "")

        let blankOnly = measure(Array(report.events.prefix(2)).map { event in
            .init(type: event.eventType, text: event.text, receivedAt: .seconds(event.receivedAtSeconds),
                  audioSamples: nil)
        })
        XCTAssertNil(blankOnly.summary.firstResultSeconds)
    }

    func testMultiplePartialsWithoutAFinal() {
        let report = measure([
            .init(type: .partial, text: "Bir", receivedAt: .seconds(1), audioSamples: nil),
            .init(type: .partial, text: "Bir vapur", receivedAt: .seconds(2), audioSamples: nil)
        ])

        XCTAssertEqual(report.summary.partialEventCount, 2)
        XCTAssertEqual(report.summary.firstNonEmptyPartialSeconds, 1)
        XCTAssertNil(report.summary.firstNonEmptyFinalSeconds)
        XCTAssertEqual(report.summary.finalEventCount, 0)
        XCTAssertEqual(report.summary.finalizedTranscript, "")
    }

    func testAbsentAndInvalidRangesHaveNoLatencyEstimate() {
        let report = measure([
            .init(type: .partial, text: "eksik", receivedAt: .seconds(1), audioSamples: nil),
            .init(type: .final, text: "boş", receivedAt: .seconds(2), audioSamples: 100..<100),
            .init(type: .final, text: "negatif", receivedAt: .seconds(3), audioSamples: -1..<100),
            .init(type: .final, text: "girdi dışında", receivedAt: .seconds(4), audioSamples: 10..<100_000)
        ])

        for event in report.events {
            XCTAssertNil(event.audioStartSample)
            XCTAssertNil(event.audioEndSample)
            XCTAssertNil(event.estimatedAudioEndLatencyMs)
            XCTAssertNil(event.timingAnomaly)
        }
    }

    func testNegativeLatencyIsPreservedAndFlagged() throws {
        let report = measure([
            .init(type: .partial, text: "erken", receivedAt: .milliseconds(875), audioSamples: 8_000..<16_000),
            .init(type: .partial, text: "sınır", receivedAt: .seconds(1), audioSamples: 8_000..<16_000)
        ])

        XCTAssertEqual(try XCTUnwrap(report.events[0].estimatedAudioEndLatencyMs), -125, accuracy: 1e-9)
        XCTAssertEqual(report.events[0].timingAnomaly, .negativeAudioEndLatency)
        XCTAssertEqual(report.events[1].estimatedAudioEndLatencyMs, 0)
        XCTAssertNil(report.events[1].timingAnomaly)
    }

    func testPhaseUsesActualInputEndRatherThanNominalInputDuration() {
        let report = measure([
            .init(type: .partial, text: "taslak", receivedAt: .milliseconds(5_500), audioSamples: nil),
            .init(type: .final, text: "Bitti.", receivedAt: .seconds(6), audioSamples: nil),
            .init(type: .final, text: "Son.", receivedAt: .milliseconds(6_250), audioSamples: nil)
        ])

        XCTAssertEqual(report.session.inputDurationSeconds, 5.1, accuracy: 1e-9)
        XCTAssertEqual(report.inputEndedAtSeconds, 6)
        XCTAssertEqual(report.events.map(\.phase), [.feeding, .closing, .closing])
    }

    func testJSONRoundTripPreservesMetadataEventsAndOptionalMetrics() throws {
        let report = measure([
            .init(type: .final, text: "Bitti.", receivedAt: .seconds(6), audioSamples: nil)
        ], rejectedBlockCount: 2)
        let encoded = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(CaptionBenchmarkReport.self, from: encoded)

        XCTAssertEqual(decoded, report)
        XCTAssertEqual(decoded.schemaVersion, 1)
        XCTAssertEqual(decoded.session.engine, .appleSpeech)
        XCTAssertEqual(decoded.session.environment, .synthetic)
        XCTAssertEqual(decoded.session.inputSampleCount, 81_600)
        XCTAssertEqual(decoded.session.sampleRate, 16_000)
        XCTAssertEqual(decoded.session.blockCount, 51)
        XCTAssertEqual(decoded.summary.rejectedBlockCount, 2)
        XCTAssertNil(decoded.events.first?.estimatedAudioEndLatencyMs)
        XCTAssertNil(decoded.summary.firstNonEmptyPartialSeconds)
    }

    func testRejectedBlocksIncludeFeederRejectionAndWindowSuffixWithoutDoubleCounting() {
        let input = CaptionReplayInput(speech: Array(repeating: 0.25, count: 1_600))
        let deliveries = input.blocks.map { block in
            CaptionReplayInput.Delivery(planned: block.deliveryOffset.secondsValue,
                actual: block.deliveryOffset.secondsValue, accepted: block.index != 0 && block.index != 50,
                caughtUp: false)
        }
        XCTAssertEqual(CaptionBenchmarkCalculator.rejectedBlocks(input: input, deliveries: deliveries,
            rejectedSuffixSamples: 3_200), 3)
    }

    func testPCMHashIdentifiesContentNotJustDuration() {
        func session(_ value: Float) -> CaptionBenchmarkReport.Session {
            .init(engine: .appleSpeech, model: nil, locale: "tr-TR", deviceModel: "test",
                  osVersion: "test", environment: .synthetic,
                  input: CaptionReplayInput(speech: [value]), closingMethod: .finalizeAndFinishThroughEndOfInput)
        }
        XCTAssertEqual(session(0.25).inputPCMHash, session(0.25).inputPCMHash)
        XCTAssertNotEqual(session(0.25).inputPCMHash, session(0.5).inputPCMHash)
        XCTAssertEqual(session(0.25).inputPCMHash?.count, 64)
    }

    private func measure(_ observations: [CaptionBenchmarkCalculator.Observation],
                         rejectedBlockCount: Int = 0) -> CaptionBenchmarkReport {
        let input = CaptionReplayInput(speech: Array(repeating: 0.25, count: 1_600))
        let session = CaptionBenchmarkReport.Session(
            engine: .appleSpeech, model: nil, locale: "tr-TR",
            deviceModel: "Synthetic fixture", osVersion: "Synthetic fixture", environment: .synthetic,
            input: input, closingMethod: .finalizeAndFinishThroughEndOfInput
        )
        return CaptionBenchmarkCalculator.measure(session: session, observations: observations,
                                                  inputEndedAt: .seconds(6), rejectedBlockCount: rejectedBlockCount)
    }
}
