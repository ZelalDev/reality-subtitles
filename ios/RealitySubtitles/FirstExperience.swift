import AVFoundation
import SwiftUI
import WhisperKit

enum FirstExperienceStage: String {
    case welcome, permissions, preparation, ready

    static let key = "realitySubtitles.firstExperienceStage"

    static func initial(store: UserDefaults, hasExistingCacheOrPermission: Bool) -> Self {
        if let saved = store.string(forKey: key).flatMap(Self.init(rawValue:)) { return saved }
        let existingPreferences = ["selectedWhisperModel", "realitySubtitles.cameraEnabled",
                                   "realitySubtitles.captionMode", "realitySubtitles.captionSize",
                                   "realitySubtitles.captionOpacity", "realitySubtitles.keepsControlsVisible"]
        return hasExistingCacheOrPermission || existingPreferences.contains { store.object(forKey: $0) != nil }
            ? .ready : .welcome
    }
}

struct FirstExperience: View {
    @StateObject private var live = LiveCaptions()
    @AppStorage("selectedWhisperModel") private var model = WhisperModel.liveDefault
    @AppStorage(FirstExperienceStage.key) private var savedStage: FirstExperienceStage = .welcome
    @AppStorage("realitySubtitles.cameraEnabled") private var cameraEnabled = true
    @State private var stage: FirstExperienceStage
    #if DEBUG
    @State private var replaysOnboarding: Bool
    #endif
    @State private var attempt = 0
    @State private var permissionTask: Task<Void, Never>?
    @State private var microphoneDenied = false
    @State private var preparation = WhisperModel.Preparation.modelMissing
    @State private var failure: String?
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {
        #if DEBUG
        let replay = ProcessInfo.processInfo.arguments.contains("-replay-onboarding")
        _replaysOnboarding = State(initialValue: replay)
        _stage = State(initialValue: replay ? .welcome : Self.initialStage())
        #else
        _stage = State(initialValue: Self.initialStage())
        #endif
    }

    private static func initialStage() -> FirstExperienceStage {
        let store = UserDefaults.standard
        let selected = store.string(forKey: "selectedWhisperModel").flatMap(WhisperModel.init(rawValue:)) ?? .liveDefault
        return FirstExperienceStage.initial(
            store: store,
            hasExistingCacheOrPermission: WhisperModel.hasModel(at: selected.cachedModel())
                || AVAudioApplication.shared.recordPermission != .undetermined
                || AVCaptureDevice.authorizationStatus(for: .video) != .notDetermined
        )
    }

    var body: some View {
        Group {
            if stage == .ready {
                HomeView(live: live)
            } else {
                GeometryReader { geometry in
                    ScrollView {
                        Group {
                            switch stage {
                            case .welcome: welcome
                            case .permissions: permissions
                            case .preparation: preparationContent
                            case .ready: EmptyView()
                            }
                        }
                        .frame(maxWidth: 460)
                        .padding(.horizontal, Theme.lg)
                        .padding(.vertical, Theme.lg)
                        .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                    }
                }
                .background(Theme.obsidian.ignoresSafeArea())
                .foregroundStyle(Theme.primaryLight)
                .tint(Theme.primaryLight)
                .preferredColorScheme(.dark)
            }
        }
        .onAppear {
            #if DEBUG
            if replaysOnboarding { return }
            #endif
            if savedStage != stage { savedStage = stage }
        }
        .task(id: stage == .preparation ? attempt : nil) {
            guard stage == .preparation else { return }
            #if DEBUG
            if replaysOnboarding { return }
            #endif
            await prepare()
        }
        .onDisappear { permissionTask?.cancel() }
    }

    private var welcome: some View {
        VStack(spacing: Theme.lg) {
            Spacer(minLength: Theme.sm)
            VStack(spacing: Theme.md) {
                Image("FrameMark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 152, height: 152)
                    .accessibilityHidden(true)
                heading("Dünyayı\naltyazılı izle.")
                    .accessibilityLabel("Dünyayı altyazılı izle.")
                Text("Gerçek dünyadaki konuşmalar, gerçek zamanlı altyazılar.")
                    .foregroundStyle(Theme.secondaryLight)
            }
            .multilineTextAlignment(.center)
            Spacer(minLength: Theme.xl)
            VStack(spacing: Theme.md) {
                primaryAction("Başlayalım") { advance(.permissions) }
                Text("Konuşmalar cihazında işlenir.")
                    .pureRealityFont(.secondaryStatus)
                    .foregroundStyle(Theme.secondaryLight)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var permissions: some View {
        VStack(spacing: Theme.lg) {
            Spacer(minLength: Theme.sm)
            heading("Kendi deneyimini oluştur.")
                .multilineTextAlignment(.center)
            VStack(spacing: Theme.md) {
                permissionCard("Mikrofon", requirement: "Gerekli", symbol: "mic.fill",
                               detail: "Konuşmayı altyazıya dönüştürür. Video modunda ses de kaydedilir.")
                permissionCard("Kamera", requirement: "İsteğe bağlı", symbol: "video.fill",
                               detail: "Çevreni gösterir. Konuşmacı odağı için yüz ve dudak hareketleri cihazında işlenir.")
            }
            Spacer(minLength: Theme.lg)
            VStack(spacing: Theme.sm) {
                if microphoneDenied {
                    Text("Mikrofon erişimi kapalı. Devam etmek için Ayarlar’dan erişim verin.")
                        .foregroundStyle(Theme.secondaryLight)
                    Button("Ayarları aç") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .frame(minHeight: Theme.touch)
                }
                primaryAction("Devam et") { requestPermissions() }
                Button("Kamerasız devam et") { requestPermissions(withoutCamera: true) }
                    .frame(minHeight: Theme.touch)
            }
            .multilineTextAlignment(.center)
            .disabled(permissionTask != nil)
        }
    }

    private func permissionCard(_ title: String, requirement: String, symbol: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: Theme.md) {
            Image(systemName: symbol)
                .frame(width: Theme.md + Theme.sm)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.xs) {
                Text(title).font(.headline)
                Text(requirement).pureRealityFont(.secondaryStatus)
                    .foregroundStyle(Theme.secondaryLight)
                Text(detail).foregroundStyle(Theme.secondaryLight)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.md)
        .background(Theme.overlaySurface, in: RoundedRectangle(cornerRadius: Theme.radius))
    }

    private var preparationContent: some View {
        VStack(spacing: Theme.md) {
            if let failure {
                heading("Altyazılar hazırlanamadı")
                Text(failure).foregroundStyle(Theme.secondaryLight)
                primaryAction("Tekrar dene") {
                    self.failure = nil
                    attempt += 1
                }
            } else {
                Group {
                    if reduceMotion {
                        Image(systemName: "hourglass").font(.title2)
                    } else {
                        ProgressView().scaleEffect(1.7)
                    }
                }
                .frame(width: 60, height: 60)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Altyazı hazırlığı sürüyor")

                heading("Altyazılar hazırlanıyor…")
                Text("Konuşmaları altyazıya dönüştüren dosyaları hazırlıyoruz.")
                    .foregroundStyle(Theme.secondaryLight)
                #if DEBUG
                if replaysOnboarding {
                    Text("Görsel önizleme. İzinler ve indirmeler çalıştırılmaz.")
                        .pureRealityFont(.secondaryStatus)
                        .foregroundStyle(Theme.secondaryLight)
                    Button("Önizlemeyi kapat") {
                        replaysOnboarding = false
                        stage = Self.initialStage()
                    }
                    .frame(minHeight: Theme.touch)
                } else {
                    preparationStatus
                }
                #else
                preparationStatus
                #endif
            }
        }
        .multilineTextAlignment(.center)
    }

    private var preparationStatus: some View {
        Group {
            switch preparation {
            case .modelMissing, .downloading: Text("İlk indirme için internet bağlantısı gerekir.")
            case .modelAvailable: Text("Altyazı modeli indirildi.")
            case .tokenizerMissing: Text("Dil dosyaları hazırlanıyor. İnternet bağlantısı gerekebilir.")
            case .loading: Text("Altyazı modeli açılıyor.")
            }
        }
        .pureRealityFont(.secondaryStatus)
        .foregroundStyle(Theme.secondaryLight)
    }

    private func primaryAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .pureRealityFont(.controlLabel)
                .foregroundStyle(Theme.obsidian)
                .padding(.horizontal, Theme.md)
                .padding(.vertical, Theme.sm)
                .frame(maxWidth: .infinity, minHeight: Theme.touch + Theme.sm)
                .background(Theme.primaryLight, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func heading(_ text: String) -> some View {
        Text(text).pureRealityFont(.heading).accessibilityAddTraits(.isHeader)
    }

    private func advance(_ next: FirstExperienceStage) {
        #if DEBUG
        if replaysOnboarding {
            stage = next
            return
        }
        #endif
        savedStage = next
        stage = next
    }

    private func requestPermissions(withoutCamera: Bool = false) {
        #if DEBUG
        if replaysOnboarding {
            advance(.preparation)
            return
        }
        #endif
        guard permissionTask == nil else { return }
        if withoutCamera { cameraEnabled = false }
        permissionTask = Task {
            defer { permissionTask = nil }
            let permission = AVAudioApplication.shared.recordPermission
            let allowed: Bool
            if permission == .undetermined {
                allowed = await AVAudioApplication.requestRecordPermission()
            } else {
                allowed = permission == .granted
            }
            guard !Task.isCancelled else { return }
            microphoneDenied = !allowed
            guard allowed else { return }
            if cameraEnabled, AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
            }
            guard !Task.isCancelled else { return }
            advance(.preparation)
        }
    }

    private func prepare() async {
        guard failure == nil else { return }
        do {
            try await live.prepareModel(model) { update in
                guard !Task.isCancelled else { return }
                await MainActor.run { preparation = update }
            }
            try Task.checkCancellation()
            advance(.ready)
        } catch {
            guard !Task.isCancelled else { return }
            if let urlError = error as? URLError, urlError.code == .cancelled {
                failure = "Hazırlık kesintiye uğradı. Tekrar deneyin."
            } else if preparation == .downloading || preparation == .tokenizerMissing {
                failure = "Gerekli dosyalar hazırlanamadı. İnternet bağlantınızı kontrol edip tekrar deneyin."
            } else {
                failure = "Altyazı dosyaları açılamadı. Tekrar deneyin."
            }
        }
    }
}
