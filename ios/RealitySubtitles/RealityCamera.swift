import AVFoundation
import Combine
import SwiftUI

nonisolated enum CameraState: Equatable, Sendable {
    case idle
    case requestingPermission
    case starting
    case running
    case disabledByUser
    case permissionDenied
    case permissionRestricted
    case unavailable
    case interrupted
    case failed
}

nonisolated enum CameraZoom {
    // Virtual cameras can expose the ultra-wide lens as native factor 1.
    static func nativeFactor(display: CGFloat, multiplier: CGFloat, limits: ClosedRange<CGFloat>) -> CGFloat {
        let target = min(5, display) / multiplier
        return min(limits.upperBound, max(limits.lowerBound, target))
    }
}

nonisolated protocol RealityCameraCapture {
    var session: AVCaptureSession { get }
    func start(generation: Int, receive: @escaping @Sendable (Int, CameraState) -> Void)
    func stop()
    func zoom(by scale: CGFloat, generation: Int, report: @escaping @Sendable (CGFloat) -> Void)
    func analyzeFaces(_ callback: (@Sendable (FocusFrame) -> Void)?, movie: CaptionMovie?)
}

@MainActor
final class RealityCamera: ObservableObject {
    @Published private(set) var state: CameraState = .idle
    @Published private(set) var isEnabled: Bool

    @Published private(set) var zoomFactor: CGFloat = 1

    func zoom(by scale: CGFloat) {
        guard isPreviewVisible, scale.isFinite, scale > 0 else { return }
        let run = generation
        worker.zoom(by: scale, generation: run) { [weak self] factor in
            Task { @MainActor [weak self] in
                guard let self, self.generation == run, self.isPreviewVisible else { return }
                self.zoomFactor = factor
            }
        }
    }

    @Published private(set) var focus = SpeakerFocus()
    private var focusRun = 0

    func setFocusEnabled(_ enabled: Bool, movie: CaptionMovie? = nil,
                         audio: @escaping @MainActor @Sendable () -> SpeakerFocus.Audio = { .quiet }) {
        focusRun += 1
        let run = focusRun
        focus = SpeakerFocus()
        guard enabled, isPreviewVisible else {
            worker.analyzeFaces(nil, movie: isPreviewVisible ? movie : nil)
            return
        }
        worker.analyzeFaces({ [weak self] frame in
            Task { @MainActor [weak self] in
                guard let self, self.focusRun == run, self.isPreviewVisible else { return }
                if frame.detections.isEmpty && self.focus.faces.isEmpty && self.focus.locked == nil { return }
                self.focus.update(frame, audio: audio())
            }
        }, movie: movie)
    }

    func toggleFocus(_ id: Int) { focus.toggle(id) }

    private let worker: any RealityCameraCapture
    private let defaults: UserDefaults
    private let authorizationStatus: () -> AVAuthorizationStatus
    private let requestAccess: () async -> Bool
    private var permissionRequest: Task<Bool, Never>?
    private var generation = 0

    private static let enabledKey = "realitySubtitles.cameraEnabled"

    var session: AVCaptureSession { worker.session }

    var isPreviewVisible: Bool { state == .running }

    var canRecordVideo: Bool {
        isPreviewVisible && session.outputs.contains { output in
            output is AVCaptureVideoDataOutput &&
            output.connection(with: .video)?.isVideoRotationAngleSupported(90) == true
        }
    }

    init(defaults: UserDefaults = .standard,
         worker: any RealityCameraCapture = RealityCameraWorker(),
         authorizationStatus: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .video) },
         requestAccess: @escaping () async -> Bool = { await AVCaptureDevice.requestAccess(for: .video) }) {
        self.defaults = defaults
        self.worker = worker
        self.authorizationStatus = authorizationStatus
        self.requestAccess = requestAccess
        self.isEnabled = defaults.object(forKey: Self.enabledKey) == nil || defaults.bool(forKey: Self.enabledKey)
        if !isEnabled {
            state = .disabledByUser
        }
    }

    func activateIfEnabled() {
        guard isEnabled else { return }

        switch authorizationStatus() {
        case .authorized:
            guard state != .running, state != .starting else { return }
            startCapture()
        case .notDetermined:
            guard state != .requestingPermission else { return }
            requestPermission()
        case .denied:
            stopCapture(in: .permissionDenied)
        case .restricted:
            stopCapture(in: .permissionRestricted)
        @unknown default:
            stopCapture(in: .permissionRestricted)
        }
    }

    private func requestPermission() {
        stopCapture(in: .requestingPermission)
        let current = generation

        // A rapid off/on may make the same system prompt relevant again.
        if permissionRequest == nil {
            permissionRequest = Task { [weak self, requestAccess] in
                let allowed = await requestAccess()
                self?.permissionRequest = nil
                return allowed
            }
        }
        let request = permissionRequest
        Task { [weak self] in
            guard let allowed = await request?.value,
                  let self, self.isEnabled, self.generation == current else { return }
            switch self.authorizationStatus() {
            case .restricted:
                self.stopCapture(in: .permissionRestricted)
            case .denied:
                self.stopCapture(in: .permissionDenied)
            default:
                if allowed {
                    self.startCapture()
                } else {
                    self.stopCapture(in: .permissionDenied)
                }
            }
        }
    }

    private func startCapture() {
        generation += 1
        zoomFactor = 1
        state = .starting
        worker.start(generation: generation) { [weak self] eventGeneration, state in
            Task { @MainActor [weak self] in
                guard let self, self.generation == eventGeneration, self.isEnabled else { return }
                if state != .running {
                    self.generation += 1
                    self.setFocusEnabled(false)
                }
                self.state = state
            }
        }
    }

    func toggle() {
        if isEnabled {
            continueWithoutCamera()
        } else {
            isEnabled = true
            defaults.set(true, forKey: Self.enabledKey)
            activateIfEnabled()
        }
    }

    func continueWithoutCamera() {
        isEnabled = false
        defaults.set(false, forKey: Self.enabledKey)
        stopCapture(in: .disabledByUser)
    }

    func stopForBackground() {
        stopCapture(in: isEnabled ? .idle : .disabledByUser)
    }

    private func stopCapture(in state: CameraState) {
        generation += 1
        setFocusEnabled(false)
        worker.stop()
        self.state = state
    }
}

nonisolated final class RealityCameraWorker: RealityCameraCapture, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "RealitySubtitles.camera", qos: .userInitiated)
    private let analysisQueue = DispatchQueue(label: "RealitySubtitles.faceAnalysis", qos: .userInitiated)
    private let video = AVCaptureVideoDataOutput()
    private var analyzer: FocusAnalyzer?

    func analyzeFaces(_ callback: (@Sendable (FocusFrame) -> Void)?, movie: CaptionMovie?) {
        queue.async { [self] in
            guard callback != nil || movie != nil, activeGeneration != nil, let link = video.connection(with: .video),
                  link.isVideoRotationAngleSupported(90) else {
                detachAnalyzer()
                return
            }
            let next = FocusAnalyzer(send: callback, movie: movie)
            analyzer = next
            video.setSampleBufferDelegate(next, queue: analysisQueue)
            link.isEnabled = true
        }
    }

    private func detachAnalyzer() {
        video.connection(with: .video)?.isEnabled = false
        video.setSampleBufferDelegate(nil, queue: nil)
        analyzer = nil
    }

    private var activeGeneration: Int?
    private var observers: [NSObjectProtocol] = []

    func start(generation: Int, receive: @escaping @Sendable (Int, CameraState) -> Void) {
        queue.async { [self] in
            guard activeGeneration == nil else { return }
            guard let device = (session.inputs.first as? AVCaptureDeviceInput)?.device
                ?? AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
                receive(generation, .unavailable)
                return
            }

            do {
                if session.inputs.isEmpty {
                    try configure(device: device)
                }
                applyZoom(display: 1, to: device)
                activeGeneration = generation
                observeFailure(generation: generation, receive: receive)
                session.startRunning()
                if session.isRunning {
                    receive(generation, .running)
                } else if session.isInterrupted {
                    finish(generation: generation, state: .interrupted, receive: receive)
                } else {
                    // startRunning reports failures through the runtime-error notification.
                    queue.async { [self] in
                        finish(generation: generation, state: .failed, receive: receive)
                    }
                }
            } catch {
                receive(generation, .failed)
            }
        }
    }

    func stop() {
        queue.async { [self] in stopSession() }
    }

    func zoom(by scale: CGFloat, generation: Int, report: @escaping @Sendable (CGFloat) -> Void) {
        queue.async { [self] in
            guard activeGeneration == generation, session.isRunning,
                  let device = (session.inputs.first as? AVCaptureDeviceInput)?.device else { return }
            let multiplier = device.displayVideoZoomFactorMultiplier
            applyZoom(display: device.videoZoomFactor * multiplier * scale, to: device)
            report(device.videoZoomFactor * multiplier)
        }
    }

    private func applyZoom(display: CGFloat, to device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            let limits = device.minAvailableVideoZoomFactor...device.maxAvailableVideoZoomFactor
            let target = CameraZoom.nativeFactor(display: display, multiplier: device.displayVideoZoomFactorMultiplier,
                                                 limits: limits)
            if device.videoZoomFactor != target { device.videoZoomFactor = target }
        } catch {
            // A temporary configuration lock must not interrupt recording.
            return
        }
    }

    private func stopSession() {
        detachAnalyzer()
        activeGeneration = nil
        removeObservers()
        if session.isRunning || session.isInterrupted {
            session.stopRunning()
        }
    }

    private func configure(device: AVCaptureDevice) throws {
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        session.automaticallyConfiguresApplicationAudioSession = false
        if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }
        guard session.canAddInput(input) else { throw CocoaError(.featureUnsupported) }
        session.addInput(input)
        // A device without video data output still supports the standard preview.
        if session.canAddOutput(video) {
            video.alwaysDiscardsLateVideoFrames = true
            session.addOutput(video)
            if let link = video.connection(with: .video) {
                if link.isVideoRotationAngleSupported(90) { link.videoRotationAngle = 90 }
                link.isEnabled = false
            }
        }
    }

    private func observeFailure(generation: Int, receive: @escaping @Sendable (Int, CameraState) -> Void) {
        for (name, state) in [(AVCaptureSession.wasInterruptedNotification, CameraState.interrupted),
                              (AVCaptureSession.runtimeErrorNotification, CameraState.failed)] {
            observers.append(
                NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) { [weak self] _ in
                    guard let self else { return }
                    self.queue.async { [self] in
                        self.finish(generation: generation, state: state, receive: receive)
                    }
                }
            )
        }
    }

    private func finish(generation: Int, state: CameraState, receive: @Sendable (Int, CameraState) -> Void) {
        guard activeGeneration == generation else { return }
        stopSession()
        if state == .failed {
            session.beginConfiguration()
            for output in session.outputs { session.removeOutput(output) }
            for input in session.inputs { session.removeInput(input) }
            session.commitConfiguration()
        }
        receive(generation, state)
    }

    private func removeObservers() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    deinit { removeObservers() }
}

struct RealityCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewLayerView {
        let view = PreviewLayerView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewLayerView, context: Context) {
        if view.previewLayer.session !== session {
            view.previewLayer.session = session
        }
        view.setNeedsLayout()
    }

    static func dismantleUIView(_ view: PreviewLayerView, coordinator: ()) {
        view.previewLayer.session = nil
    }
}

final class PreviewLayerView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(Theme.obsidian)
        clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The iPhone target declares portrait orientation.
        if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }
}
