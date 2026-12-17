import XCTest
import WhisperKit
@testable import RealitySubtitles

final class WhisperStreamingPolicyTests: XCTestCase {
    func testWordGroupsCommitPrefixBeforeWholeSegmentAgrees() {
        let policy = WhisperStreamingPolicy.timedWordGroups
        let first = segment(["Bugün", " İstanbul", " çok", " güzel", " ama", " yağmur"])
        let next = segment(["Bugün", " İstanbul", " çok", " güzel", " ve", " güneşli"])
        var stabilizer = CaptionStabilizer()
        let rate = 16000
        let initial = stabilizer.apply(policy.hypotheses([first]), offset: 0, count: 6 * rate,
                                       trailingSilence: 0, rate: rate)
        XCTAssertTrue(initial.finalized.isEmpty)
        let updated = stabilizer.apply(policy.hypotheses([next]), offset: 0, count: 7 * rate,
                                       trailingSilence: 0, rate: rate)
        XCTAssertEqual(updated.finalized.map(\.text), ["Bugün İstanbul çok güzel"])
        XCTAssertEqual(updated.resolvedSamples, 4 * rate)
        XCTAssertEqual(updated.provisional, "ve güneşli")
    }

    func testInvalidOrMissingWordTimingFallsBackWithoutInventingBoundaries() {
        var input = segment(["Bir", " iki", " üç", " dört", " beş"])
        input.words?[2].end = .nan
        let invalid = WhisperStreamingPolicy.timedWordGroups.hypotheses([input])
        XCTAssertEqual(invalid.count, 1)
        XCTAssertEqual(invalid.first?.text, input.text)
        input.words = nil
        XCTAssertEqual(WhisperStreamingPolicy.timedWordGroups.hypotheses([input]).count, 1)
        input = segment(["Bir", " iki", " üç", " dört", " beş"])
        input.text = "Bambaşka"
        XCTAssertEqual(WhisperStreamingPolicy.timedWordGroups.hypotheses([input]).first?.text, "Bambaşka")
        XCTAssertEqual(WhisperStreamingPolicy.segmentAgreement.hypotheses([segment(["Bir", " iki", " üç", " dört", " beş"])]).count, 1)
    }

    func testAdaptiveCadenceClampsThresholdAndPreservesPauseTrigger() throws {
        let policy = WhisperStreamingPolicy.adaptiveCadence
        let rate = LiveWindow.rate
        XCTAssertEqual(policy.minimumNewSamples(lastDecodeSeconds: 0, rate: rate), rate)
        XCTAssertEqual(policy.minimumNewSamples(lastDecodeSeconds: 2, rate: rate), 2 * rate)
        XCTAssertEqual(policy.minimumNewSamples(lastDecodeSeconds: 8, rate: rate), 3 * rate)
        XCTAssertEqual(WhisperStreamingPolicy.segmentAgreement.minimumNewSamples(lastDecodeSeconds: 8, rate: rate), rate)
        let window = LiveWindow()
        window.append(Array(repeating: 1, count: rate))
        let initial = try XCTUnwrap(window.snapshot(after: 0))
        window.append(Array(repeating: 0, count: rate / 2), voiced: false)
        XCTAssertNil(try window.snapshot(after: initial.audio.count, minimumNewSamples: 3 * rate))
        window.append(Array(repeating: 0, count: rate / 2), voiced: false)
        let paused = try XCTUnwrap(window.snapshot(after: initial.audio.count, minimumNewSamples: 3 * rate))
        XCTAssertEqual(paused.trailingSilence, rate)
    }

    func testCommitContextUsesOnlyFinalizedAdjacentTextAndClearsAtSilence() {
        var context = WhisperCommitContext()
        let rate = 16000
        let update = CaptionStabilizer.Update(finalized: [.init(id: 0, text: (1...20).map { "kelime\($0)" }.joined(separator: " "), samples: 0..<rate)], stable: "taslak", provisional: "güvensiz", resolvedSamples: rate, unrecognizedSamples: 0)
        context.record(update, offset: 0, trailingSilence: 0, rate: rate)
        XCTAssertEqual(context.text(at: rate)?.split(separator: " ").count, 16)
        XCTAssertTrue(context.text(at: rate)?.hasPrefix("kelime5 ") == true)
        XCTAssertNil(context.text(at: rate + 1))
        XCTAssertFalse(context.text(at: rate)?.contains("taslak") == true)
        context.record(update, offset: rate, trailingSilence: rate, rate: rate)
        XCTAssertNil(context.text(at: 2 * rate))
    }

    func testWindowAwareCadencePreservesPCMAndPause() throws {
        let rate = LiveWindow.rate
        let window = LiveWindow()
        window.append(Array(repeating: 1, count: 6 * rate))
        let first = try XCTUnwrap(window.snapshot(after: 0, windowAware: true))
        XCTAssertEqual(first.audio.count, 6 * rate)
        window.append(Array(repeating: 1, count: rate))
        XCTAssertNil(try window.snapshot(after: first.audio.count, windowAware: true))
        window.append(Array(repeating: 0, count: rate), voiced: false)
        let pause = try XCTUnwrap(window.snapshot(after: first.audio.count + rate, windowAware: true))
        XCTAssertEqual(pause.audio.count, 8 * rate)
        XCTAssertEqual(pause.offset, 0)
        XCTAssertEqual(pause.trailingSilence, rate)
    }

    func testBoundedDecoderRetriesOnlyLimitsNonEndpointBudget() {
        let baseline = WhisperStreamingPolicy.segmentAgreement.decodeOptions()
        let policy = WhisperStreamingPolicy.boundedDecoderRetries
        XCTAssertEqual(baseline.temperatureFallbackCount, 5)
        XCTAssertEqual(policy.decodeOptions().temperatureFallbackCount, 2)
        XCTAssertEqual(policy.decodeOptions(reachedSilenceEndpoint: true).temperatureFallbackCount, baseline.temperatureFallbackCount)
        XCTAssertEqual(policy.decodeOptions().logProbThreshold, baseline.logProbThreshold)
        XCTAssertEqual(policy.decodeOptions().temperature, baseline.temperature)
        XCTAssertEqual(policy.decodeOptions().wordTimestamps, baseline.wordTimestamps)
    }

    func testConfidenceGateRequiresTwoAdjacentWindowsAndResets() {
        let rate = 16000
        var gate = WhisperRetryConfidence()
        var good = segment(["Merhaba"])
        good.tokens = [1]
        good.temperature = 0
        good.avgLogprob = -0.4
        XCTAssertTrue(WhisperRetryConfidence.confident(good))
        XCTAssertFalse(gate.permitsReducedBudget(offset: 0, count: 2 * rate, rate: rate))
        gate.observe([good], offset: 0, count: rate, resolvedSamples: 0, trailingSilence: 0, rate: rate)
        XCTAssertFalse(gate.permitsReducedBudget(offset: 0, count: 2 * rate, rate: rate))
        gate.observe([good], offset: 0, count: 2 * rate, resolvedSamples: 0, trailingSilence: 0, rate: rate)
        XCTAssertTrue(gate.permitsReducedBudget(offset: 0, count: 3 * rate, rate: rate))
        XCTAssertFalse(gate.permitsReducedBudget(offset: 0, count: 5 * rate, rate: rate))
        XCTAssertFalse(gate.permitsReducedBudget(offset: rate, count: 2 * rate, rate: rate))
        good.avgLogprob = .nan
        gate.observe([good], offset: 0, count: 3 * rate, resolvedSamples: 0, trailingSilence: 0, rate: rate)
        XCTAssertFalse(gate.permitsReducedBudget(offset: 0, count: 4 * rate, rate: rate))
    }

    func testConfidenceRetryBudgetIsConservativeAtEndpoint() {
        let policy = WhisperStreamingPolicy.confidenceAwareRetries
        XCTAssertEqual(policy.decodeOptions().temperatureFallbackCount, 5)
        XCTAssertEqual(policy.decodeOptions(confidentPreviousWindows: true).temperatureFallbackCount, 2)
        XCTAssertEqual(policy.decodeOptions(reachedSilenceEndpoint: true, confidentPreviousWindows: true).temperatureFallbackCount, 5)
    }

    private func segment(_ words: [String]) -> TranscriptionSegment {
        .init(start: 0, end: Float(words.count), text: words.joined(),
              words: words.enumerated().map { index, word in
                  .init(word: word, tokens: [], start: Float(index), end: Float(index + 1), probability: 0.9)
              })
    }
}
