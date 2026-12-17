import XCTest
@testable import RealitySubtitles

final class AdaptiveFeedbackTests: XCTestCase {
    func testMissingAudioAndDelayedAppleResultAreDistinctAndRecover() {
        var feedback = AdaptiveFeedback()
        func status() -> AdaptiveFeedback.Status? {
            feedback.status(active: true, recording: true, message: "", microphoneDenied: false, camera: .running)
        }
        feedback.update(nil, now: 0)
        XCTAssertNil(status())
        feedback.update(nil, now: 3)
        XCTAssertEqual(status(), .missingInput)
        feedback.update(.init(observedAt: 4, quietDuration: 1, pendingVoice: 0), now: 4)
        XCTAssertNil(status())
        for time in [8.0, 10.0] {
            feedback.update(.init(observedAt: time, quietDuration: 0, pendingVoice: time - 4), now: time)
        }
        XCTAssertEqual(status(), .delay)
        for quiet in [1.1, 0.0, 1.3, 0.2] {
            feedback.update(.init(observedAt: 10.5, quietDuration: quiet, pendingVoice: 6), now: 10.5)
            XCTAssertEqual(status(), .delay)
        }
        feedback.update(.init(observedAt: 11, quietDuration: 0, pendingVoice: 0), now: 11)
        XCTAssertEqual(status(), .delay)
        feedback.update(.init(observedAt: 13, quietDuration: 0, pendingVoice: 0), now: 13)
        XCTAssertNil(status())
    }

    func testSilenceNeedsFreshQuietCaptureWithoutPendingVoice() {
        var state = AdaptiveFeedback()
        state.update(nil, now: 0)
        XCTAssertFalse(state.showsSilenceWave)
        state.update(.init(observedAt: 1, quietDuration: 0, pendingVoice: 0), now: 1)
        XCTAssertFalse(state.showsSilenceWave)
        state.update(.init(observedAt: 2, quietDuration: 1.2, pendingVoice: 1), now: 2)
        XCTAssertFalse(state.showsSilenceWave)
        state.update(.init(observedAt: 3, quietDuration: 1.2, pendingVoice: 0), now: 3)
        XCTAssertTrue(state.showsSilenceWave)
        state.update(.init(observedAt: 3, quietDuration: 1.2, pendingVoice: 0), now: 4)
        XCTAssertFalse(state.showsSilenceWave)
    }

    func testBacklogPersistenceRecoveryAndCooldown() {
        var state = AdaptiveFeedback()
        func feed(_ time: Double, _ pending: Double) {
            state.update(.init(observedAt: time, quietDuration: 0, pendingVoice: pending), now: time)
        }
        feed(0, 5)
        feed(1, 3)
        XCTAssertFalse(state.isDelayed)
        feed(2, 4)
        feed(3.9, 4)
        XCTAssertFalse(state.isDelayed)
        feed(4, 4)
        XCTAssertTrue(state.isDelayed)
        feed(5, 1)
        feed(6, 3)
        XCTAssertTrue(state.isDelayed)
        feed(7, 2)
        feed(9, 2)
        XCTAssertFalse(state.isDelayed)
        feed(10, 5)
        feed(12, 5)
        XCTAssertFalse(state.isDelayed)
        feed(14, 5)
        XCTAssertTrue(state.isDelayed)
        state.update(nil, now: 15)
        XCTAssertFalse(state.isDelayed)
    }

    func testPriorityAndCameraFreePreference() {
        var state = AdaptiveFeedback()
        for time in [1.0, 3.0] {
            state.update(.init(observedAt: time, quietDuration: 0, pendingVoice: 4), now: time)
        }
        XCTAssertEqual(state.status(active: false, recording: false, message: "Mikrofon izni gerekli.",
                                    microphoneDenied: true, camera: .permissionDenied),
                       .failure("Mikrofon izni gerekli.", microphoneSettings: true))
        XCTAssertEqual(state.status(active: true, recording: false, message: "", microphoneDenied: false, camera: .permissionDenied), .cameraRecovery)
        XCTAssertEqual(state.status(active: true, recording: false, message: "", microphoneDenied: false, camera: .failed),
                       .preparation("Altyazılar hazırlanıyor…"))
        XCTAssertEqual(state.status(active: true, recording: true, message: "", microphoneDenied: false, camera: .interrupted),
                       .camera("Kamera kesintiye uğradı."))
        XCTAssertEqual(state.status(active: true, recording: true, message: "", microphoneDenied: false, camera: .disabledByUser), .delay)
        XCTAssertNil(state.status(active: false, recording: false, message: "", microphoneDenied: false, camera: .disabledByUser))
        XCTAssertEqual(state.status(active: false, recording: false, message: "Altyazılar hazırlanamadı.",
                                    microphoneDenied: false, camera: .running),
                       .failure("Altyazılar hazırlanamadı.", microphoneSettings: false))
    }

    func testRecognizerTextRemainsSeparateFromOperationalFeedback() {
        var stabilizer = CaptionStabilizer()
        var presentation = CaptionPresentation()
        let text = "[MÜZİK ÇALIYOR]"
        let update = stabilizer.apply([.init(start: 0, end: 1, text: text)], offset: 0,
                                      count: 32_000, trailingSilence: 16_000, rate: 16_000)
        presentation.receive(.init(session: 1, sequence: 0, payload: .started), now: 0)
        presentation.receive(.init(session: 1, sequence: 1, payload: .recognition(update, audioEnd: 32_000)), now: 1)
        XCTAssertEqual(presentation.visible?.text, text)
        XCTAssertNil(AdaptiveFeedback().status(active: true, recording: true, message: "",
                                               microphoneDenied: false, camera: .running))
    }

    func testWindowTelemetryTracksVoiceBoundaryAndStopsWithWindow() {
        let window = LiveWindow()
        window.append(Array(repeating: 0.1, count: LiveWindow.rate), voiced: true)
        window.append(Array(repeating: 0, count: LiveWindow.rate), voiced: false)
        XCTAssertEqual(window.feedback(after: 0)?.pendingVoice, 1)
        XCTAssertEqual(window.feedback(after: LiveWindow.rate)?.pendingVoice, 0)
        XCTAssertEqual(window.feedback(after: LiveWindow.rate)?.quietDuration, 1)
        _ = window.finish()
        XCTAssertNil(window.feedback(after: 0))
    }
}
