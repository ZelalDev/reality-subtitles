import XCTest

final class FirstExperienceUITests: XCTestCase {
    @MainActor
    func testWelcomeExplainsPermissionsBeforePrompting() {
        let app = XCUIApplication()
        app.launchArguments = ["-realitySubtitles.firstExperienceStage", "welcome"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Dünyayı altyazılı izle."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Başlat"].exists)
        capture(app, "welcome")
        app.buttons["Başlayalım"].tap()
        XCTAssertTrue(app.staticTexts["Kendi deneyimini oluştur."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Mikrofon"].exists)
        XCTAssertTrue(app.staticTexts["Kamera"].exists)
        XCTAssertTrue(app.buttons["Devam et"].exists)
        XCTAssertTrue(app.buttons["Kamerasız devam et"].exists)
        XCTAssertFalse(app.buttons["Başlat"].exists)
        capture(app, "permission-explanation")
    }

    @MainActor
    func testReplayUsesPreviewWithoutChangingReadyCameraPreference() {
        let app = XCUIApplication()
        app.launchArguments = ["-replay-onboarding", "-realitySubtitles.firstExperienceStage", "ready",
                               "-realitySubtitles.cameraEnabled", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["Başlayalım"].waitForExistence(timeout: 5))
        app.buttons["Başlayalım"].tap()
        XCTAssertTrue(app.buttons["Kamerasız devam et"].waitForExistence(timeout: 5))
        app.buttons["Devam et"].tap()
        XCTAssertTrue(app.staticTexts["Görsel önizleme. İzinler ve indirmeler çalıştırılmaz."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons["Önizlemeyi kapat"].tap()
        XCTAssertTrue(app.buttons["Başlat"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Kamerayı aç"].exists)
        XCTAssertTrue(app.staticTexts["Mikrofon kapalı"].exists)
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
