import SwiftUI

enum Theme {
    static let xs: CGFloat = 4, sm: CGFloat = 8, md: CGFloat = 16, lg: CGFloat = 24, xl: CGFloat = 32
    static let radius: CGFloat = 20
    static let touch: CGFloat = 44
    static let accent = Color.purple
    static let ink = Color.primary, muted = Color.secondary
    static let cameraInk = Color.white, cameraBase = Color.black
    static let historyInk = cameraInk.opacity(0.82)
    static let background = Color(uiColor: .systemBackground)
    static let surface = Color(uiColor: .secondarySystemBackground)
    static let scrim = Gradient(colors: [cameraBase.opacity(0.65), .clear, cameraBase.opacity(0.65)])
    static let heading = Font.headline, body = Font.body, caption = Font.caption
    static let label = Font.subheadline.weight(.semibold), detail = Font.subheadline, note = Font.footnote
    static let title = Font.title2, strongTitle = Font.title2.weight(.semibold)
    static let liveCaption = Font.title.weight(.semibold)
    static let symbol = Font.title.weight(.medium)
}
