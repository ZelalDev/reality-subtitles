import XCTest

final class AppearanceUITests: XCTestCase {
    @MainActor
    func testAppearanceSettingsAndDismissal() {
        let app = XCUIApplication()
        app.launchArguments = ["-realitySubtitles.firstExperienceStage", "ready"]
        app.launch()
        let appearance = app.buttons["Görünüm"]
        XCTAssertTrue(appearance.waitForExistence(timeout: 5))
        appearance.tap()
        let close = app.buttons["Kapat"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        let mode = app.buttons["caption-mode"]
        mode.tap()
        app.buttons["Rolling Text"].tap()
        let size = app.sliders["caption-size"]
        let opacity = app.sliders["caption-opacity"]
        XCTAssertTrue(size.exists)
        XCTAssertTrue(opacity.exists)
        size.adjust(toNormalizedSliderPosition: 0)
        if size.value as? String != "16 punto" {
            let points = Int((size.value as? String ?? "").split(separator: " ").first ?? "") ?? 18
            let trackPosition = 0.035 + 0.93 * Double(points - 16) / 16
            size.coordinate(withNormalizedOffset: CGVector(dx: trackPosition, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: size.coordinate(withNormalizedOffset: CGVector(dx: -0.02, dy: 0.5)))
        }
        XCTAssertEqual(size.value as? String, "16 punto")
        size.adjust(toNormalizedSliderPosition: 1)
        if size.value as? String != "32 punto" {
            size.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: size.coordinate(withNormalizedOffset: CGVector(dx: 1.04, dy: 0.5)))
        }
        XCTAssertEqual(size.value as? String, "32 punto")
        opacity.adjust(toNormalizedSliderPosition: 0)
        XCTAssertEqual(opacity.value as? String, "Yüzde 0")

        let pin = app.switches["Kontrolleri sürekli göster"]
        if !pin.isHittable { app.swipeUp() }
        let initialPin = pin.value as? String
        pin.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let changedPin = pin.value as? String
        XCTAssertNotEqual(initialPin, changedPin)
        close.tap()
        app.terminate()
        app.launch()
        appearance.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(mode.label.contains("Rolling Text"))
        XCTAssertEqual(size.value as? String, "32 punto")
        XCTAssertEqual(opacity.value as? String, "Yüzde 0")
        if !pin.isHittable { app.swipeUp() }
        XCTAssertEqual(pin.value as? String, changedPin)
        app.buttons["Sıfırla"].tap()
        XCTAssertTrue(mode.label.contains("Natural Flow"))
        XCTAssertEqual(pin.value as? String, changedPin)
        if !size.isHittable { app.swipeDown() }
        XCTAssertEqual(size.value as? String, "23 punto")
        XCTAssertEqual(opacity.value as? String, "Yüzde 75")
        if !pin.isHittable { app.swipeUp() }
        pin.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        close.tap()
        XCTAssertTrue(app.buttons["Başlat"].waitForExistence(timeout: 5))
    }
}
