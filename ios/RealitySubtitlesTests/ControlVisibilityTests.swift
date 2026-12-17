import XCTest
@testable import RealitySubtitles

final class ControlVisibilityTests: XCTestCase {
    func testReadyNeverSchedulesHideThenLiveExpiresAtThreeSeconds() throws {
        var controls = ControlVisibility()
        controls.tapScene(now: 20)
        XCTAssertTrue(controls.isVisible)
        XCTAssertNil(controls.timer)
        controls.setLive(true, now: 20)
        let timer = try XCTUnwrap(controls.timer)
        XCTAssertTrue(controls.isVisible)
        XCTAssertEqual(timer.deadline, 23)
        controls.expire(timer, now: 22.999)
        XCTAssertTrue(controls.isVisible)
        controls.expire(timer, now: 23)
        XCTAssertFalse(controls.isVisible)
        XCTAssertNil(controls.timer)
    }

    func testTapsAndInteractionRenewWithoutOldCallbacks() throws {
        var controls = ControlVisibility()
        controls.setLive(true, now: 0)
        let initial = try XCTUnwrap(controls.timer)
        controls.interact(now: 1)
        let renewed = try XCTUnwrap(controls.timer)
        XCTAssertEqual(renewed.deadline, 4)
        controls.expire(initial, now: 3)
        XCTAssertTrue(controls.isVisible)
        controls.tapScene(now: 3.1)
        XCTAssertFalse(controls.isVisible)
        controls.interact(now: 3.2)
        XCTAssertNil(controls.timer)
        controls.tapScene(now: 3.3)
        controls.expire(renewed, now: 4)
        XCTAssertTrue(controls.isVisible)
        for _ in 0..<20 { controls.tapScene(now: 4.1) }
        XCTAssertTrue(controls.isVisible)
        XCTAssertNotNil(controls.timer)
    }

    func testStopAndBackgroundInvalidateEarlierTimer() throws {
        var controls = ControlVisibility()
        controls.setLive(true, now: 0)
        let old = try XCTUnwrap(controls.timer)
        controls.setLive(false, now: 1)
        XCTAssertNil(controls.timer)
        XCTAssertTrue(controls.isVisible)
        controls.expire(old, now: 4)
        controls.setLive(true, now: 5)
        controls.expire(old, now: 6)
        XCTAssertTrue(controls.isVisible)
        XCTAssertEqual(controls.timer?.deadline, 8)
    }

    func testVoiceOverFocusModalOrPreferencePinUntilReleased() throws {
        var controls = ControlVisibility()
        controls.setLive(true, now: 0)
        let old = try XCTUnwrap(controls.timer)
        controls.tapScene(now: 1)
        controls.setPinned(true, now: 2)
        XCTAssertTrue(controls.isVisible)
        XCTAssertNil(controls.timer)
        controls.tapScene(now: 2)
        controls.expire(old, now: 3)
        XCTAssertTrue(controls.isVisible)
        controls.setPinned(false, now: 9)
        XCTAssertEqual(controls.timer?.deadline, 12)
    }
}
