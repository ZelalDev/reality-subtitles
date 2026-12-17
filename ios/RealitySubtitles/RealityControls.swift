import SwiftUI

/// View-only protection for the camera chrome. Never affects captured frames or captions.
struct CameraPresentationShade: View {
    let isReady: Bool

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(0.10)
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(0.45), .clear],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: min(160, geometry.size.height * 0.38))
                    Spacer(minLength: 0)
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.48), location: 0),
                        .init(color: .black.opacity(0.32), location: 0.65),
                        .init(color: .clear, location: 1)
                    ], startPoint: .bottom, endPoint: .top)
                    .frame(height: min(190, geometry.size.height * 0.45))
                }
            }
        }
        .opacity(isReady ? 1 : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct RealityControls: View {
    static let stopSize = Theme.touch + Theme.sm

    let isActive: Bool
    let cameraEnabled: Bool
    let areVisible: Bool
    let toggleCamera: () -> Void
    let toggleRecording: () -> Void
    var openAppearance: (() -> Void)? = nil
    var openHistory: (() -> Void)? = nil
    var hasStoppedHistory = false
    var startMovie: (() -> Void)? = nil
    var animatesVisibility = true

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .body) private var startLabelSize: CGFloat = 16
    @ScaledMetric(relativeTo: .footnote) private var statusLabelSize: CGFloat = 13
    @AccessibilityFocusState private var focused: Control?
    var onAccessibilityFocus: (Bool) -> Void = { _ in }

    @State private var showingModes = false
    private var canFilm: Bool { cameraEnabled && startMovie != nil }
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Control: Hashable {
        case appearance, camera, stop, history
    }

    var body: some View {
        VStack {
            if !isActive {
                HStack(spacing: Theme.md) {
                    if hasStoppedHistory, let openHistory {
                        icon("square.and.arrow.down", title: "Geçmiş ve dışa aktar",
                             standaloneGlass: true, action: openHistory)
                            .accessibilityFocused($focused, equals: .history)
                    }
                    Spacer()
                    readyControlGroup
                }
                .allowsHitTesting(!showingModes)
                .accessibilityHidden(showingModes)
            }

            Spacer()

            if isActive {
                if areVisible {
                    HStack(spacing: Theme.sm) {
                        appearanceButton
                        cameraButton
                        icon("stop.fill", title: "Durdur", larger: true, action: toggleRecording)
                            .accessibilityFocused($focused, equals: .stop)
                        icon("clock.arrow.circlepath", title: "Geçmiş", action: { openHistory?() })
                            .disabled(openHistory == nil)
                            .accessibilityFocused($focused, equals: .history)
                    }
                    .transition(animatesVisibility && !reduceMotion ? .opacity : .identity)
                }
            } else {
                VStack(spacing: 14) {
                    if showingModes && canFilm {
                        modeMenu
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
                    } else {
                        readyStatus
                    }
                    startButton
                }
            }
        }
        .padding(.horizontal, Theme.md)
        .padding(.top, Theme.lg)
        .padding(.bottom, isActive ? 0 : Theme.xl)
        .animation(isActive && animatesVisibility ? Theme.animation(reduceMotion: reduceMotion, duration: Theme.motionStandard) : nil,
                   value: areVisible)
        .background {
            if showingModes {
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture { showingModes = false }
                    .accessibilityHidden(true)
            }
        }
        .animation(Theme.animation(reduceMotion: reduceMotion), value: showingModes)
        .allowsHitTesting(!isActive || areVisible)
        .accessibilityHidden(isActive && !areVisible)
        .onChange(of: canFilm) { _, available in if !available { showingModes = false } }
        .onChange(of: isActive) { _, active in if active { showingModes = false } }
        .onChange(of: scenePhase) { _, phase in if phase == .background { showingModes = false } }
        .onChange(of: focused) { _, value in onAccessibilityFocus(value != nil) }
        .onDisappear { onAccessibilityFocus(false) }
    }

    private var readyStatus: some View {
        let pulses = scenePhase == .active && !reduceMotion
        return HStack(spacing: Theme.sm) {
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !pulses)) { context in
                let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2)
                let opacity = pulses ? 0.25 + 0.75 * (1 + cos(phase * .pi)) / 2 : 1
                Circle()
                    .fill(.white)
                    .frame(width: 6, height: 6)
                    .opacity(opacity)
            }
            .frame(width: 6, height: 6)
            .accessibilityHidden(true)
            Text("Mikrofon kapalı")
                .font(.system(size: statusLabelSize, weight: .medium))
                .foregroundStyle(Theme.glassInk.opacity(contrast == .increased ? 1 : 0.85))
        }
        .padding(.horizontal, Theme.sm)
        .padding(.vertical, Theme.xs)
        .background {
            // Normal mode is intentionally unboxed; preserve legibility for accessibility.
            if reduceTransparency || contrast == .increased {
                Capsule().fill(Theme.obsidian)
            }
        }
        .shadow(color: .black.opacity(0.7), radius: 2, y: 1)
        .allowsHitTesting(false)
    }

    private var startButton: some View {
        Button {
            if canFilm { showingModes.toggle() }
            else { toggleRecording() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "mic")
                    .font(.system(size: startLabelSize + 2, weight: .medium))
                    .accessibilityHidden(true)
                Text("Başlat")
                    .font(.system(size: startLabelSize, weight: .semibold))
            }
            .foregroundStyle(Theme.obsidian)
            .padding(.horizontal, Theme.lg)
            .padding(.vertical, Theme.sm)
            .frame(minWidth: 132, minHeight: 54)
            .background(Theme.actionSurface, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.55), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.25), radius: 12, y: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Başlat")
        .accessibilityIdentifier(canFilm ? "capture-options" : "caption-start")
        .accessibilityHint(canFilm ? "Altyazı veya video seçimini açar." : "Canlı altyazıyı başlatır.")
    }

    private var readyControlGroup: some View {
        HStack(spacing: 0) {
            cameraButton
            Rectangle()
                .fill(Theme.glassInk.opacity(contrast == .increased ? 0.6 : 0.18))
                .frame(width: 0.75, height: 22)
                .accessibilityHidden(true)
            appearanceButton
        }
        .padding(.horizontal, Theme.xs)
        .background { glassSurface(Capsule()) }
    }

    private func glassSurface<S: InsettableShape>(_ shape: S) -> some View {
        ZStack {
            if reduceTransparency {
                shape.fill(Theme.overlaySurface)
            } else {
                shape.fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
                shape.fill(Theme.glassTint.opacity(0.50))
            }
        }
        .overlay {
            shape.strokeBorder(Theme.glassInk.opacity(contrast == .increased ? 0.6 : 0.18), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(0.16), radius: 6, y: 3)
        .allowsHitTesting(false)
    }

    private var modeMenu: some View {
        VStack(spacing: 0) {
            modeOption("Canlı altyazı", icon: "captions.bubble", action: toggleRecording)
                .accessibilityHint("Video kaydetmeden konuşmayı yazıya dönüştürür.")
            Divider().overlay(Color.black.opacity(0.08)).padding(.horizontal, 12)
            modeOption("Video kaydı", icon: "video") { startMovie?() }
                .accessibilityHint("Sesli ve altyazılı video kaydeder.")
        }
        .padding(5)
        .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 208)
        .background(.white, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { showingModes = false }
    }

    private func modeOption(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            showingModes = false
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                Text(title).fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.obsidian)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var appearanceButton: some View {
        icon("textformat.size", title: "Görünüm", action: { openAppearance?() })
            .disabled(openAppearance == nil)
            .accessibilityFocused($focused, equals: .appearance)
    }

    private var cameraButton: some View {
        icon(cameraEnabled ? "video" : "video.slash",
             title: "Kamera", label: cameraEnabled ? "Kamerayı kapat" : "Kamerayı aç",
             action: toggleCamera)
            .accessibilityFocused($focused, equals: .camera)
    }

    private func icon(_ symbol: String, title: String, label: String? = nil,
                      larger: Bool = false, standaloneGlass: Bool = false,
                      action: @escaping () -> Void) -> some View {
        let diameter = larger ? Self.stopSize : Theme.touch
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: larger ? 18 : 19, weight: .medium))
                .foregroundStyle(larger ? Theme.obsidian : Theme.glassInk)
                .frame(width: diameter, height: diameter)
                .background {
                    if larger {
                        Circle().fill(Theme.actionSurface)
                            .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                    } else if isActive || standaloneGlass {
                        glassSurface(Circle())
                    }
                }
                .frame(height: isActive ? Self.stopSize : Theme.touch)
                .frame(maxWidth: isActive ? 72 : nil)
                .contentShape(Rectangle())
                .padding(.bottom, isActive ? Theme.lg : 0)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label ?? title)
    }
}
