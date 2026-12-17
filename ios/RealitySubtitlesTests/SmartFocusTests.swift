import XCTest
@testable import RealitySubtitles

final class SmartFocusTests: XCTestCase {
    private func feed(_ focus: inout SpeakerFocus, from: Int, side: SoundSide? = nil,
                      active: Bool = true, both: Bool = false, count: Int = 8) {
        for i in from..<(from + count) {
            let opening = i.isMultiple(of: 2) ? 0.08 : 0.18
            let left = FocusFrame.Detection(box: CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.2), opening: opening)
            let right = FocusFrame.Detection(box: CGRect(x: 0.7, y: 0.2, width: 0.2, height: 0.2), opening: both ? opening : 0.1)
            focus.update(.init(size: CGSize(width: 720, height: 1280), time: Double(i) * 0.15,
                               detections: i.isMultiple(of: 2) ? [left, right] : [right, left]),
                         audio: .init(active: active, side: side))
        }
    }

    func testSilenceAndAmbiguityDoNotSelect() {
        var focus = SpeakerFocus()
        feed(&focus, from: 0, active: false)
        XCTAssertNil(focus.target)
        feed(&focus, from: 8, both: true)
        XCTAssertNil(focus.target)
    }

    func testMonoMotionAndExpiry() {
        var focus = SpeakerFocus()
        feed(&focus, from: 0, count: 4)
        XCTAssertNil(focus.target)
        feed(&focus, from: 4)
        XCTAssertEqual(focus.target, focus.faces.first { $0.box.midX < 0.5 }?.id)
        feed(&focus, from: 12, active: false)
        XCTAssertNil(focus.target)
    }

    func testStereoSwitchAndLock() {
        var focus = SpeakerFocus()
        feed(&focus, from: 0, side: .left, both: true)
        let left = focus.faces.first { $0.box.midX < 0.5 }!.id
        let right = focus.faces.first { $0.box.midX > 0.5 }!.id
        XCTAssertEqual(focus.target, left)
        feed(&focus, from: 8, side: .right, both: true, count: 1)
        XCTAssertEqual(focus.target, left)
        feed(&focus, from: 9, side: .right, both: true)
        XCTAssertEqual(focus.target, right)
        focus.toggle(left)
        feed(&focus, from: 17, side: .right, both: true)
        XCTAssertEqual(focus.target, left)
        focus.toggle(left)
        XCTAssertNil(focus.target)
    }

    func testContradictoryDirectionRejectsMovingFace() {
        var focus = SpeakerFocus()
        feed(&focus, from: 0, side: .right)
        XCTAssertNil(focus.target)
    }
}
