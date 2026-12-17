import AVFoundation
import Combine
import SwiftUI
import WhisperKit
import XCTest
@testable import RealitySubtitles

@MainActor
final class RealityCameraTests: XCTestCase {
    func testZoomUsesDisplayUnitsAndHardwareLimits() {
        XCTAssertEqual(CameraZoom.nativeFactor(display: 1, multiplier: 0.5, limits: 1...20), 2)
        XCTAssertEqual(CameraZoom.nativeFactor(display: 0.2, multiplier: 0.5, limits: 1...20), 1)
        XCTAssertEqual(CameraZoom.nativeFactor(display: 9, multiplier: 0.5, limits: 1...20), 10)
        XCTAssertEqual(CameraZoom.nativeFactor(display: 5, multiplier: 1, limits: 1...3), 3)
        XCTAssertEqual(CameraZoom.nativeFactor(display: 0.5, multiplier: 1, limits: 1...3), 1)
    }

    func testZoomRejectsDisabledCameraAndLateUpdates() async throws {
        let (defaults, name) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let capture = CameraCaptureStub()
        let camera = RealityCamera(defaults: defaults, worker: capture, authorizationStatus: { .authorized })
        camera.zoom(by: 2)
        XCTAssertNil(capture.zoomReport)
        camera.activateIfEnabled()
        await expectState(.running, camera: camera) { capture.emit(.running) }
        camera.zoom(by: .nan)
        XCTAssertNil(capture.zoomReport)
        camera.zoom(by: 2)
        let report = try XCTUnwrap(capture.zoomReport)
        report(2)
        await drainCameraCallbacks()
        XCTAssertEqual(camera.zoomFactor, 2)
        camera.stopForBackground()
        camera.activateIfEnabled()
        await expectState(.running, camera: camera) { capture.emit(.running) }
        report(3)
        await drainCameraCallbacks()
        XCTAssertEqual(camera.zoomFactor, 1)
    }

    func testPermissionStatesAndForegroundRefresh() async throws {
        let (defaults, name) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let capture = CameraCaptureStub()
        var authorization = AVAuthorizationStatus.denied
        let camera = RealityCamera(defaults: defaults, worker: capture, authorizationStatus: { authorization })

        camera.activateIfEnabled()
        XCTAssertEqual(camera.state, .permissionDenied)
        authorization = .restricted
        camera.activateIfEnabled()
        XCTAssertEqual(camera.state, .permissionRestricted)
        XCTAssertTrue(capture.starts.isEmpty)

        authorization = .authorized
        camera.activateIfEnabled()
        await expectState(.running, camera: camera) { capture.emit(.running) }
        XCTAssertTrue(camera.isPreviewVisible)
        XCTAssertFalse(camera.canRecordVideo, "Preview alone does not guarantee a video data output")

        authorization = .denied
        camera.activateIfEnabled()
        XCTAssertFalse(camera.isPreviewVisible)
        XCTAssertEqual(camera.state, .permissionDenied)
    }

    func testRapidToggleSharesPermissionPromptAndRejectsObsoleteAnswer() async throws {
        let (defaults, name) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let capture = CameraCaptureStub()
        var reply: CheckedContinuation<Bool, Never>?
        var requestCount = 0
        let requested = expectation(description: "System permission request")
        let camera = RealityCamera(defaults: defaults, worker: capture, authorizationStatus: { .notDetermined },
                                   requestAccess: {
            requestCount += 1
            return await withCheckedContinuation {
                reply = $0
                requested.fulfill()
            }
        })

        camera.activateIfEnabled()
        XCTAssertEqual(camera.state, .requestingPermission)
        await fulfillment(of: [requested], timeout: 2)
        camera.toggle()
        camera.toggle()
        XCTAssertEqual(camera.state, .requestingPermission)
        await expectState(.starting, camera: camera) { reply?.resume(returning: true) }
        XCTAssertEqual(requestCount, 1)
        XCTAssertEqual(capture.starts.count, 1)
    }

    func testLatePermissionReplyCannotRestartAfterBackgroundOrOptOut() async throws {
        for optOut in [false, true] {
            let (defaults, name) = try isolatedDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            let capture = CameraCaptureStub()
            var reply: CheckedContinuation<Bool, Never>?
            var authorization = AVAuthorizationStatus.notDetermined
            let requested = expectation(description: "System permission request")
            let camera = RealityCamera(defaults: defaults, worker: capture, authorizationStatus: { authorization },
                                       requestAccess: {
                await withCheckedContinuation {
                    reply = $0
                    requested.fulfill()
                }
            })

            camera.activateIfEnabled()
            await fulfillment(of: [requested], timeout: 2)
            if optOut { camera.continueWithoutCamera() } else { camera.stopForBackground() }
            reply?.resume(returning: true)
            authorization = .authorized
            await drainCameraCallbacks()
            XCTAssertTrue(capture.starts.isEmpty)
            XCTAssertEqual(camera.state, optOut ? .disabledByUser : .idle)
            camera.activateIfEnabled()
            XCTAssertEqual(capture.starts.count, optOut ? 0 : 1)
        }
    }

    func testInterruptionRetryAndStaleWorkerCallback() async throws {
        let (defaults, name) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let capture = CameraCaptureStub()
        let camera = RealityCamera(defaults: defaults, worker: capture, authorizationStatus: { .authorized })
        camera.activateIfEnabled()
        await expectState(.running, camera: camera) { capture.emit(.running) }
        await expectState(.interrupted, camera: camera) { capture.emit(.interrupted) }
        XCTAssertFalse(camera.isPreviewVisible)
        capture.emit(.running)
        await drainCameraCallbacks()
        XCTAssertEqual(camera.state, .interrupted)

        camera.toggle()
        camera.toggle()
        XCTAssertEqual(camera.state, .starting)
        capture.emit(.running, start: 0)
        await drainCameraCallbacks()
        XCTAssertEqual(camera.state, .starting)
        await expectState(.failed, camera: camera) { capture.emit(.failed) }

        camera.stopForBackground()
        capture.emit(.running)
        await drainCameraCallbacks()
        XCTAssertEqual(camera.state, .idle)
        XCTAssertTrue(camera.isEnabled)
        camera.activateIfEnabled()
        await expectState(.running, camera: camera) { capture.emit(.running) }
        XCTAssertEqual(capture.starts.count, 3)
    }

    func testCameraFailureAndTogglePreserveLiveState() async throws {
        let (defaults, name) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let capture = CameraCaptureStub()
        let camera = RealityCamera(defaults: defaults, worker: capture, authorizationStatus: { .authorized })
        let live = LiveCaptions()
        var presentation = CaptionPresentation()
        let subscription = live.captionEvents.sink { presentation.receive($0, now: 0) }
        defer { subscription.cancel() }
        var reply: CheckedContinuation<Bool, Never>?
        let requested = expectation(description: "Microphone permission request")
        camera.activateIfEnabled()
        XCTAssertFalse(live.active)
        live.start(model: .tiny, permission: {
            await withCheckedContinuation {
                reply = $0
                requested.fulfill()
            }
        }) { XCTFail("The fixture must not start a real microphone") }
        await fulfillment(of: [requested], timeout: 2)
        _ = live.apply([.init(end: 1, text: "Merhaba.")], sampleCount: 32000, trailingSilence: 16000)
        _ = live.apply([.init(end: 1, text: "Dünya")], offset: 32000, sampleCount: 16000, trailingSilence: 0)
        let visible = presentation.visible
        XCTAssertNotNil(visible)
        await expectState(.unavailable, camera: camera) { capture.emit(.unavailable) }
        camera.toggle()
        camera.toggle()
        XCTAssertTrue(live.active)
        XCTAssertFalse(live.recording)
        XCTAssertEqual(live.lines, ["Merhaba."])
        XCTAssertEqual(live.partial, "Dünya")
        XCTAssertEqual(presentation.visible, visible)
        live.stop()
        reply?.resume(returning: false)
    }

    func testCaptureSimulatedDeniedReadyScreen() throws {
        let (defaults, name) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let camera = RealityCamera(defaults: defaults, worker: CameraCaptureStub(), authorizationStatus: { .denied })
        camera.activateIfEnabled()
        XCTAssertEqual(camera.state, .permissionDenied)
        let renderer = ImageRenderer(content: HomeView(camera: camera)
            .environment(\.scenePhase, .active)
            .frame(width: 402, height: 874))
        renderer.scale = 2
        let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
        attachment.name = "03-ready-denied-simulated"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testFocusRejectsStaleFramesAfterDisablingAndRestarting() async throws {
        let (defaults, name) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let capture = CameraCaptureStub()
        let camera = RealityCamera(defaults: defaults, worker: capture, authorizationStatus: { .authorized })
        camera.activateIfEnabled()
        await expectState(.running, camera: camera) { capture.emit(.running) }
        camera.setFocusEnabled(true)
        let old = try XCTUnwrap(capture.callback)
        let frame = FocusFrame(size: CGSize(width: 720, height: 1280), time: 1, detections: [
            .init(box: CGRect(x: 0.3, y: 0.2, width: 0.2, height: 0.2), opening: 0.1)
        ])
        old(frame)
        await drainCameraCallbacks()
        camera.toggleFocus(try XCTUnwrap(camera.focus.target))
        XCTAssertNotNil(camera.focus.locked)
        camera.setFocusEnabled(false)
        XCTAssertNil(capture.callback)
        camera.setFocusEnabled(true)
        old(frame)
        await drainCameraCallbacks()
        XCTAssertTrue(camera.focus.faces.isEmpty)
        let current = try XCTUnwrap(capture.callback)
        camera.stopForBackground()
        current(frame)
        await drainCameraCallbacks()
        XCTAssertNil(capture.callback)
        XCTAssertNil(camera.focus.target)
        XCTAssertNil(camera.focus.locked)
    }

    private func expectState(_ state: CameraState, camera: RealityCamera, action: () -> Void) async {
        let published = expectation(description: "Camera state: \(state)")
        let subscription = camera.$state.dropFirst().filter { $0 == state }.first().sink { _ in published.fulfill() }
        action()
        await fulfillment(of: [published], timeout: 2)
        subscription.cancel()
    }

    private func drainCameraCallbacks() async {
        // Enqueue a main-queue barrier behind callbacks already handed off to the main actor.
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private func isolatedDefaults() throws -> (UserDefaults, String) {
        let name = "RealityCameraTests.\(UUID())"
        return (try XCTUnwrap(UserDefaults(suiteName: name)), name)
    }
}

private nonisolated final class CameraCaptureStub: RealityCameraCapture {
    let session = AVCaptureSession()
    private(set) var starts: [(Int, @Sendable (Int, CameraState) -> Void)] = []

    func start(generation: Int, receive: @escaping @Sendable (Int, CameraState) -> Void) {
        starts.append((generation, receive))
    }

    var callback: (@Sendable (FocusFrame) -> Void)?
    func analyzeFaces(_ callback: (@Sendable (FocusFrame) -> Void)?, movie: CaptionMovie?) { self.callback = callback }
    var zoomReport: (@Sendable (CGFloat) -> Void)?
    func zoom(by scale: CGFloat, generation: Int, report: @escaping @Sendable (CGFloat) -> Void) {
        zoomReport = report
    }
    func stop() {}

    func emit(_ state: CameraState, start: Int? = nil) {
        let (generation, receive) = starts[start ?? starts.count - 1]
        receive(generation, state)
    }
}
