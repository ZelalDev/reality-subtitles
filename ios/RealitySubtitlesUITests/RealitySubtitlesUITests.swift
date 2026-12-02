//
//  RealitySubtitlesUITests.swift
//  RealitySubtitlesUITests
//
//  Created by Zelal Aydın on 8.10.2026.
//

import XCTest

final class RealitySubtitlesUITests: XCTestCase {

    @MainActor
    func testHomeAndInfoPanel() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["Kamera ve sesi başlat"].isHittable)
        XCTAssertFalse(app.buttons["Transkripti paylaş"].isEnabled)
        app.buttons["Bilgi"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "İlk kullanımda")).firstMatch.waitForExistence(timeout: 5))
        app.buttons["Kapat"].tap()
        XCTAssertTrue(app.buttons["Kamera ve sesi başlat"].isHittable)
    }

    @MainActor
    func testControlsAtLargestAccessibilitySize() {
        let app = XCUIApplication()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.buttons["Kamera ve sesi başlat"].isHittable)
        app.buttons["Bilgi"].tap()
        XCTAssertTrue(app.buttons["Kapat"].isHittable)
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
