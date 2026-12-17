import CoreGraphics
import SwiftUI
import XCTest
@testable import RealitySubtitles

final class CaptionPresentationTests: XCTestCase {
    func testNaturalFlowUsesPunctuationAndDoesNotLoseLongTurkishText() {
        let words = "İstanbul’da bugün hava güzel, çok çok güzel. Öğrenciler algoritmaları öğrenirken Türkçe karakterler korunur."
        let chunks = CaptionPresentation.phrases(words)
        XCTAssertEqual(chunks.joined(separator: " "), words)
        XCTAssertEqual(chunks.first, "İstanbul’da bugün hava güzel,")
        XCTAssertTrue(chunks.dropLast().allSatisfy { $0.count <= 49 })
    }

    func testNaturalFlowHoldsPhraseAndQueuesAllFinalizedPhrasesInOrder() {
        var view = presentation()
        view.receive(event(1, "Bugün hava güzel."), now: 1)
        view.receive(event(2, "Bugün hava serin."), now: 1.5)
        XCTAssertEqual(view.visible?.text, "Bugün hava güzel.")
        view.receive(event(3, "", finalized: [segment(0, "Bugün hava serin."), segment(1, "Çok çok serin.")]), now: 2)
        XCTAssertEqual(view.visible?.text, "Bugün hava güzel.")
        view.advance(now: 2.4)
        XCTAssertEqual(view.visible?.segmentID, 0)
        view.advance(now: 4)
        XCTAssertEqual(view.visible?.segmentID, 1)
        XCTAssertEqual(view.visible?.text, "Çok çok serin.")
        XCTAssertEqual(view.skippedPhrases, 0)
        view.advance(now: 6)
        XCTAssertNil(view.visible)
    }

    func testNaturalFlowExtendsAndCorrectsTheVisibleDraft() {
        var view = presentation()
        view.receive(event(1, "İstanbul"), now: 1)
        view.receive(event(2, "İstanbul vapurda"), now: 1.2)
        XCTAssertEqual(view.visible?.text, "İstanbul vapurda")
        view.receive(event(3, "İstanbul vapuru", stable: "İstanbul vapuru"), now: 1.4)
        XCTAssertEqual(view.visible?.text, "İstanbul vapuru")
    }

    func testRollingUsesRealBatchesAndHandlesStableRevision() {
        var view = presentation(mode: .rollingText)
        view.receive(event(1, "Bugün"), now: 1)
        XCTAssertEqual(view.visible?.text, "Bugün")
        view.receive(event(2, "Bugün çok çok güzel", stable: "Bugün çok çok güzel"), now: 2)
        XCTAssertEqual(view.visible?.text, "Bugün çok çok güzel")
        view.receive(event(3, "Bugün oldukça güzel", stable: "Bugün oldukça"), now: 2.1)
        XCTAssertEqual(view.visible?.text, "Bugün oldukça")
        view.receive(event(4, "Bugün oldukça güzel. Yarın ders var."), now: 2.2)
        XCTAssertEqual(view.visible?.text, "Yarın ders var.")
        view.receive(event(5, "Bugün oldukça güzel."), now: 2.3)
        XCTAssertEqual(view.visible?.text, "Yarın ders var.")
    }

    func testFinalizedIsImmutableAndSwitchingModeKeepsSessionAndQueue() {
        var view = presentation()
        view.receive(event(1, "", finalized: [segment(0, "Bir."), segment(1, "İki.")]), now: 1)
        view.setMode(.rollingText, now: 1.2)
        view.receive(event(2, "", finalized: [segment(0, "Değiştirildi.")]), now: 1.3)
        XCTAssertEqual(view.visible?.text, "Bir.")
        XCTAssertEqual(view.session, 1)
        view.advance(now: 3)
        XCTAssertEqual(view.visible?.text, "İki.")
    }

    func testSilenceExpiresWithoutResurrectingUnchangedDraft() {
        var view = presentation(mode: .rollingText)
        view.receive(event(1, "Merhaba."), now: 1)
        view.advance(now: 2)
        XCTAssertNotNil(view.visible)
        view.advance(now: 3)
        XCTAssertNil(view.visible)
        view.receive(event(2, "Merhaba."), now: 4)
        XCTAssertNil(view.visible)
    }

    func testAdvancingSpeechWindowKeepsDraftUntilEndpoint() {
        var view = presentation()
        var first = event(1, "Merhaba.", end: 16_000)
        first.reachedSilenceEndpoint = false
        view.receive(first, now: 1)
        var next = event(2, "Merhaba.", end: 32_000)
        next.reachedSilenceEndpoint = false
        view.receive(next, now: 2)
        view.advance(now: 2.5)
        XCTAssertEqual(view.visible?.text, "Merhaba.")
        var endpoint = event(3, "Merhaba.", end: 48_000)
        endpoint.reachedSilenceEndpoint = true
        view.receive(endpoint, now: 3)
        view.advance(now: 3.9)
        XCTAssertNil(view.visible)
    }

    func testLateAdvancingSpeechCanResumeDraftButEndpointCannot() {
        var view = presentation(mode: .rollingText)
        view.receive(event(1, "Merhaba.", end: 16_000), now: 1)
        view.advance(now: 3)
        var late = event(2, "Merhaba.", end: 32_000)
        late.reachedSilenceEndpoint = false
        view.receive(late, now: 4)
        XCTAssertEqual(view.visible?.text, "Merhaba.")
        view.advance(now: 6)
        var endpoint = event(3, "Merhaba.", end: 48_000)
        endpoint.reachedSilenceEndpoint = true
        view.receive(endpoint, now: 7)
        XCTAssertNil(view.visible)
    }

    func testGrowingAppleDraftAdvancesBeforeFinalAndDoesNotReplay() {
        var view = presentation()
        for i in 1...4 {
            var update = event(i, "İlk bölüm. İkinci bölüm. Son \(i)", end: i * 100)
            update.replacesDraft = true
            update.reachedSilenceEndpoint = false
            view.receive(update, now: Double(i) * 0.5)
        }
        XCTAssertEqual(view.visible?.text, "İkinci bölüm.")
        view.advance(now: 3.4)
        XCTAssertEqual(view.visible?.text, "Son 4")
        view.receive(event(5, "", finalized: [segment(0, "İlk bölüm. İkinci bölüm. Son 4")], end: 500), now: 3.5)
        XCTAssertEqual(view.visible?.segmentID, 0)
        XCTAssertEqual(view.peakQueueSize, 0)
    }

    func testContinuationAfterExpiredDraftStartsAtUnreadPhrase() {
        var view = presentation()
        view.receive(event(1, "Bir."), now: 1)
        view.advance(now: 3)
        XCTAssertNil(view.visible)
        view.receive(event(2, "Bir. İki."), now: 4)
        XCTAssertEqual(view.visible?.text, "İki.")
    }

    func testLiveBurstPreservesEveryPhraseInOrder() {
        for mode in [CaptionPresentation.Mode.naturalFlow, .rollingText] {
            var view = presentation(mode: mode)
            let batch = (0..<25).map { segment($0, "Parça \($0).") }
            view.receive(event(1, "", finalized: batch, end: 250), now: 1)
            for id in 0..<25 {
                XCTAssertEqual(view.visible?.segmentID, id)
                view.advance(now: view.deadline ?? 0)
            }
            XCTAssertNil(view.visible)
            XCTAssertEqual(view.skippedPhrases, 0)
        }
    }

    func testRepeatedDraftPhrasesAndPartialFinal() {
        var view = presentation()
        view.receive(event(1, "Evet. Evet. Tamam."), now: 1)
        view.advance(now: 2.4)
        XCTAssertEqual(view.visible?.text, "Evet.")
        view.receive(event(2, "Evet. Tamam.", finalized: [segment(0, "Evet.")]), now: 2.5)
        view.advance(now: 3.8)
        XCTAssertEqual(view.visible?.text, "Tamam.")
        XCTAssertEqual(view.peakQueueSize, 0)
    }

    func testFinalCorrectionKeepsChangedPhraseAndUnseenTail() {
        var view = presentation()
        view.receive(event(1, "Saat üç. Kapılar açık. Bekleyin."), now: 1)
        view.advance(now: 2.4)
        view.advance(now: 3.8)
        view.receive(event(2, "", finalized: [segment(0, "Saat dört. Kapılar açık. Hemen gelin.")]), now: 4)
        view.advance(now: 5.2)
        XCTAssertEqual(view.visible?.text, "Saat dört.")
        view.advance(now: 6.6)
        XCTAssertEqual(view.visible?.text, "Hemen gelin.")
    }

    func testLegacyBaselineReportsSkippedPhrases() {
        var view = CaptionPresentation(queuePolicy: .baseline)
        view.receive(.init(session: 1, sequence: 0, payload: .started), now: 0)
        view.receive(event(1, "", finalized: (0..<8).map { segment($0, "Parça \($0).") }), now: 1)
        XCTAssertEqual(view.visible?.segmentID, 0)
        XCTAssertEqual(view.peakQueueSize, 3)
        XCTAssertEqual(view.skippedPhrases, 4)
        view.advance(now: 3)
        XCTAssertEqual(view.visible?.segmentID, 5)
    }

    func testBoundedCatchUpPreservesBurstOrderAndReadingMinimum() {
        for mode in [CaptionPresentation.Mode.naturalFlow, .rollingText] {
            var view = CaptionPresentation(mode: mode, queuePolicy: .boundedCatchUp)
            view.receive(.init(session: 1, sequence: 0, payload: .started), now: 0)
            view.receive(event(1, "", finalized: (0..<8).map { segment($0, "Parça \($0).") }), now: 1)
            var ids: [Int] = []
            var now = 1.0
            while let visible = view.visible, let deadline = view.deadline {
                if let id = visible.segmentID { ids.append(id) }
                XCTAssertGreaterThanOrEqual(deadline - now, 1.3 - 1e-9)
                now = deadline
                view.advance(now: now)
            }
            XCTAssertEqual(ids, Array(0..<8))
            XCTAssertEqual(view.skippedPhrases, 0)
        }
    }

    func testBoundedCatchUpReportsOverflowAndResetsOnNewSession() {
        var view = CaptionPresentation(queuePolicy: .boundedCatchUp)
        view.receive(.init(session: 1, sequence: 0, payload: .started), now: 0)
        view.receive(event(1, "", finalized: (0..<20).map { segment($0, "Parça \($0).") }, end: 200), now: 1)
        XCTAssertEqual(view.peakQueueSize, 12)
        XCTAssertEqual(view.skippedPhrases, 7)
        view.receive(.init(session: 2, sequence: 0, payload: .started), now: 2)
        XCTAssertEqual(view.skippedPhrases, 0)
        XCTAssertNil(view.visible)
    }

    func testStopRetainsUnresolvedAndRejectsStaleEvents() {
        var view = presentation()
        view.receive(event(2, "Yeni"), now: 1)
        view.receive(event(1, "Eski"), now: 1.1)
        XCTAssertEqual(view.visible?.text, "Yeni")
        view.receive(.init(session: 1, sequence: 3, payload: .ended(unfinalized: "Yeni")), now: 2)
        XCTAssertEqual(view.endedUnfinalized, "Yeni")
        XCTAssertNil(view.visible)
        view.receive(event(4, "Geç"), now: 3)
        view.receive(.init(session: 2, sequence: 0, payload: .started), now: 4)
        view.receive(event(5, "Önceki oturum"), now: 5)
        XCTAssertNil(view.endedUnfinalized)
        XCTAssertNil(view.visible)
        XCTAssertEqual(view.session, 2)
    }

    func testLowerAudioBoundaryIsRejectedAndDiscardDoesNotBecomeText() {
        var view = presentation(mode: .rollingText)
        view.receive(event(1, "İleri", end: 20), now: 1)
        view.receive(event(2, "Geri", end: 10), now: 1.1)
        view.receive(.init(session: 1, sequence: 3, payload: .audioDiscarded(samples: 16, reason: .overflow)), now: 1.2)
        XCTAssertEqual(view.visible?.text, "İleri")
        XCTAssertEqual(view.discardedAudioSamples, 16)
    }

    private func liveFlow() -> LiveCaptionFlow {
        var flow = LiveCaptionFlow()
        flow.receive(.init(session: 1, sequence: 0, payload: .started), now: 0)
        return flow
    }

    func testLiveAppleHoldsIncompleteWordsAndReleasesLastWordOnPause() {
        var flow = liveFlow()
        var apple = AppleCaptionUpdates()
        for (i, text) in ["Bugün sos", "Bugün sosyal", "Bugün sosyal med", "Bugün sosyal medya"].enumerated() {
            let update = apple.receive(text, range: 0..<(i + 1), final: false)!
            flow.receive(.init(session: 1, sequence: i + 1, payload: .recognition(update, audioEnd: i + 1),
                               replacesDraft: true), now: Double(i) * 0.1)
            XCTAssertEqual(flow.text, i < 2 ? "Bugün" : "Bugün sosyal")
            if i == 3 { XCTAssertEqual(update.stable, "Bugün sosyal") }
        }
        flow.advance(now: 0.9)
        XCTAssertEqual(flow.text, "Bugün sosyal medya")
        flow.advance(now: 4)
        XCTAssertEqual(flow.text, "")
    }

    func testLiveBurstImmediatelyShowsTwoNewestLinesAndKeepsHistory() {
        var flow = liveFlow()
        flow.configure { $0.count <= 4 }
        let finals = ["Bir", "İki", "Üç", "Dört"].enumerated().map { segment($0, $1) }
        let burst = event(1, "", finalized: finals)
        flow.receive(burst, now: 1)
        XCTAssertEqual(flow.text, "Üç\nDört")
        var history = ConversationHistory()
        history.receive(.init(session: 1, sequence: 0, payload: .started))
        history.receive(burst)
        XCTAssertEqual(history.entries.map(\.text), finals.map(\.text))
        flow.advance(now: 4)
        XCTAssertEqual(flow.text, "")
    }

    func testLiveCorrectionOfScrolledTextDoesNotReplayOrRewrapTail() {
        var flow = liveFlow()
        flow.configure { $0.count <= 7 }
        flow.receive(event(1, "önceki bugün hava güzel", end: 10), now: 1)
        XCTAssertEqual(flow.text, "hava\ngüzel")
        flow.receive(event(2, "", finalized: [segment(0, "yeni uzun bugün hava güzel")], end: 10), now: 1.1)
        XCTAssertEqual(flow.text, "hava\ngüzel")
        flow.advance(now: 4)
        XCTAssertEqual(flow.text, "")
    }

    func testLiveRangesPreventRepeatButAllowNewIdenticalSpeech() {
        var flow = liveFlow()
        flow.receive(event(1, "", finalized: [segment(0, "Evet")], end: 10), now: 1)
        let overlap = CaptionStabilizer.Finalized(id: 1, text: "Yanlış", samples: 5..<15)
        flow.receive(event(2, "", finalized: [overlap], end: 15), now: 1.1)
        XCTAssertEqual(flow.text, "Evet")
        flow.receive(event(3, "", finalized: [segment(2, "Evet")], end: 30), now: 1.2)
        XCTAssertEqual(flow.text, "Evet Evet")
    }

    func testLiveExpiredDraftLateFinalAndNewSession() {
        var flow = liveFlow()
        flow.receive(event(1, "Bugün hava", end: 10), now: 1)
        flow.advance(now: 4)
        flow.receive(event(2, "", finalized: [segment(0, "Bugün hava")], end: 10), now: 5)
        XCTAssertEqual(flow.text, "")
        flow.receive(event(3, "güzel", end: 20), now: 6)
        XCTAssertEqual(flow.text, "güzel")
        flow.receive(.init(session: 2, sequence: 0, payload: .started), now: 7)
        flow.receive(event(4, "eski"), now: 8)
        XCTAssertEqual(flow.text, "")
        XCTAssertNil(flow.deadline)
    }

    func testLiveShortenedLateFinalDoesNotConsumeNextUtterance() {
        var flow = liveFlow()
        var apple = AppleCaptionUpdates()
        let events = [("Yarın sabah erken", 0..<10, false, 0.0),
                      ("Yarın", 0..<10, true, 4.0),
                      ("Yeni konuşma", 12..<20, false, 4.1)]
        for (index, item) in events.enumerated() {
            if index == 1 { flow.advance(now: 0.6) }
            let update = apple.receive(item.0, range: item.1, final: item.2)!
            flow.receive(.init(session: 1, sequence: index + 1, payload: .recognition(update, audioEnd: apple.audioEnd),
                               replacesDraft: true), now: item.3)
        }
        XCTAssertEqual(flow.text, "Yeni")
        flow.advance(now: 4.7)
        XCTAssertEqual(flow.text, "Yeni konuşma")
    }

    func testAppleFirstWordAppearsImmediatelyInBothModes() {
        for mode in [CaptionPresentation.Mode.naturalFlow, .rollingText] {
            var flow = liveFlow()
            flow.setMode(mode, now: 0)
            var first = event(1, "Merhaba")
            first.replacesDraft = true
            flow.receive(first, now: 0)
            XCTAssertEqual(flow.text, "Merhaba")
        }
    }

    func testNewWordAfterFinalDoesNotWaitForPreviousLineToExpire() {
        var flow = liveFlow()
        flow.receive(event(1, "", finalized: [segment(0, "Merhaba")], end: 10), now: 0)
        var draft = event(2, "Bugün", end: 20)
        draft.replacesDraft = true
        flow.receive(draft, now: 0.2)
        XCTAssertEqual(flow.text, "Merhaba Bugün")
    }

    func testCorrectionsCannotPostponePendingWord() {
        for mode in [CaptionPresentation.Mode.naturalFlow, .rollingText] {
            var flow = liveFlow()
            flow.setMode(mode, now: 0)
            for (i, text) in ["Bugün gü", "Bugün güz", "Bugün güzel"].enumerated() {
                var draft = event(i + 1, text)
                draft.replacesDraft = true
                flow.receive(draft, now: Double(i) * 0.03)
                XCTAssertEqual(flow.text, "Bugün")
            }
            flow.advance(now: mode == .naturalFlow ? 0.34 : 0.07)
            XCTAssertEqual(flow.text, "Bugün güzel")
        }
    }

    func testNaturalFlowSkipsShortLivedTurkishFragments() {
        var flow = liveFlow()
        for (i, words) in ["Toplu taş", "Toplu taşıma", "Toplu taşıma kullan"].enumerated() {
            var draft = event(i + 1, words)
            draft.replacesDraft = true
            flow.receive(draft, now: Double(i) * 0.14)
            XCTAssertEqual(flow.text, i < 2 ? "Toplu" : "Toplu taşıma")
        }
    }

    func testLateCorrectionAndUnchangedFinal() {
        for final in ["Saat dört", "Saat üç"] {
            var flow = liveFlow()
            var apple = AppleCaptionUpdates()
            let draft = apple.receive("Saat üç", range: 0..<100, final: false)!
            flow.receive(.init(session: 1, sequence: 1, payload: .recognition(draft, audioEnd: 100),
                               replacesDraft: true), now: 0)
            flow.advance(now: 0.4)
            XCTAssertEqual(flow.text, "Saat üç")
            flow.advance(now: 3.1)
            XCTAssertEqual(flow.text, "")
            let update = apple.receive(final, range: 0..<100, final: true)!
            flow.receive(.init(session: 1, sequence: 2, payload: .recognition(update, audioEnd: 100),
                               replacesDraft: true), now: 3.2)
            XCTAssertEqual(flow.text, final == "Saat üç" ? "" : final)
        }
    }

    func testLayoutReusesPrefixAndInvalidatesOnResize() {
        var flow = liveFlow()
        var measurements = 0
        flow.configure { measurements += 1; return $0.count <= 8 }
        flow.receive(event(1, "Bir iki üç dört"), now: 0)
        let before = measurements
        flow.receive(event(2, "Bir iki üç dört beş"), now: 0.1)
        XCTAssertEqual(measurements - before, 1)
        XCTAssertEqual(flow.text, "üç dört\nbeş")
        flow.configure { $0.count <= 30 }
        XCTAssertEqual(flow.text, "Bir iki üç dört beş")
    }

    func testLiveRollingReleasesEarlierAndStopCancelsDraft() {
        var flow = liveFlow()
        var draft = event(1, "Merhaba")
        draft.replacesDraft = true
        flow.receive(draft, now: 1)
        flow.setMode(.rollingText, now: 1.01)
        flow.advance(now: 1.2)
        XCTAssertEqual(flow.text, "Merhaba")
        flow.receive(.init(session: 1, sequence: 2, payload: .ended(unfinalized: "")), now: 1.3)
        flow.advance(now: 3)
        XCTAssertEqual(flow.text, "")
        XCTAssertNil(flow.deadline)
    }

    private func presentation(mode: CaptionPresentation.Mode = .naturalFlow) -> CaptionPresentation {
        var presentation = CaptionPresentation(mode: mode)
        presentation.receive(.init(session: 1, sequence: 0, payload: .started), now: 0)
        return presentation
    }

    private func segment(_ id: Int, _ text: String) -> CaptionStabilizer.Finalized {
        .init(id: id, text: text, samples: (id * 10)..<((id + 1) * 10))
    }

    private func event(_ index: Int, _ provisional: String, stable: String = "",
                       finalized: [CaptionStabilizer.Finalized] = [], end: Int = 100) -> CaptionEvent {
        .init(session: 1, sequence: index, payload: .recognition(
            .init(finalized: finalized, stable: stable, provisional: provisional,
                  resolvedSamples: 0, unrecognizedSamples: 0), audioEnd: end))
    }
}
