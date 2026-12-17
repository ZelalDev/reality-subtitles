import SwiftUI

private struct ScaledPureRealityFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight

    init(style: PureRealityTextStyle) {
        _size = ScaledMetric(wrappedValue: style.baseSize, relativeTo: style.relativeTo)
        self.weight = style.weight
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight))
    }
}

extension View {
    func pureRealityFont(_ style: PureRealityTextStyle) -> some View {
        modifier(ScaledPureRealityFont(style: style))
    }
}

struct PureRealityCaptionText: View {
    let text: String
    var fontSize: CGFloat = Theme.defaultCaptionSize
    var backingOpacity: Double = Theme.defaultCaptionOpacity
    var lineLimit: Int? = nil

    var body: some View {
        Text(text)
            .pureRealityFont(.caption(size: min(max(fontSize, Theme.captionSizeRange.lowerBound), Theme.captionSizeRange.upperBound)))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .lineLimit(lineLimit)
            .fixedSize(horizontal: false, vertical: true)
            .padding(Theme.captionPadding)
            .background(
                Theme.captionBacking(opacity: backingOpacity),
                in: RoundedRectangle(cornerRadius: Theme.captionCornerRadius)
            )
    }
}

struct OverlayIconButton: View {
    let systemImage: String
    let accessibilityLabel: String
    var isActive: Bool = false
    var minimumSize: CGFloat = Theme.touch
    var scalesSymbol = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            symbol
                .foregroundStyle(isActive ? Theme.obsidian : Theme.primaryLight)
                .padding(Theme.sm)
                .frame(minWidth: minimumSize, minHeight: minimumSize)
                .background(
                    isActive ? Theme.primaryLight : Theme.overlaySurface.opacity(0.92),
                    in: Circle()
                )
                .overlay(
                    Circle()
                        .strokeBorder(Theme.primaryLight.opacity(isActive ? 0 : 0.18), lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
    @ViewBuilder
    private var symbol: some View {
        if scalesSymbol {
            Image(systemName: systemImage).pureRealityFont(.controlLabel)
        } else {
            Image(systemName: systemImage)
                .font(.system(size: PureRealityTextStyle.controlLabel.baseSize, weight: .medium))
        }
    }
}

struct OverlayCapsuleButton: View {
    enum Role {
        case primary
        case secondary
        case stop
    }

    let title: String
    let systemImage: String
    var role: Role = .primary
    let action: () -> Void

    private var foregroundColor: Color {
        role == .primary ? Theme.obsidian : Theme.primaryLight
    }

    private var iconColor: Color {
        switch role {
        case .primary: Theme.obsidian
        case .secondary: Theme.primaryLight
        case .stop: Theme.destructive
        }
    }

    private var backgroundColor: Color {
        role == .primary ? Theme.primaryLight : Theme.overlaySurface.opacity(0.94)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.sm) {
                Image(systemName: systemImage)
                    .foregroundStyle(iconColor)
                    .accessibilityHidden(true)
                Text(title)
                    .foregroundStyle(foregroundColor)
            }
            .pureRealityFont(.controlLabel)
            .padding(.horizontal, Theme.lg)
            .frame(minWidth: Theme.touch, minHeight: Theme.touch)
            .background(backgroundColor, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        role == .primary ? Color.clear : Theme.primaryLight.opacity(0.22),
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct OverlayStatusBadge: View {
    let text: String
    var systemImage: String? = nil
    var isWarning: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .foregroundStyle(isWarning ? Theme.warning : Theme.secondaryLight)
                    .accessibilityHidden(true)
            }
            Text(text)
                .foregroundStyle(Theme.primaryLight)
        }
        .pureRealityFont(.secondaryStatus)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.obsidian.opacity(0.86), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(
                    (isWarning ? Theme.warning : Theme.primaryLight).opacity(isWarning ? 0.45 : 0.16),
                    lineWidth: 1
                )
        )
        .accessibilityElement(children: .combine)
    }
}

struct LiveAudioWaveIndicator: View {
    let isCapturing: Bool
    var measuredLevel: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clampedLevel: Double {
        min(max(measuredLevel ?? 0, 0), 1)
    }

    var body: some View {
        if isCapturing {
            Image(systemName: "waveform")
                .pureRealityFont(.controlLabel)
                .foregroundStyle(Theme.primaryLight)
                .scaleEffect(reduceMotion ? 1.0 : 1.0 + clampedLevel * 0.18)
                .opacity(reduceMotion ? 0.85 : 0.72 + clampedLevel * 0.28)
                .padding(Theme.sm)
                .background(Theme.obsidian.opacity(0.75), in: Circle())
                .animation(Theme.animation(reduceMotion: reduceMotion, duration: Theme.motionStandard), value: clampedLevel)
                .accessibilityLabel("Mikrofon aktif")
        }
    }
}

#if DEBUG
struct PureRealityComponentPreview: View {
    var cameraSymbol: String? = nil

    var body: some View {
        VStack(spacing: Theme.md) {
            if cameraSymbol == nil {
                Text("Pure Reality")
                    .pureRealityFont(.heading)
                Text("Görünüm")
                    .pureRealityFont(.sheetHeading)
                PureRealityCaptionText(text: "Kamera kapalı")
                    .padding(Theme.md)
                    .frame(maxWidth: .infinity)
                    .background(Theme.obsidian)
            }
            OverlayStatusBadge(text: "Mikrofon kapalı", systemImage: "mic.slash")
            PureRealityCaptionText(text: "İstanbul vapuru saat üçte kalkacak.")
            PureRealityCaptionText(
                text: "Öğretmen, öğrencilerin sorularını yanıtladıktan sonra İstanbul vapurunun yağmurlu havalarda hangi iskeleden kalktığını açıkladı."
            )
            HStack(spacing: Theme.md) {
                OverlayIconButton(systemImage: "video.fill", accessibilityLabel: "Kamerayı kapat", isActive: true) {}
                OverlayIconButton(systemImage: "textformat.size", accessibilityLabel: "Görünüm") {}
                    .disabled(true)
            }
            OverlayCapsuleButton(title: "Başlat", systemImage: "mic.fill") {}
            OverlayCapsuleButton(title: "Durdur", systemImage: "stop.fill", role: .stop) {}
                .disabled(true)
            LiveAudioWaveIndicator(isCapturing: true)
        }
        .foregroundStyle(cameraSymbol == nil ? Color.primary : Theme.primaryLight)
        .padding(Theme.lg)
        .frame(maxWidth: .infinity, minHeight: 874, alignment: .top)
        .background {
            if let cameraSymbol {
                ZStack {
                    Theme.obsidian
                    Image(systemName: cameraSymbol)
                        .resizable()
                        .scaledToFill()
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Theme.primaryLight)
                }
                .accessibilityHidden(true)
                .clipped()
                .ignoresSafeArea()
            } else {
                Theme.background.ignoresSafeArea()
            }
        }
    }
}

#Preview("Kamera — Parlak ve koyu alanlar") {
    PureRealityComponentPreview(cameraSymbol: "circle.lefthalf.filled")
}

#Preview("Kamera — Karmaşık zemin") {
    PureRealityComponentPreview(cameraSymbol: "building.2.crop.circle.fill")
        .environment(\.colorScheme, .dark)
}

#Preview("Kamera kapalı — Açık sistem görünümü") {
    PureRealityComponentPreview()
        .environment(\.colorScheme, .light)
}

#Preview("Kamera kapalı — Koyu, en büyük erişilebilirlik boyutu") {
    ScrollView {
        PureRealityComponentPreview()
    }
    .environment(\.colorScheme, .dark)
    .environment(\.dynamicTypeSize, .accessibility5)
}
#endif
