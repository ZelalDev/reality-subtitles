import SwiftUI
import XCTest
@testable import RealitySubtitles

@MainActor
final class PureRealityTests: XCTestCase {
    func testApprovedDesignTokens() {
        XCTAssertEqual(Theme.touch, 44)
        XCTAssertEqual(Theme.defaultCaptionSize, 23)
        XCTAssertEqual(Theme.captionSizeRange, 16...32)
        XCTAssertEqual(Theme.defaultCaptionOpacity, 0.75)
        XCTAssertEqual(Theme.captionCornerRadius, 5)
        XCTAssertEqual(Theme.motionFast, 0.15)
        XCTAssertEqual(Theme.motionStandard, 0.20)
        XCTAssertEqual(Theme.motionMax, 0.25)
        XCTAssertNil(Theme.animation(reduceMotion: true))
        XCTAssertNotNil(Theme.animation(reduceMotion: false))
        XCTAssertEqual(
            [PureRealityTextStyle.heading, .sheetHeading, .controlLabel, .secondaryStatus, .caption()].map(\.baseSize),
            [28, 20, 17, 13, 23]
        )
        XCTAssertEqual(Theme.obsidian, Color(red: 16 / 255, green: 16 / 255, blue: 16 / 255))
        XCTAssertEqual(Theme.overlaySurface, Color(red: 41 / 255, green: 41 / 255, blue: 41 / 255))
        XCTAssertEqual(Theme.secondaryLight, Color(red: 184 / 255, green: 184 / 255, blue: 184 / 255))
        XCTAssertEqual(Theme.primaryLight, Color(red: 245 / 255, green: 245 / 255, blue: 245 / 255))
    }

    func testControlLayoutAndDynamicType() {
        let icon = OverlayIconButton(systemImage: "video.fill", accessibilityLabel: "Kamera") {}
        let capsule = OverlayCapsuleButton(title: "Başlat", systemImage: "mic.fill") {}
        for size in [fittingSize(icon), fittingSize(capsule)] {
            XCTAssertGreaterThanOrEqual(size.width, 44)
            XCTAssertGreaterThanOrEqual(size.height, 44)
        }
        let caption = PureRealityCaptionText(text: "İstanbul vapuru saat üçte kalkacak.")
        let standard = fittingSize(caption.environment(\.dynamicTypeSize, .large))
        let accessibility = fittingSize(caption.environment(\.dynamicTypeSize, .accessibility5))
        XCTAssertGreaterThan(accessibility.height, standard.height)
        XCTAssertGreaterThan(
            fittingSize(icon.environment(\.dynamicTypeSize, .accessibility5)).height,
            fittingSize(icon.environment(\.dynamicTypeSize, .large)).height
        )
    }

    func testWaveRequiresActiveCapture() {
        XCTAssertEqual(fittingSize(LiveAudioWaveIndicator(isCapturing: false, measuredLevel: 1)), .zero)
        XCTAssertGreaterThan(fittingSize(LiveAudioWaveIndicator(isCapturing: true)).height, 0)
    }

    #if DEBUG
    func testCaptureComponentPreviewScenarios() throws {
        try capture("01-camera-bright-dark", PureRealityComponentPreview(cameraSymbol: "circle.lefthalf.filled"))
        try capture("02-camera-complex", PureRealityComponentPreview(cameraSymbol: "building.2.crop.circle.fill")
            .environment(\.colorScheme, .dark))
        try capture("03-camera-off-light", PureRealityComponentPreview()
            .environment(\.colorScheme, .light))
        try capture("04-camera-off-dark-accessibility", PureRealityComponentPreview()
            .environment(\.colorScheme, .dark)
            .environment(\.dynamicTypeSize, .accessibility5))
    }

    private func capture(_ name: String, _ view: some View) throws {
        let renderer = ImageRenderer(content: view.frame(width: 402).fixedSize(horizontal: false, vertical: true))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage)
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    #endif

    private func fittingSize(_ view: some View) -> CGSize {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 320, height: 1200))
    }
}
