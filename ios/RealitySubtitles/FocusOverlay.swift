import SwiftUI

private struct FocusCorners: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let arm = min(22, min(rect.width, rect.height) * 0.23)
        let radius = min(10, arm * 0.55)
        for x in [rect.minX, rect.maxX] {
            for y in [rect.minY, rect.maxY] {
                let dx: CGFloat = x == rect.minX ? 1 : -1
                let dy: CGFloat = y == rect.minY ? 1 : -1
                p.move(to: CGPoint(x: x + dx*arm, y: y))
                p.addLine(to: CGPoint(x: x + dx*radius, y: y))
                p.addQuadCurve(to: CGPoint(x: x, y: y + dy*radius), control: CGPoint(x: x, y: y))
                p.addLine(to: CGPoint(x: x, y: y + dy*arm))
            }
        }
        return p
    }
}

struct FocusOverlay: View {
    let focus: SpeakerFocus
    let toggle: (Int) -> Void
    let text: String
    let recording: Bool
    let appearance: CaptionAppearance
    let silence: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let safe = CGRect(origin: .zero, size: geo.size)
            let insets = geo.safeAreaInsets
            let full = CGRect(x: -insets.leading, y: -insets.top,
                              width: geo.size.width + insets.leading + insets.trailing,
                              height: geo.size.height + insets.top + insets.bottom)
            let visible = focus.faces.compactMap { face -> (id: Int, rect: CGRect, moving: Bool)? in
                let box = SpeakerFocus.project(face.box, image: focus.size, preview: full)
                let rect = box.intersection(safe.insetBy(dx: 6, dy: 6))
                guard rect.width >= 36, rect.height >= 36, safe.contains(CGPoint(x: box.midX, y: box.midY)) else { return nil }
                return (face.id, rect, face.motion.hasMovement)
            }
            let anchor = visible.first { $0.id == focus.target }?.rect
            ForEach(visible, id: \.id) { face in
                let locked = focus.locked == face.id
                let selected = focus.automatic == face.id
                let tint = selected || face.moving ? Color(red: 0.24, green: 1, blue: 0.83) : Color.white
                Button { toggle(face.id) } label: {
                    FocusCorners()
                        .stroke(tint, style: StrokeStyle(lineWidth: selected ? 3 : locked || face.moving ? 2.2 : 1.5, lineCap: .round))
                        .shadow(color: .black.opacity(0.55), radius: 1.5)
                        .frame(width: face.rect.width, height: face.rect.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .position(x: face.rect.midX, y: face.rect.midY)
                .accessibilityLabel(locked ? "Odak kilidini kaldır" : selected ? "Otomatik seçilen yüze kilitle" : "Bu yüze odaklan")
                .accessibilityHint("Altyazının konumunu belirler. Sesi ayırmaz.")
                .animation(Theme.animation(reduceMotion: reduceMotion), value: face.rect)
                .animation(Theme.animation(reduceMotion: reduceMotion), value: face.moving)
                if locked || face.id == focus.target {
                    Button { toggle(face.id) } label: {
                        Image(systemName: locked ? "lock.fill" : selected ? "waveform" : "lock.open")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(tint)
                            .frame(width: 33, height: 33)
                            .background(.black.opacity(0.68), in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .position(x: min(safe.maxX - 22, face.rect.maxX + 6), y: max(22, face.rect.minY - 6))
                    .accessibilityHidden(true)
                    .animation(Theme.animation(reduceMotion: reduceMotion), value: face.rect)
                }
            }
            CaptionOverlay(text: text, isRecording: recording, fontSize: appearance.size,
                           backingOpacity: appearance.opacity, showsSilenceWave: silence,
                           face: anchor, viewport: safe)
        }
    }
}
