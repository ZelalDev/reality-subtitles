import XCTest
@testable import RealitySubtitles

final class CaptionStabilizerTests: XCTestCase {
    private let rate = 16_000

    func testEndOfInputCommitsShortFinalWordWithoutInventingSilence() {
        var engine = CaptionStabilizer()
        let input = [segment("buluşalım.", 0, 0.5)]
        let draft = engine.apply(input, offset: rate, count: rate / 2, trailingSilence: 0, rate: rate)
        XCTAssertTrue(draft.finalized.isEmpty)
        let final = engine.apply(input, offset: rate, count: rate / 2, trailingSilence: 0,
                                 rate: rate, endOfInput: true)
        XCTAssertEqual(final.finalized.map(\.text), ["buluşalım."])
        XCTAssertEqual(final.finalized.first?.samples, rate..<(rate + rate / 2))
        XCTAssertEqual(final.resolvedSamples, rate / 2)
        XCTAssertTrue(final.provisional.isEmpty)
    }

    func testEmptyFinalPassKeepsLastDraftUnconfirmed() {
        var engine = CaptionStabilizer()
        _ = engine.apply([segment("son söz", 0, 1)], offset: 0, count: rate, trailingSilence: 0, rate: rate)
        _ = engine.apply([], offset: 0, count: 2 * rate, trailingSilence: rate, rate: rate)
        let final = engine.apply([], offset: 0, count: 2 * rate, trailingSilence: rate,
                                 rate: rate, endOfInput: true)
        XCTAssertEqual(final.provisional, "son söz")
        XCTAssertTrue(final.finalized.isEmpty)
    }

    func testRequiresAgreementForMultipleSegmentsBeforeSilence() {
        var engine = CaptionStabilizer()
        let segments = [segment("İstanbul", 0, 1), segment("vapuru", 1, 2)]
        let first = engine.apply(segments, offset: 0, count: 2 * rate, trailingSilence: 0, rate: rate)
        XCTAssertEqual(first.provisional, "İstanbul vapuru")
        XCTAssertTrue(first.finalized.isEmpty)
        let next = engine.apply(segments, offset: 0, count: 3 * rate, trailingSilence: 0, rate: rate)
        XCTAssertEqual(next.finalized.map(\.text), ["İstanbul", "vapuru"])
        XCTAssertEqual(next.finalized.map(\.id), [0, 1])
        XCTAssertEqual(next.finalized.map(\.samples), [0..<rate, rate..<(2 * rate)])
    }

    func testTurkishCasePunctuationAndDecompositionPreserveOutputAndRepetitions() {
        var engine = CaptionStabilizer()
        let first = segment("İSTANBUL,  çok çok!", 0, 1)
        let second = segment("I\u{307}stanbul çok çok.", 0, 1)
        _ = engine.apply([first], offset: 0, count: rate, trailingSilence: 0, rate: rate)
        let repeated = engine.apply([second], offset: 0, count: 2 * rate, trailingSilence: 0, rate: rate)
        XCTAssertEqual(repeated.finalized.map(\.text), [second.text])
        let distinctAudio = engine.apply([second], offset: rate, count: 2 * rate, trailingSilence: rate, rate: rate)
        XCTAssertEqual(distinctAudio.finalized.map(\.id), [1])
        XCTAssertEqual(distinctAudio.finalized.first?.samples, rate..<(2 * rate))
    }

    func testPartialWordsAndInflectionNeedAgreementAndEmptyDecodeBreaksConsensus() {
        var engine = CaptionStabilizer()
        func apply(_ text: String) -> CaptionStabilizer.Update {
            engine.apply(text.isEmpty ? [] : [segment(text, 0, 1)], offset: 0,
                         count: 2 * rate, trailingSilence: 0, rate: rate)
        }
        _ = apply("Vapur")
        XCTAssertTrue(apply("Vapuru").finalized.isEmpty)
        XCTAssertEqual(apply("").provisional, "Vapur")
        XCTAssertTrue(apply("Vapuru").finalized.isEmpty)
        XCTAssertEqual(apply("Vapuru").finalized.map(\.text), ["Vapuru"])
    }

    func testStablePrefixDoesNotInventWordTiming() {
        var engine = CaptionStabilizer()
        _ = engine.apply([segment("IŞIK bugün", 0, 1)], offset: 0, count: rate, trailingSilence: 0, rate: rate)
        let update = engine.apply([segment("ışık yarın", 0, 2)], offset: 0, count: 2 * rate, trailingSilence: 0, rate: rate)
        XCTAssertEqual(update.stable, "ışık")
        XCTAssertEqual(update.provisional, "IŞIK bugün")
        XCTAssertTrue(update.finalized.isEmpty)
    }

    func testLongMissingBoundaryKeepsAudioEvenAtSilence() {
        var engine = CaptionStabilizer()
        for length in [1, 3, 15, 29] {
            let update = engine.apply([segment("Merhaba", 0, .nan)], offset: 0, count: length * rate,
                                      trailingSilence: length > 15 ? rate : 0, rate: rate)
            XCTAssertEqual(update.resolvedSamples, 0)
            XCTAssertTrue(update.finalized.isEmpty)
        }
        let empty = engine.apply([], offset: 0, count: 30 * rate, trailingSilence: rate, rate: rate)
        XCTAssertEqual(empty.provisional, "Merhaba")
        XCTAssertEqual(empty.resolvedSamples, 0)
    }

    func testMusicAnnotationAtSilenceIsNotSpokenText() {
        var engine = CaptionStabilizer()
        let marker = engine.apply([segment(" (Müzik)", 0, 1)], offset: 0, count: 2 * rate,
                                  trailingSilence: rate, rate: rate)
        XCTAssertTrue(marker.finalized.isEmpty)
        XCTAssertTrue(marker.provisional.isEmpty)
        let spoken = engine.apply([segment("Müzik", 0, 1)], offset: 2 * rate, count: 2 * rate,
                                  trailingSilence: rate, rate: rate)
        XCTAssertEqual(spoken.finalized.map(\.text), ["Müzik"])
    }

    func testWithdrawnDraftCannotBlockCaptureThroughoutSilence() {
        var engine = CaptionStabilizer()
        _ = engine.apply([segment("Bir", 0, 1)], offset: 0, count: rate, trailingSilence: 0, rate: rate)
        let first = engine.apply([], offset: 0, count: 2 * rate, trailingSilence: rate, rate: rate)
        XCTAssertEqual(first.provisional, "Bir")
        let withdrawn = engine.apply([], offset: 0, count: 3 * rate, trailingSilence: 2 * rate, rate: rate)
        XCTAssertTrue(withdrawn.provisional.isEmpty)
        XCTAssertTrue(withdrawn.finalized.isEmpty)
        XCTAssertEqual(withdrawn.unrecognizedSamples, 3 * rate)
        let next = engine.apply([segment("İki", 0, 1)], offset: 3 * rate, count: rate,
                                trailingSilence: 0, rate: rate)
        XCTAssertEqual(next.provisional, "İki")
    }

    func testShortSilenceDoesNotFinalizeAndLongSilenceReportsUnrecognizedAudio() {
        var engine = CaptionStabilizer()
        let short = engine.apply([segment("Merhaba", 0, 1)], offset: 0, count: rate + rate / 2,
                                 trailingSilence: rate / 2, rate: rate)
        XCTAssertTrue(short.finalized.isEmpty)
        let long = engine.apply([segment("Merhaba", 0, 1)], offset: 0, count: 2 * rate, trailingSilence: rate, rate: rate)
        XCTAssertEqual(long.finalized.map(\.text), ["Merhaba"])
        XCTAssertEqual(long.resolvedSamples, 2 * rate)
        let noise = engine.apply([], offset: 2 * rate, count: 2 * rate, trailingSilence: rate, rate: rate)
        XCTAssertEqual(noise.unrecognizedSamples, 2 * rate)
    }

    func testEndpointDoesNotRetireUnrepresentedVoicedSuffix() {
        var engine = CaptionStabilizer()
        let result = engine.apply([segment("Bir", 0, 1)], offset: 0, count: 4 * rate,
                                  trailingSilence: rate, rate: rate)
        XCTAssertEqual(result.finalized.map(\.text), ["Bir"])
        XCTAssertEqual(result.resolvedSamples, rate)
    }

    func testContinuousSpeechCanAdvanceAcrossManyWindows() {
        var engine = CaptionStabilizer()
        var offset = 0
        for index in 0..<60 {
            let current = segment("Parça \(index)", 0, 1)
            let first = engine.apply([current], offset: offset, count: rate, trailingSilence: 0, rate: rate)
            XCTAssertTrue(first.finalized.isEmpty)
            let next = engine.apply([current], offset: offset, count: 2 * rate, trailingSilence: 0, rate: rate)
            XCTAssertEqual(next.resolvedSamples, rate)
            XCTAssertEqual(next.finalized.first?.id, index)
            XCTAssertEqual(next.finalized.first?.samples, offset..<(offset + rate))
            offset += next.resolvedSamples
        }
    }

    private func segment(_ text: String, _ start: Float, _ end: Float) -> CaptionStabilizer.Hypothesis {
        .init(start: start, end: end, text: text)
    }
}
