import SwiftUI
import AVFoundation

struct ContentView: View {

    @StateObject private var recorder = AudioRecorder()
    @AppStorage("selectedWhisperModel") private var selectedModel: WhisperModel = .tiny

    @State private var transcriber = AudioTranscriber()
    @State private var isTranscribing = false
    @State private var transcription = ""
    @State private var errorMessage: String?

    @Environment(\.scenePhase) private var phase
    @State private var work: Task<Void, Never>?

    var body: some View {
        VStack(spacing: Theme.xl) {
            Text("Reality Subtitles")
                .font(Theme.strongTitle)
                .foregroundStyle(Theme.ink)
                .padding(.top, Theme.lg)

            VStack(alignment: .leading, spacing: Theme.sm) {
                Text("Model")
                    .font(Theme.label)
                Picker("Model", selection: $selectedModel) {
                    ForEach(WhisperModel.allCases, id: \.self) { model in
                        Text(model.displayName).tag(model)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(isTranscribing || recorder.isRecording || recorder.isStarting)

                Text("Seçilen model ilk kullanımda indirilir; internet bağlantısı gerekir.")
                    .font(Theme.note)
                    .foregroundStyle(Theme.muted)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.md) {
                    if isTranscribing {
                        HStack(spacing: Theme.sm) {
                            ProgressView()
                                .tint(Theme.muted)
                            Text("Metne dönüştürülüyor...")
                                .font(Theme.detail)
                                .foregroundStyle(Theme.muted)
                        }
                    }

                    if let errorMessage = recorder.message ?? errorMessage {
                        Text(errorMessage)
                            .font(Theme.body)
                            .foregroundStyle(Theme.ink)
                    }

                    if !transcription.isEmpty {
                        Text(transcription)
                            .font(Theme.title)
                            .foregroundStyle(Theme.ink)
                            .lineSpacing(Theme.sm)
                            .multilineTextAlignment(.leading)
                            .textSelection(.enabled)
                    }
                    Text("Ses kaydı işlemden sonra silinir.")
                        .font(Theme.note)
                        .foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.lg)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                Theme.surface,
                in: RoundedRectangle(cornerRadius: Theme.radius)
            )

            VStack(spacing: Theme.md) {
                Button {
                    if recorder.isRecording {
                        isTranscribing = true
                        transcription = ""
                        errorMessage = nil
                        if let url = recorder.finish() { work = Task { await transcribe(url) } }
                        else { isTranscribing = false }
                    } else {
                        work = Task { if !Task.isCancelled { await recorder.startRecording() } }
                    }
                } label: {
                    Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill")
                        .font(Theme.symbol)
                        .foregroundStyle(Theme.cameraInk)
                        .frame(width: 80, height: 80)
                        .background(Theme.cameraBase, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(isTranscribing || recorder.isStarting)
                .opacity(isTranscribing ? 0.5 : 1)
                .accessibilityLabel(recorder.isRecording ? "Kaydı Durdur" : "Kaydı Başlat")
                .accessibilityValue(recorder.isRecording ? "Kayıt yapılıyor" : "")

                Text(recorder.isRecording ? "Kaydı Durdur" : "Kaydı Başlat")
                    .font(Theme.detail)
                    .foregroundStyle(Theme.ink)
            }
            .padding(.bottom, Theme.lg)
        }
        .padding(.horizontal, Theme.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .onDisappear { work?.cancel(); recorder.cancel() }
        .onChange(of: phase) { _, phase in
            if phase == .background { work?.cancel(); recorder.cancel() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue,
               recorder.isStarting || recorder.isRecording {
                recorder.cancel()
                errorMessage = "Ses kaydı kesintiye uğradı."
            }
        }
    }

    @MainActor
    private func transcribe(_ url: URL) async {
        defer {
            recorder.discard(url)
            isTranscribing = false
        }
        transcription = ""
        errorMessage = nil
        do {
            try Task.checkCancellation()
            transcription = try await transcriber.transcribe(url, model: selectedModel)
            if transcription.isEmpty, errorMessage == nil {
                errorMessage = "Konuşma algılanamadı. Lütfen tekrar deneyin."
            }
        } catch {
            errorMessage = "Ses metne dönüştürülemedi. Lütfen tekrar deneyin."
        }
    }
}

#Preview {
    ContentView()
}
