import SwiftUI
import AVFoundation
import CoreTransferable

struct HomeView: View {
    @StateObject private var camera = LipCamera()
    @StateObject private var live = LiveCaptions()
    @AppStorage("selectedWhisperModel") private var model = WhisperModel.tiny
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    private var current: String { live.partial.isEmpty ? live.lines.last ?? "" : live.partial }
    private var previous: String { live.partial.isEmpty ? live.lines.dropLast().last ?? "" : live.lines.last ?? "" }
    @State private var panel: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            Theme.cameraBase.ignoresSafeArea()
            CameraPreview(session: camera.session, detection: camera.detection)
                .ignoresSafeArea()
            LinearGradient(gradient: Theme.scrim, startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: Theme.md) {
                HStack {
                    control("info.circle", "Bilgi") { panel = "Bilgi" }
                    Spacer()
                    Text("Reality Subtitles").font(Theme.heading)
                    Spacer()
                    control("text.alignleft", "Transkript") { panel = "Transkript" }
                }
                HStack(spacing: Theme.sm) {
                    if live.recording { badge("CANLI", "record.circle.fill") }
                    badge("TR", "globe").accessibilityLabel("Türkçe")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: live.recording)
                Spacer()
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.sm) {
                        if !previous.isEmpty && previous != current {
                            caption(previous).font(Theme.body).foregroundStyle(Theme.historyInk)
                        }
                        if !current.isEmpty {
                            caption(current).font(Theme.liveCaption)
                        }
                        if let message = camera.message {
                            Text(message).font(Theme.note)
                            if camera.permissionDenied {
                                Button("Kamera ayarlarını aç") {
                                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                                }.frame(minHeight: Theme.touch)
                            }
                        }
                        if !live.status.isEmpty {
                            Text(live.status)
                        } else if current.isEmpty {
                            Text(live.recording ? "Dinleniyor…" : "Başlatınca konuşma burada görünecek.")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.md)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.radius))
                }
                .defaultScrollAnchor(.bottom)
                .scrollBounceBehavior(.basedOnSize)
                HStack {
                    control("gearshape", "Ayarlar") { panel = "Ayarlar" }
                    Spacer()
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                            if live.active { stop() } else { live.start(model: model) { camera.start() } }
                        }
                    } label: {
                        Image(systemName: live.active ? "pause.fill" : "play.fill").font(Theme.title)
                            .frame(width: 54, height: 54).overlay(Circle().stroke(Theme.accent, lineWidth: 3))
                    }.sensoryFeedback(trigger: live.recording) { _, recording in recording ? .start : .stop }
                    .accessibilityLabel(live.active ? "Kaydı durdur" : "Kamera ve sesi başlat")
                    Spacer()
                    ShareLink(item: CaptionExport(lines: live.lines, partial: live.partial), preview: SharePreview("Transkript")) { controlIcon("square.and.arrow.up") }.disabled(current.isEmpty).accessibilityLabel("Transkripti paylaş")
                }.padding(Theme.sm).background(.ultraThinMaterial, in: Capsule())
            }.padding(.horizontal, Theme.md)
        }.foregroundStyle(Theme.cameraInk).environment(\.colorScheme, .dark)
        .onChange(of: phase) { _, value in if value == .background { stop() } }
        .onDisappear { stop() }
        .onChange(of: live.active) { _, active in if !active { camera.stop() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if live.active, note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                live.stop(message: "Ses kesintiye uğradı. Devam etmek için kaydı başlatın.")
                camera.stop()
            }
        }
        .sheet(isPresented: Binding(get: { panel != nil }, set: { if !$0 { panel = nil } })) {
            NavigationStack {
                List {
                    if panel == "Transkript" { Text(current.isEmpty ? "Henüz transkript yok." : live.text).textSelection(.enabled) }
                    if panel == "Ayarlar" { Picker("Türkçe konuşma modeli", selection: $model) { ForEach(WhisperModel.allCases, id: \.self) { Text($0.displayName).tag($0) } }.disabled(live.active) }
                    if panel == "Ayarlar" {
                        LabeledContent("Gürültü azaltma", value: "Kapalı")
                    }
                    if panel == "Bilgi" { Text("Mikrofondan alınan konuşma Türkçe altyazıya dönüşür. İlk kullanımda seçilen model indirilir.") }
                    NavigationLink("Speech-to-Text · Türkçe ses kaydı") { ContentView().onAppear { stop() } }
                    NavigationLink("Lip Reading · Dudak analizi") { LipReadingView().onAppear { stop() } }
                }.navigationTitle(panel ?? "").toolbar {
                    Button("Kapat") { panel = nil }
                }
            }
        }
    }

    private func caption(_ line: String) -> Text {
        var result = Text(verbatim: "")
        var cursor = line.startIndex
        for match in line.matches(of: /\[([^\[\]]+)\]/) {
            let speech = Text(verbatim: String(line[cursor..<match.range.lowerBound]))
            let event = match.1.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".…")))
            let symbol = event.localizedCaseInsensitiveContains("müzik") ? "music.note" : "waveform"
            let cue = Text("\(Image(systemName: symbol)) \(event)").italic().foregroundColor(Theme.historyInk)
            result = Text("\(result)\(speech)\(cue)")
            cursor = match.range.upperBound
        }
        let tail = Text(verbatim: String(line[cursor...]))
        return Text("\(result)\(tail)")
    }

    private func stop() {
        live.stop()
        camera.stop()
    }

    private func badge(_ title: String, _ symbol: String) -> some View {
        Label { Text(title) } icon: { Image(systemName: symbol).foregroundStyle(symbol == "record.circle.fill" ? Theme.accent : Theme.cameraInk) }.font(Theme.caption).padding(Theme.sm)
            .background(.regularMaterial, in: Capsule())
    }

    private func controlIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .frame(width: Theme.touch, height: Theme.touch)
            .background(.regularMaterial, in: Circle())
            .contentShape(Circle())
    }

    private func control(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { controlIcon(symbol) }.accessibilityLabel(title)
    }
}


private struct CaptionExport: Transferable {
    let lines: [String]
    let partial: String
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { (item: CaptionExport) in
            (item.lines + (item.partial.isEmpty ? [] : [item.partial])).joined(separator: "\n")
        })
    }
}
