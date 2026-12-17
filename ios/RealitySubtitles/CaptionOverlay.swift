import Combine
import UIKit
import SwiftUI

@MainActor
final class CaptionPresentationDriver: ObservableObject {
    @Published private(set) var text = ""
    private var presentation: LiveCaptionFlow
    private var timer: Task<Void, Never>?
    init(mode: CaptionPresentation.Mode = .naturalFlow) {
        presentation = LiveCaptionFlow(mode: mode)
    }

    func receive(_ event: CaptionEvent) {
        let deadline = presentation.deadline
        presentation.receive(event, now: ProcessInfo.processInfo.systemUptime)
        synchronize(previousDeadline: deadline)
    }

    func resize(width: CGFloat, size: CGFloat) {
        let font = UIFont.systemFont(ofSize: size, weight: .medium)
        let padding = Theme.captionPadding
        let available = width - 2 * Theme.md - padding.leading - padding.trailing - 4
        guard available > 0 else { return }
        presentation.configure { line in
            (line as NSString).size(withAttributes: [.font: font]).width <= available
        }
        synchronize(previousDeadline: presentation.deadline)
    }

    func setMode(_ mode: CaptionPresentation.Mode) {
        let deadline = presentation.deadline
        presentation.setMode(mode, now: ProcessInfo.processInfo.systemUptime)
        synchronize(previousDeadline: deadline)
    }

    private func synchronize(previousDeadline: TimeInterval?) {
        let nextText = presentation.text
        if text != nextText { text = nextText }
        guard let deadline = presentation.deadline else {
            timer?.cancel()
            timer = nil
            return
        }
        guard deadline != previousDeadline else { return }
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline - ProcessInfo.processInfo.systemUptime)))
            guard !Task.isCancelled, let self else { return }
            self.presentation.advance(now: max(deadline, ProcessInfo.processInfo.systemUptime))
            self.synchronize(previousDeadline: deadline)
        }
    }

    deinit { timer?.cancel() }
}

struct CaptionOverlay: View {
    let text: String
    let isRecording: Bool
    var fontSize: CGFloat = Theme.defaultCaptionSize
    var backingOpacity: Double = Theme.defaultCaptionOpacity
    var showsSilenceWave = false
    var face: CGRect? = nil
    var viewport: CGRect = .zero

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var controlSize = PureRealityTextStyle.controlLabel.baseSize

    var body: some View {
        let reserved = Theme.lg + Theme.md + max(RealityControls.stopSize, controlSize * 1.3 + 2 * Theme.sm)
        let bounds = CGRect(x: Theme.md, y: Theme.lg, width: max(0, viewport.width - 2 * Theme.md),
                            height: max(0, viewport.height - reserved - Theme.lg))
        let anchor = face
        ZStack(alignment: .bottom) {
            if isRecording {
                if text.isEmpty {
                    if showsSilenceWave {
                        LiveAudioWaveIndicator(isCapturing: true)
                            .transition(.opacity)
                    }
                } else {
                    PureRealityCaptionText(text: text, fontSize: fontSize, backingOpacity: backingOpacity, lineLimit: 2)
                        .minimumScaleFactor(0.6)
                        .visualEffect { content, proxy in
                            let center = SpeakerFocus.captionCenter(face: anchor, text: proxy.size, bounds: bounds)
                            return content.offset(x: center.x - bounds.midX,
                                                  y: center.y - bounds.maxY + proxy.size.height / 2)
                        }
                        .animation(Theme.animation(reduceMotion: reduceMotion), value: anchor)
                        .accessibilityIdentifier("live-caption")
                        .transition(.opacity)
                }
            }
        }
        .animation(Theme.animation(reduceMotion: reduceMotion || !isRecording), value: text.isEmpty)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.horizontal, Theme.md)
        // Reserve the control row using the type scale, independently of whether the row is present.
        .padding(.bottom, reserved)
        .allowsHitTesting(false)
    }
}


#if DEBUG
private struct CaptionModePreview: View {
    @StateObject private var captions = CaptionPresentationDriver()
    @State private var mode = CaptionPresentation.Mode.naturalFlow
    @State private var index = 0

    private let updates = ["Bugün", "Bugün işlemci", "Bugün işlemci zamanlama algoritmalarını öğreneceğiz."]

    var body: some View {
        ZStack(alignment: .top) {
            Theme.obsidian.ignoresSafeArea()
            CaptionOverlay(text: captions.text, isRecording: true)
            VStack {
                Picker("Simüle tanıma · sunum modu", selection: $mode) {
                    Text("Natural Flow").tag(CaptionPresentation.Mode.naturalFlow)
                    Text("Rolling Text").tag(CaptionPresentation.Mode.rollingText)
                }
                Button("Sonraki tanıma olayı") {
                    let text = updates[index]
                    index += 1
                    captions.receive(.init(session: 1, sequence: index, payload: .recognition(
                        .init(finalized: [], stable: text, provisional: text, resolvedSamples: 0, unrecognizedSamples: 0),
                        audioEnd: index * 16_000)))
                }
                .disabled(index == updates.count)
            }
            .foregroundStyle(Theme.primaryLight)
            .padding(Theme.md)
        }
        .onAppear { captions.receive(.init(session: 1, sequence: 0, payload: .started)) }
        .onChange(of: mode) { _, mode in captions.setMode(mode) }
    }
}

#Preview("Altyazı modları · Simüle tanıma") {
    CaptionModePreview()
}
#endif
