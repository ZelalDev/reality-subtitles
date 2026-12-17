import Combine
import SwiftUI

nonisolated struct CaptionAppearance: Equatable {
    static let opacityRange = 0.0...1.0
    var mode: CaptionPresentation.Mode
    var size: Double
    var opacity: Double
    var keepsControlsVisible: Bool

    init(mode: CaptionPresentation.Mode = .naturalFlow,
         size: Double = Double(Theme.defaultCaptionSize),
         opacity: Double = Theme.defaultCaptionOpacity,
         keepsControlsVisible: Bool = false) {
        let range = Double(Theme.captionSizeRange.lowerBound)...Double(Theme.captionSizeRange.upperBound)
        self.mode = mode
        self.size = size.isFinite ? min(max(size, range.lowerBound), range.upperBound) : Double(Theme.defaultCaptionSize)
        self.opacity = opacity.isFinite ? min(max(opacity, 0), 1) : Theme.defaultCaptionOpacity
        self.keepsControlsVisible = keepsControlsVisible
    }

    mutating func resetCaptions() {
        self = CaptionAppearance(keepsControlsVisible: keepsControlsVisible)
    }
}

@MainActor
final class CaptionAppearanceStorage: ObservableObject {
    private enum Key {
        static let mode = "realitySubtitles.captionMode"
        static let size = "realitySubtitles.captionSize"
        static let opacity = "realitySubtitles.captionOpacity"
        static let keepsControlsVisible = "realitySubtitles.keepsControlsVisible"
    }

    private let store: UserDefaults

    @Published var value: CaptionAppearance {
        didSet {
            if value.mode != oldValue.mode { store.set(value.mode.rawValue, forKey: Key.mode) }
            if value.size != oldValue.size { store.set(value.size, forKey: Key.size) }
            if value.opacity != oldValue.opacity { store.set(value.opacity, forKey: Key.opacity) }
            if value.keepsControlsVisible != oldValue.keepsControlsVisible {
                store.set(value.keepsControlsVisible, forKey: Key.keepsControlsVisible)
            }
        }
    }

    init(store: UserDefaults = .standard) {
        self.store = store
        let defaults = CaptionAppearance()
        value = CaptionAppearance(
            mode: store.string(forKey: Key.mode).flatMap(CaptionPresentation.Mode.init(rawValue:)) ?? defaults.mode,
            size: store.object(forKey: Key.size) as? Double ?? defaults.size,
            opacity: store.object(forKey: Key.opacity) as? Double ?? defaults.opacity,
            keepsControlsVisible: store.bool(forKey: Key.keepsControlsVisible)
        )
    }
}

struct AppearanceSheet: View {
    @AppStorage("realitySubtitles.soundDirection") private var soundDirection = false
    @AppStorage("realitySubtitles.speakerFocus") private var speakerFocus = true
    @Binding var appearance: CaptionAppearance
    @ObservedObject var captions: CaptionPresentationDriver
    var directionAvailable: Bool? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            Form {
                Section("Önizleme") {
                    PureRealityCaptionText(text: captions.text.isEmpty ? "Dünyayı altyazılı izle." : captions.text,
                                           fontSize: appearance.size, backingOpacity: appearance.opacity)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.sm)
                        .listRowBackground(Theme.overlaySurface)
                }
                if dynamicTypeSize.isAccessibilitySize {
                    modePicker.pickerStyle(.inline)
                } else {
                    modePicker.pickerStyle(.menu)
                }
                VStack(alignment: .leading, spacing: Theme.sm) {
                    Text("Yazı boyutu · \(Int(appearance.size)) pt")
                    Slider(value: $appearance.size, in: Double(Theme.captionSizeRange.lowerBound)...Double(Theme.captionSizeRange.upperBound), step: 1) {
                        Text("Yazı boyutu")
                    }
                    .accessibilityIdentifier("caption-size")
                    .accessibilityValue("\(Int(appearance.size)) punto")
                }
                VStack(alignment: .leading, spacing: Theme.sm) {
                    Text("Altyazı zemini · %\(Int((appearance.opacity * 100).rounded()))")
                    Slider(value: $appearance.opacity, in: CaptionAppearance.opacityRange, step: 0.01) {
                        Text("Altyazı zemini opaklığı")
                    }
                    .accessibilityIdentifier("caption-opacity")
                    .accessibilityValue("Yüzde \(Int((appearance.opacity * 100).rounded()))")
                    if appearance.opacity < Theme.defaultCaptionOpacity {
                        Text("Düşük opaklıkta altyazı açık kamera zeminlerinde zor okunabilir.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Toggle("Kontrolleri sürekli göster", isOn: $appearance.keepsControlsVisible)
                Section {
                    Toggle("Akıllı konuşmacı takibi", isOn: $speakerFocus)
                        .accessibilityIdentifier("speaker-focus")
                } footer: {
                    Text("Birden fazla yüz varsa ses ve dudak hareketine göre odak seçilir. Ses yönü açıksa stereo bilgisi de kullanılır. Bir yüze dokunarak odağı kilitleyebilirsin. Sesler birbirinden ayrılmaz.")
                }
                Section {
                    Toggle("Ses yönü", isOn: $soundDirection)
                        .accessibilityIdentifier("sound-direction")
                    if let directionAvailable {
                        Label(directionAvailable ? "Stereo mikrofon etkin" : "Bu oturumda stereo giriş kullanılamıyor",
                              systemImage: directionAvailable ? "waveform" : "mic.slash")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Deneysel. Telefonu dik tut. Dahili stereo mikrofonda ses bir tarafta daha güçlüyse o tarafta bir ok görünür. Kesin konumu göstermez. Değişiklik sonraki oturumda uygulanır.")
                }
                Button("Sıfırla") { appearance.resetCaptions(); speakerFocus = true; soundDirection = false }
            }
            .navigationTitle("Görünüm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kapat") { dismiss() }
                }
            }
        }
        .tint(.primary)
    }

    private var modePicker: some View {
        Picker("Altyazı akışı", selection: $appearance.mode) {
            Text("Natural Flow").tag(CaptionPresentation.Mode.naturalFlow)
            Text("Rolling Text").tag(CaptionPresentation.Mode.rollingText)
        }
        .accessibilityIdentifier("caption-mode")
    }
}
