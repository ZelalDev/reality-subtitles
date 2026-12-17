import XCTest

final class RealitySubtitlesUITests: XCTestCase {

    @MainActor
    func testReadyShellAndCameraToggle() {
        let app = XCUIApplication()
        app.launchArguments += ["-realitySubtitles.firstExperienceStage", "ready", "-realitySubtitles.cameraEnabled", "YES"]
        app.launch()

        XCTAssertTrue(app.buttons["Başlat"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Mikrofon kapalı"].exists)
        let startButton = app.buttons["Başlat"]
        XCTAssertTrue(startButton.waitForExistence(timeout: 5))
        XCTAssertTrue(startButton.isHittable)
        XCTAssertGreaterThan(startButton.frame.width, startButton.frame.height)
        XCTAssertGreaterThanOrEqual(startButton.frame.height, 54)
        XCTAssertGreaterThanOrEqual(startButton.frame.width, 132)
        XCTAssertGreaterThanOrEqual(startButton.frame.minY - app.staticTexts["Mikrofon kapalı"].frame.maxY, 12)

        let closeCamera = app.buttons["Kamerayı kapat"]
        let openCamera = app.buttons["Kamerayı aç"]
        XCTAssertTrue(closeCamera.isHittable)
        let appearance = app.buttons["Görünüm"]
        XCTAssertTrue(appearance.isHittable)
        XCTAssertEqual(closeCamera.frame.midY, appearance.frame.midY, accuracy: 2)
        XCTAssertLessThanOrEqual(abs(appearance.frame.minX - closeCamera.frame.maxX), 3)
        if app.staticTexts["Arka kamera kullanılamıyor."].waitForExistence(timeout: 3) {
            attachScreenshot(app, name: "01-ready-enabled-camera-unavailable")
        } else {
            attachScreenshot(app, name: "01-ready-camera-enabled")
        }

        closeCamera.tap()
        XCTAssertTrue(openCamera.waitForExistence(timeout: 3))
        XCTAssertTrue(startButton.isHittable)
        XCTAssertTrue(app.staticTexts["Mikrofon kapalı"].exists)
        XCTAssertFalse(app.staticTexts["Kamera erişimi kapalı"].exists)
        XCTAssertFalse(app.staticTexts["Arka kamera kullanılamıyor."].exists)
        attachScreenshot(app, name: "02-ready-camera-disabled")

        openCamera.tap()
        XCTAssertTrue(closeCamera.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Mikrofon kapalı"].exists)
    }

    @MainActor
    func testStartMenuDismissesWithoutStarting() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-realitySubtitles.firstExperienceStage", "ready", "-realitySubtitles.cameraEnabled", "YES"]
        app.launch()
        let start = app.buttons["Başlat"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        guard app.buttons["capture-options"].waitForExistence(timeout: 6) else {
            throw XCTSkip("Requires a working rear camera")
        }
        XCTAssertFalse(app.buttons["Video kaydı"].exists)
        start.tap()
        XCTAssertTrue(app.buttons["Canlı altyazı"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["Video kaydı"].isHittable)
        XCTAssertFalse(app.staticTexts["Mikrofon kapalı"].exists)
        XCTAssertFalse(app.buttons["Durdur"].exists)
        attachScreenshot(app, name: "start-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        XCTAssertTrue(app.buttons["Video kaydı"].waitForNonExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["Mikrofon kapalı"].waitForExistence(timeout: 2))
        XCTAssertTrue(start.isHittable)
    }

    @MainActor
    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testControlsAtLargestAccessibilitySize() {
        let app = XCUIApplication()
        app.launchArguments += ["-realitySubtitles.firstExperienceStage", "ready", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        XCTAssertTrue(app.buttons["Başlat"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Mikrofon kapalı"].exists)
        XCTAssertTrue(app.buttons["Başlat"].isHittable)
    }

    @MainActor
    func testLaunchPerformance() throws {
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            let app = XCUIApplication()
            app.launchArguments = ["-realitySubtitles.firstExperienceStage", "ready"]
            app.launch()
        }
    }
}
