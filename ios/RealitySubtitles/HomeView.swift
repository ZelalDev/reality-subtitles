import AVFoundation
import SwiftUI

struct HomeView: View {
    @AppStorage("realitySubtitles.speakerFocus") private var speakerFocus = true
    private var tracking: Bool {
        speakerFocus && camera.isPreviewVisible && live.recording && scenePhase == .active
    }

    @ScaledMetric(relativeTo: .title2) private var captionScale: CGFloat = 1
    @GestureState private var pinch: CGFloat?
    @StateObject private var camera: RealityCamera
    @StateObject private var live: LiveCaptions
    @StateObject private var captions = CaptionPresentationDriver()
    @StateObject private var appearanceStorage = CaptionAppearanceStorage()
    @State private var movie: CaptionMovie?
    @State private var movieURL: URL?
    @State private var preparingMovie = false
    @State private var movieIssue: MovieProgress.Issue?
    @State private var movieStartError: MovieProgress.Issue?
    @State private var confirmReplacement = false
    @State private var nextWithVideo = false
    private var filming: Bool { movie != nil && live.recording && camera.isPreviewVisible }

    @State private var history = ConversationHistory()
    @State private var sheet: Sheet?
    @AppStorage("selectedWhisperModel") private var model = WhisperModel.liveDefault

    @AppStorage("realitySubtitles.didShowControlHint") private var didShowControlHint = false
    @State private var showsControlHint = false
    @State private var canShowControlHint = false
    @State private var soundSide: SoundSide?
    @State private var feedback = AdaptiveFeedback()
    @State private var controls = ControlVisibility()
    @State private var controlFocused = false
    private enum Sheet: String, Identifiable {
        case appearance, history, cameraRecovery
        var id: Self { self }
    }

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor
    init(camera: RealityCamera? = nil, live: LiveCaptions? = nil) {
        _camera = StateObject(wrappedValue: camera ?? RealityCamera())
        _live = StateObject(wrappedValue: live ?? LiveCaptions())
    }

    private var captionMode: CaptionPresentation.Mode {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-rolling-caption-preview") { return .rollingText }
        #endif
        return appearanceStorage.value.mode
    }

    private var isMicrophoneDenied: Bool {
        AVAudioApplication.shared.recordPermission == .denied
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private var pinnedControls: Bool {
        appearanceStorage.value.keepsControlsVisible || sheet != nil || voiceOverEnabled || controlFocused
    }

    var body: some View {
        let scaledCaptionSize = appearanceStorage.value.size * captionScale
        ZStack {
            Theme.obsidian
                .ignoresSafeArea()

            if camera.isPreviewVisible {
                RealityCameraPreview(session: camera.session)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                CameraPresentationShade(isReady: !live.active)
                    .ignoresSafeArea()
                    .animation(Theme.animation(reduceMotion: reduceMotion), value: live.active)
            }

            if live.recording {
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture {
                        if canShowControlHint { didShowControlHint = true }
                        showsControlHint = false
                        controls.tapScene(now: now)
                    }
                    .accessibilityHidden(true)
            }

            FocusOverlay(focus: tracking ? camera.focus : SpeakerFocus(),
                         toggle: camera.toggleFocus, text: captions.text, recording: live.recording,
                         appearance: appearanceStorage.value, silence: feedback.showsSilenceWave)
                .onGeometryChange(for: CGSize.self) { proxy in
                    CGSize(width: proxy.size.width, height: scaledCaptionSize)
                } action: { layout in
                    captions.resize(width: layout.width, size: layout.height)
                }
                .onChange(of: [tracking, filming], initial: true) { _, _ in
                    camera.setFocusEnabled(tracking, movie: filming ? movie : nil) { [weak source = live] in
                        guard let live = source, let input = live.feedbackAudio else { return .quiet }
                        let now = ProcessInfo.processInfo.systemUptime
                        guard (0...0.5).contains(now - input.observedAt), input.quietDuration < 0.35 else { return .quiet }
                        return .init(active: true, side: live.soundSide(at: now))
                    }
                }
                .task(id: filming ? movie?.url : nil) {
                    guard filming, let current = movie else { return }
                    let start = ProcessInfo.processInfo.systemUptime
                    while !Task.isCancelled {
                        if let issue = await current.checkProgress(since: start) {
                            guard !Task.isCancelled, movie === current, filming else { return }
                            movieIssue = issue
                            live.finishRecording()
                            finishMovie()
                            return
                        }
                        do { try await Task.sleep(for: .milliseconds(400)) }
                        catch { return }
                    }
                }
                .onChange(of: captions.text) { _, text in
                    movie?.caption(text, appearance: appearanceStorage.value)
                }
                .onChange(of: camera.isPreviewVisible) { _, visible in
                    if !visible && movie != nil && !live.isFinishing {
                        movieIssue = .video
                        stopRecording(message: "Kamera kapandığı için video kaydı durdu.")
                    }
                }
                .onChange(of: live.active) { _, active in
                    if !active {
                        finishMovie()
                        if scenePhase == .active { live.warmUpIfIdle() }
                    }
                }

            RealityControls(isActive: live.active, cameraEnabled: camera.isEnabled,
                            areVisible: controls.isVisible,
                            toggleCamera: toggleCamera, toggleRecording: toggleRecording,
                            openAppearance: { sheet = .appearance },
                            openHistory: { sheet = .history },
                            hasStoppedHistory: history.session != nil && !live.active,
                            startMovie: camera.isPreviewVisible ? { requestStart(video: true) } : nil,
                            onAccessibilityFocus: { controlFocused = $0 })
                .disabled(preparingMovie || live.isFinishing)
            if live.recording, let side = soundSide {
                Image(systemName: side == .left ? "chevron.left" : "chevron.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color(red: 0.24, green: 1, blue: 0.83))
                    .frame(width: 30, height: 38)
                    .background(.black.opacity(0.68), in: Capsule())
                    .frame(maxWidth: .infinity, alignment: side == .left ? .leading : .trailing)
                    .environment(\.layoutDirection, .leftToRight)
                    .padding(.horizontal, 8)
                    .allowsHitTesting(false)
                    .accessibilityLabel(side == .left ? "Ses solda daha güçlü" : "Ses sağda daha güçlü")
                    .transition(.opacity)
            }

            if camera.isPreviewVisible, pinch != nil {
                ZoomIndicator(factor: camera.zoomFactor)
            }

            VStack(spacing: Theme.sm) {
                if let engine = live.recordingEngine, controls.isVisible || filming {
                    RecordingStatusRow(engine: engine, filming: filming, controlsVisible: controls.isVisible)
                }
                topStatusArea
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, Theme.md)
            .padding(.top, live.recording ? Theme.md : Theme.lg + (live.active ? 0 : Theme.touch + Theme.md))
        }
        .simultaneousGesture(
            MagnifyGesture(minimumScaleDelta: 0.01)
                .updating($pinch) { value, scale, _ in scale = value.magnification },
            isEnabled: camera.isPreviewVisible
        )
        .onChange(of: pinch) { previous, current in
            guard let current else { return }
            camera.zoom(by: current / (previous ?? 1))
        }
        .sensoryFeedback(trigger: live.recording) { _, recording in
            recording ? .start : .stop
        }
        .onChange(of: live.recording, initial: true) { _, recording in
            controls.setLive(recording, now: now)
            canShowControlHint = recording && !didShowControlHint
            if !recording { showsControlHint = false }
        }
        .task(id: live.recording && !controls.isVisible && !pinnedControls && scenePhase == .active) {
            guard live.recording, !controls.isVisible, !pinnedControls, scenePhase == .active,
                  canShowControlHint, !didShowControlHint else {
                showsControlHint = false
                return
            }
            guard currentFeedback == nil else { return }
            didShowControlHint = true
            showsControlHint = true
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { showsControlHint = false }
        }
        .onChange(of: pinnedControls, initial: true) { _, pinned in
            controls.setPinned(pinned, now: now)
        }
        .task(id: controls.timer) {
            guard let token = controls.timer else { return }
            try? await Task.sleep(for: .seconds(max(0, token.deadline - now)))
            guard !Task.isCancelled else { return }
            controls.expire(token, now: max(now, token.deadline))
        }
        .task(id: live.recording && scenePhase == .active) {
            guard live.recording, scenePhase == .active else {
                soundSide = nil
                feedback = AdaptiveFeedback()
                return
            }
            while !Task.isCancelled {
                let side = live.soundSide(at: now)
                if side != soundSide {
                    withAnimation(Theme.animation(reduceMotion: reduceMotion)) { soundSide = side }
                }
                var next = feedback
                next.update(live.feedbackAudio, now: now)
                if next != feedback { feedback = next }
                do { try await Task.sleep(for: .milliseconds(250)) }
                catch { return }
            }
        }
        .onChange(of: shouldOfferCameraRecovery, initial: true) { _, offer in
            if offer && sheet == nil { sheet = .cameraRecovery }
            if !offer && sheet == .cameraRecovery { sheet = nil }
        }
        .onChange(of: sheet) { _, presented in
            if presented == nil && shouldOfferCameraRecovery { sheet = .cameraRecovery }
        }
        .onChange(of: captionMode, initial: true) { _, mode in captions.setMode(mode) }
        .onReceive(live.captionEvents) { event in
            history.receive(event)
            captions.receive(event)
        }
        .alert("Video kaydı başlatılamadı", isPresented: Binding(
            get: { movieStartError != nil }, set: { if !$0 { movieStartError = nil } }
        )) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(movieStartError?.message ?? "")
        }
        .alert("Yeni oturum başlatılsın mı?", isPresented: $confirmReplacement) {
            Button("Önce kaydet") { sheet = .history }
            Button("Yeni oturum", role: .destructive) { startSession(video: nextWithVideo) }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Önceki geçici video ve konuşma geçmişi silinecek. Dışa aktardığın dosyalar korunur.")
        }
        .sheet(item: $sheet) { presented in
            switch presented {
            case .appearance:
                AppearanceSheet(appearance: $appearanceStorage.value, captions: captions,
                                directionAvailable: live.directionAvailable)
            case .history:
                ConversationHistorySheet(history: $history, lines: live.lines, movieURL: movieURL,
                                         preparingMovie: preparingMovie, movieIssue: movieIssue)
            case .cameraRecovery:
                cameraRecoverySheet
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .background:
                live.cancelWarmup()
                stopRecording()
                camera.stopForBackground()
            case .active:
                live.warmUpIfIdle()
                camera.activateIfEnabled()
            default:
                break
            }
        }
        .onDisappear {
            live.cancelWarmup()
            stopRecording()
            camera.stopForBackground()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if live.active,
               note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                stopRecording(message: "Ses kesintiye uğradı. Devam etmek için başlatın.")
            }
        }
    }

    private var currentFeedback: AdaptiveFeedback.Status? {
        feedback.status(active: live.active, recording: live.recording, message: live.status,
                        microphoneDenied: isMicrophoneDenied, camera: camera.state)
    }

    private var shouldOfferCameraRecovery: Bool {
        currentFeedback == .cameraRecovery
    }

    @ViewBuilder
    private var topStatusArea: some View {
        switch currentFeedback {
        case let .failure(text, microphoneSettings):
            VStack(spacing: Theme.sm) {
                OverlayStatusBadge(text: text, systemImage: "exclamationmark.triangle.fill", isWarning: true)
                if microphoneSettings {
                    OverlayCapsuleButton(title: "Ayarları aç", systemImage: "gear", role: .secondary,
                                         action: openAppSettings)
                }
            }
        case let .preparation(text):
            OverlayStatusBadge(text: text, systemImage: "hourglass")
        case let .camera(text):
            OverlayStatusBadge(text: text, systemImage: "video.slash")
        case .delay:
            OverlayStatusBadge(text: "Altyazı gecikiyor", systemImage: "hourglass")
        case .missingInput:
            OverlayStatusBadge(text: "Mikrofondan veri gelmiyor. Durdurup yeniden başlatın.", systemImage: "mic.slash", isWarning: true)
        case nil:
            if showsControlHint {
                OverlayStatusBadge(text: "Kontroller için ekrana dokun.")
            }
        case .cameraRecovery:
            EmptyView()
        }
    }

    private var cameraRecoverySheet: some View {
        NavigationStack {
            Form {
                Button("Ayarları aç", action: openAppSettings)
                Button("Kamerasız devam et") {
                    camera.continueWithoutCamera()
                    sheet = nil
                }
            }
            .navigationTitle("Kamera erişimi kapalı")
            .navigationBarTitleDisplayMode(.inline)
        }
        .tint(.primary)
        .interactiveDismissDisabled()
    }

    private func toggleCamera() {
        controls.interact(now: now)
        withAnimation(Theme.animation(reduceMotion: reduceMotion)) {
            camera.toggle()
        }
    }

    private func toggleRecording() {
        if live.active {
            live.finishRecording()
        } else {
            requestStart(video: false)
        }
    }

    private func requestStart(video: Bool) {
        guard !live.active, !preparingMovie else { return }
        if video && !camera.canRecordVideo {
            movieStartError = .unavailable
            return
        }
        if movieURL != nil {
            nextWithVideo = video
            confirmReplacement = true
        } else {
            startSession(video: video)
        }
    }

    private func startSession(video: Bool) {
        guard !live.active, !preparingMovie else { return }
        if video && !camera.canRecordVideo {
            movieStartError = .unavailable
            return
        }
        do {
            movie = video ? try CaptionMovie() : nil
        } catch {
            movieStartError = (error as? MovieProgress.Issue) ?? .writer
            return
        }
        if let movieURL { try? FileManager.default.removeItem(at: movieURL) }
        movieURL = nil
        movieIssue = nil
        live.start(model: model, movie: movie) {}
    }

    private func finishMovie() {
        guard let movie else { return }
        self.movie = nil
        preparingMovie = true
        if scenePhase == .active { sheet = .history }
        movie.finish { result in
            Task { @MainActor in
                movieURL = result.url
                movieIssue = movieIssue ?? result.issue
                preparingMovie = false
            }
        }
    }

    private func stopRecording(message: String = "") {
        controls.setLive(false, now: now)
        live.stop(message: message)
        finishMovie()
    }

    private func openAppSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }
}

#Preview("Hazır Durum — Kamera Modu") {
    HomeView()
}

struct RecordingStatusRow: View {
    let engine: LiveCaptions.Engine
    let filming: Bool
    let controlsVisible: Bool

    var body: some View {
        HStack(spacing: Theme.sm) {
            if filming {
                Label("Kayıt", systemImage: "record.circle.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.white, .red)
                    .padding(Theme.sm).background(.red, in: Capsule())
            }
            Spacer(minLength: 0)
            if controlsVisible {
                OverlayStatusBadge(text: engine.rawValue)
                    .accessibilityLabel("Altyazı motoru, \(engine.rawValue)")
                    .accessibilityIdentifier("caption-engine")
            }
        }
        .allowsHitTesting(false)
    }
}

private struct ZoomIndicator: View {
    let factor: CGFloat

    var body: some View {
        Text("\(Double(factor), format: .number.precision(.fractionLength(1)))×")
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.black.opacity(0.68), in: Capsule())
            .allowsHitTesting(false)
            .accessibilityLabel("Kamera yakınlaştırma oranı")
    }
}
