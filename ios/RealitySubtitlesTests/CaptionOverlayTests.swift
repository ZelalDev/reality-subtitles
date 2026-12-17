import SwiftUI
import XCTest
@testable import RealitySubtitles

@MainActor
final class CaptionOverlayTests: XCTestCase {
    func testCaptureCaptionScenariosAndVerifyIndependentControlLayer() throws {
        let short = "İstanbul vapuru saat üçte kalkacak."
        let long = CaptionPresentation.phrases("Öğretmen bugün zamanlama algoritmalarını anlattı, ardından öğrencilerin sorularını yanıtladı.")
        let cases: [(String, String, Color, Bool)] = [
            ("01-natural-short-bright", short, .white, true),
            ("02-natural-long-first", long[0], .black, true),
            ("03-natural-long-next", long[1], .black, true),
            ("04-rolling-one-word", "Bugün", .black, true),
            ("05-rolling-many-words", "Bugün işlemci zamanlama algoritmalarını", .black, true),
            ("06-rolling-next-caption", "Ardından bir örnek çözeceğiz.", .black, true),
            ("07-camera-off", short, Theme.obsidian, true),
            ("08-recording-silence", "", Theme.obsidian, true)
        ]
        for (name, caption, background, recording) in cases {
            try capture(name, scene(caption, background, recording, controls: true))
        }
        try capture("09-large-dynamic-type", scene(short, Theme.obsidian, true, controls: true)
            .environment(\.dynamicTypeSize, .accessibility5))
        try capture("10-complex-camera-simulation", scene(short, .white, true, controls: true, complex: true))
        let withControls = try render(scene(short, .white, true, controls: true))
        let withoutControls = try render(scene(short, .white, true, controls: false))
        let captionBand = CGRect(x: 0, y: 690, width: 393, height: 74)
        let shown = try XCTUnwrap(withControls.cgImage?.cropping(to: captionBand)?.dataProvider?.data)
        let hidden = try XCTUnwrap(withoutControls.cgImage?.cropping(to: captionBand)?.dataProvider?.data)
        XCTAssertEqual(shown as Data, hidden as Data)
        let blank = try render(scene("", .white, false, controls: false))
        let empty = try XCTUnwrap(blank.cgImage?.cropping(to: captionBand)?.dataProvider?.data)
        XCTAssertNotEqual(shown as Data, empty as Data)
        attach(withoutControls, name: "11-controls-hidden-layout-check")
        try capture("12-microphone-off", scene("", Theme.obsidian, false, controls: false))
    }

    private func scene(_ caption: String, _ background: Color, _ recording: Bool,
                       controls: Bool, complex: Bool = false) -> some View {
        ZStack(alignment: .bottom) {
            background
            if complex {
                Image(systemName: "building.2.crop.circle.fill")
                    .resizable()
                    .scaledToFill()
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Theme.secondaryLight)
                    .frame(width: 393, height: 852)
                    .clipped()
            }
            CaptionOverlay(text: caption, isRecording: recording, showsSilenceWave: recording && caption.isEmpty)
            if controls {
                HStack(spacing: Theme.md) {
                    OverlayIconButton(systemImage: "video.fill", accessibilityLabel: "Kamerayı kapat", isActive: true) {}
                    OverlayCapsuleButton(title: "Durdur", systemImage: "stop.fill", role: .stop) {}
                }
                .padding(.bottom, Theme.lg)
            }
        }
        .frame(width: 393, height: 852)
    }

    private func render(_ view: some View) throws -> UIImage {
        try XCTUnwrap(ImageRenderer(content: view).uiImage)
    }

    private func capture(_ name: String, _ view: some View) throws {
        attach(try render(view), name: name)
    }

    private func attach(_ image: UIImage, name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
