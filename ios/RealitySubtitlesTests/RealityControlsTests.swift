import SwiftUI
import XCTest
@testable import RealitySubtitles

@MainActor
final class RealityControlsTests: XCTestCase {
    func testRecordingEngineBadges() async throws {
        for engine in [LiveCaptions.Engine.appleSpeech, .whisper] {
            let filming = engine == .appleSpeech
            let background = filming ? Color(white: 0.85) : Theme.obsidian
            func row(_ visible: Bool) -> some View {
                background.overlay(alignment: .top) {
                    RecordingStatusRow(engine: engine, filming: filming, controlsVisible: visible)
                        .padding(Theme.md)
                }.frame(width: 393, height: 852)
            }
            let shown = try await render(row(true))
            let hidden = try await render(row(false))
            let blank = try await render(background.frame(width: 393, height: 852))
            func region(_ image: UIImage, x: CGFloat) throws -> Data {
                try XCTUnwrap(image.cgImage?.cropping(to: CGRect(x: x, y: 0, width: 180, height: 80))?.dataProvider?.data) as Data
            }
            XCTAssertNotEqual(try region(shown, x: 210), try region(hidden, x: 210))
            XCTAssertEqual(try region(hidden, x: 210), try region(blank, x: 210))
            if filming {
                XCTAssertEqual(try region(shown, x: 0), try region(hidden, x: 0))
                XCTAssertNotEqual(try region(hidden, x: 0), try region(blank, x: 0))
            }
            attach(shown, name: "engine-\(engine.rawValue)")
            attach(hidden, name: "hidden-\(engine.rawValue)")
        }
    }

    func testPortraitControlScreensAndStableCaptionBand() async throws {
        let natural = "İstanbul vapuru saat üçte kalkacak."
        let rolling = "Bugün işlemci zamanlama"
        let bright = Color(white: 0.93)
        let dark = Color(white: 0.17)
        try await save("01-ready-camera-enabled-bright", scene(bright, text: "", live: false, visible: true, camera: true))
        try await save("02-ready-camera-disabled", scene(Theme.obsidian, text: "", live: false, visible: true, camera: false))

        for (name, text, background) in [("natural", natural, bright), ("rolling", rolling, dark)] {
            let shown = try await render(scene(background, text: text, live: true, visible: true, camera: true))
            let hidden = try await render(scene(background, text: text, live: true, visible: false, camera: true))
            let blank = try await render(scene(background, text: "", live: true, visible: false, camera: true))
            let band = CGRect(x: 0, y: 690, width: 393, height: 69)
            func pixels(_ image: UIImage) throws -> Data {
                try XCTUnwrap(image.cgImage?.cropping(to: band)?.dataProvider?.data) as Data
            }
            XCTAssertEqual(try pixels(shown), try pixels(hidden))
            XCTAssertNotEqual(try pixels(shown), try pixels(blank))
            XCTAssertNotEqual(shown.pngData(), hidden.pngData())
            attach(shown, name: "\(name)-controls-visible")
            attach(hidden, name: "\(name)-controls-hidden")
        }

        try await save("07-large-dynamic-type", scene(Theme.obsidian, text: natural, live: true, visible: true, camera: false)
            .environment(\.dynamicTypeSize, .accessibility5))
    }

    func testNativeControlsOverCameraContrastFixtures() async throws {
        let controls = RealityControls(isActive: true, cameraEnabled: true, areVisible: true,
                                       toggleCamera: {}, toggleRecording: {}, openAppearance: {}, openHistory: {},
                                       animatesVisibility: false)
        try await save("contrast-bright", controls.frame(width: 393, height: 852).background(.white))
        try await save("contrast-dark", controls.frame(width: 393, height: 852).background(.black))
        let pattern = Canvas { context, size in
            for y in stride(from: 0, to: Int(size.height), by: 12) {
                for x in stride(from: 0, to: Int(size.width), by: 12) {
                    let box = CGRect(x: x, y: y, width: 12, height: 12)
                    context.fill(Path(box), with: .color((x / 12 + y / 12).isMultiple(of: 2) ? .white : .black))
                }
            }
        }
        try await save("contrast-complex", controls.frame(width: 393, height: 852).background(pattern))
        let ready = RealityControls(isActive: false, cameraEnabled: true, areVisible: true,
                                    toggleCamera: {}, toggleRecording: {}, openAppearance: {}, openHistory: {},
                                    animatesVisibility: false)
        try await save("ready-glass-complex", ZStack {
            pattern
            CameraPresentationShade(isReady: true)
            ready
        }.frame(width: 393, height: 852))
    }

    private func scene(_ background: Color, text: String, live: Bool, visible: Bool, camera: Bool) -> some View {
        ZStack {
            background
            if camera {
                CameraPresentationShade(isReady: !live)
            }
            CaptionOverlay(text: text, isRecording: live)
            RealityControls(isActive: live, cameraEnabled: camera, areVisible: visible,
                            toggleCamera: {}, toggleRecording: {}, openAppearance: {}, openHistory: {},
                            animatesVisibility: false)
        }
        .frame(width: 393, height: 852)
    }

    private func render(_ view: some View) async throws -> UIImage {
        // Accessibility focus attaches a platform-backed view, which ImageRenderer omits.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let host = UIHostingController(rootView: view.ignoresSafeArea())
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            previousKeyWindow?.makeKey()
        }
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()
        // Let UIKit commit the new window before taking a hierarchy snapshot.
        try await Task.sleep(for: .milliseconds(100))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        var drawn = false
        let image = renderer.image { _ in
            drawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(drawn)
        return image
    }

    private func save(_ name: String, _ view: some View) async throws {
        attach(try await render(view), name: name)
    }

    private func attach(_ screenshot: UIImage, name: String) {
        let attachment = XCTAttachment(image: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
