import SwiftUI

enum PureRealityTextStyle: Sendable {
    case heading
    case sheetHeading
    case controlLabel
    case secondaryStatus
    case caption(size: CGFloat = Theme.defaultCaptionSize)

    var baseSize: CGFloat {
        switch self {
        case .heading: 28
        case .sheetHeading: 20
        case .controlLabel: 17
        case .secondaryStatus: 13
        case .caption(let size): size
        }
    }

    var weight: Font.Weight {
        switch self {
        case .heading, .sheetHeading: .semibold
        case .controlLabel, .caption: .medium
        case .secondaryStatus: .regular
        }
    }

    var relativeTo: Font.TextStyle {
        switch self {
        case .heading: .title
        case .sheetHeading: .title3
        case .controlLabel: .body
        case .secondaryStatus: .footnote
        case .caption: .title2
        }
    }
}

enum Theme {
    // Spacing & Geometry
    static let xs: CGFloat = 4, sm: CGFloat = 8, md: CGFloat = 16, lg: CGFloat = 24, xl: CGFloat = 32
    static let radius: CGFloat = 20
    static let touch: CGFloat = 44
    static let captionCornerRadius: CGFloat = 5
    static let captionPadding = EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)

    // Pure Reality Palette
    static let obsidian = Color(red: 0x10 / 255.0, green: 0x10 / 255.0, blue: 0x10 / 255.0)
    static let overlaySurface = Color(red: 0x29 / 255.0, green: 0x29 / 255.0, blue: 0x29 / 255.0)
    static let secondaryLight = Color(red: 0xB8 / 255.0, green: 0xB8 / 255.0, blue: 0xB8 / 255.0)
    static let primaryLight = Color(red: 0xF5 / 255.0, green: 0xF5 / 255.0, blue: 0xF5 / 255.0)
    static let glassTint = Color(red: 20 / 255.0, green: 20 / 255.0, blue: 22 / 255.0)
    static let glassInk = Color(red: 245 / 255.0, green: 245 / 255.0, blue: 247 / 255.0)
    static let actionSurface = Color(red: 242 / 255.0, green: 242 / 255.0, blue: 247 / 255.0)
    static let warning = Color(uiColor: .systemOrange)
    static let destructive = Color(uiColor: .systemRed)

    // Caption Defaults
    nonisolated static let defaultCaptionSize: CGFloat = 23
    nonisolated static let captionSizeRange: ClosedRange<CGFloat> = 16...32
    nonisolated static let defaultCaptionOpacity: Double = 0.75

    static func captionBacking(opacity: Double = defaultCaptionOpacity) -> Color {
        Color.black.opacity(min(max(opacity, 0), 1))
    }

    // Motion (150–250 ms, restrained; Reduce Motion respected)
    static let motionFast: Double = 0.15
    static let motionStandard: Double = 0.20
    static let motionMax: Double = 0.25

    static func animation(reduceMotion: Bool, duration: Double = motionFast) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: duration)
    }

    // Legacy & System-Adaptive Aliases (preserved for existing views until Phase 2)
    static let accent = primaryLight
    static let ink = Color.primary, muted = Color.secondary
    static let cameraInk = primaryLight, cameraBase = obsidian
    static let historyInk = primaryLight.opacity(0.82)
    static let background = Color(uiColor: .systemBackground)
    static let surface = Color(uiColor: .secondarySystemBackground)
    static let scrim = Gradient(colors: [Color.black.opacity(0.45), .clear, Color.black.opacity(0.45)])
    static let heading = Font.headline, body = Font.body, caption = Font.caption
    static let label = Font.subheadline.weight(.semibold), detail = Font.subheadline, note = Font.footnote
    static let title = Font.title2, strongTitle = Font.title2.weight(.semibold)
    static let liveCaption = Font.title.weight(.semibold)
    static let symbol = Font.title.weight(.medium)
}
