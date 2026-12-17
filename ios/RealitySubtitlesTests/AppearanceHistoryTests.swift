import Foundation
import XCTest
@testable import RealitySubtitles

final class AppearanceHistoryTests: XCTestCase {
    @MainActor
    func testStorageDefaultsPersistenceValidationAndReset() throws {
        let suite = "appearance-tests-\(UUID())"
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        let storage = CaptionAppearanceStorage(store: store)
        XCTAssertEqual(storage.value, CaptionAppearance())
        XCTAssertEqual(storage.value.size, 23)
        XCTAssertEqual(storage.value.opacity, 0.75)
        XCTAssertEqual(storage.value.mode, .naturalFlow)

        let custom = CaptionAppearance(mode: .rollingText, size: 32, opacity: 0.34, keepsControlsVisible: true)
        storage.value.mode = custom.mode
        storage.value.size = custom.size
        storage.value.opacity = custom.opacity
        storage.value.keepsControlsVisible = custom.keepsControlsVisible
        let reloaded = CaptionAppearanceStorage(store: store)
        XCTAssertEqual(reloaded.value, custom)
        reloaded.value.resetCaptions()
        XCTAssertEqual(reloaded.value, CaptionAppearance(keepsControlsVisible: true))

        store.set("unknown", forKey: "realitySubtitles.captionMode")
        store.set(99, forKey: "realitySubtitles.captionSize")
        store.set(-1, forKey: "realitySubtitles.captionOpacity")
        let invalid = CaptionAppearanceStorage(store: store)
        XCTAssertEqual(invalid.value, CaptionAppearance(size: 32, opacity: 0, keepsControlsVisible: true))
        XCTAssertEqual(CaptionAppearance(size: .nan, opacity: .infinity), CaptionAppearance())
    }

    func testFinalizedHistoryKeepsOriginalWordingAndIsolatesSessions() {
        var history = ConversationHistory()
        history.receive(event(2, 0, .started))
        history.receive(recognition(2, 1, [segment(2, "Çok çok güzel."), segment(1, "İstanbul!")]))
        history.receive(recognition(2, 2, [segment(1, "Değiştirilmiş"), segment(3, "Ankara.")]))
        history.receive(recognition(1, 99, [segment(4, "Eski oturum.")]))
        XCTAssertEqual(history.entries.map(\.text), ["İstanbul!", "Çok çok güzel.", "Ankara."])
        XCTAssertEqual(history.entries.map(\.id.session), [2, 2, 2])

        history.receive(event(2, 3, .ended(unfinalized: "Son söz")))
        history.receive(recognition(2, 4, [segment(4, "Geç olay.")]))
        XCTAssertEqual(history.entries.count, 3)
        XCTAssertEqual(history.unfinalized, "Son söz")

        history.receive(event(1, 0, .started))
        XCTAssertEqual(history.session, 2)
        history.receive(event(3, 0, .started))
        history.receive(recognition(2, 5, [segment(4, "Eski oturum.")]))
        XCTAssertEqual(history.session, 3)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertNil(history.unfinalized)
    }

    func testPresentationPreservesAllSegmentsWithBoundedHistoryAcrossModeSwitch() {
        var history = ConversationHistory()
        var presentation = CaptionPresentation()
        let start = event(1, 0, .started)
        history.receive(start)
        presentation.receive(start, now: 0)
        let final = recognition(1, 1, (1...305).map { segment($0, "Bölüm \($0).") })
        history.receive(final)
        presentation.receive(final, now: 1)
        presentation.setMode(.rollingText, now: 1.1)
        XCTAssertEqual(presentation.session, history.session)
        XCTAssertEqual(presentation.skippedPhrases, 0)
        XCTAssertEqual(presentation.peakQueueSize, 304)
        XCTAssertEqual(history.entries.count, ConversationHistory.limit)
        XCTAssertEqual(history.omittedCount, 5)
        XCTAssertEqual(history.entries.first?.text, "Bölüm 6.")
        XCTAssertEqual(history.entries.last?.text, "Bölüm 305.")

        history.receive(recognition(1, 2, [segment(1, "Yinelenen.")]))
        XCTAssertEqual(history.omittedCount, 5)
        history.receive(event(2, 0, .started))
        XCTAssertEqual(history.omittedCount, 0)
    }

    private func segment(_ id: Int, _ wording: String) -> CaptionStabilizer.Finalized {
        .init(id: id, text: wording, samples: ((id - 1) * 100)..<(id * 100))
    }

    private func event(_ session: Int, _ sequence: Int, _ payload: CaptionEvent.Payload) -> CaptionEvent {
        .init(session: session, sequence: sequence, payload: payload)
    }

    private func recognition(_ session: Int, _ sequence: Int, _ segments: [CaptionStabilizer.Finalized]) -> CaptionEvent {
        event(session, sequence, .recognition(
            .init(finalized: segments, stable: "", provisional: "Geçici", resolvedSamples: 0, unrecognizedSamples: 0),
            audioEnd: (segments.last?.samples.upperBound ?? 0) + 100
        ))
    }
}
