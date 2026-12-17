
import SwiftUI
import Speech
@preconcurrency import AVFoundation
import CoreMedia

struct SpeechDiagnosticView: View {

    @State private var lab = RealitySpeechLab()

    var body: some View {
        VStack(spacing: 24) {

            Text("Reality Speech Lab")
                .font(.largeTitle.bold())

            Text("Apple Dictation • Türkçe")
                .foregroundStyle(.secondary)

            HStack {
                Circle()
                    .fill(lab.isRecording ? .green : .gray)
                    .frame(width: 10, height: 10)

                Text(lab.status)
                    .font(.subheadline)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {

                    Text(lab.finalText)
                        .foregroundStyle(.primary)

                    Text(lab.liveText)
                        .foregroundStyle(.secondary)

                    if lab.finalText.isEmpty &&
                        lab.liveText.isEmpty {
                        Text("Altyazılar burada görünecek.")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.title2)
                .frame(
                    maxWidth: .infinity,
                    alignment: .leading
                )
                .padding()
                .textSelection(.enabled)
            }
            .background(.gray.opacity(0.1))
            .clipShape(
                RoundedRectangle(cornerRadius: 20)
            )
            .defaultScrollAnchor(.bottom)

            Button {
                Task {
                    if lab.isRecording {
                        await lab.stop()
                    } else {
                        await lab.start()
                    }
                }
            } label: {
                Text(
                    lab.isRecording
                    ? "Durdur"
                    : "Dinlemeye Başla"
                )
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding()
            }
            .buttonStyle(.borderedProminent)
            .tint(lab.isRecording ? .red : .blue)
            .disabled(lab.isBusy)
        }
        .padding()
        .task {
            // Ekran açıldığında mikrofon başlatılmaz.
        }
    }
}

@MainActor
@Observable
final class RealitySpeechLab {

    var finalText = ""
    var liveText = ""
    var status = "Hazır"
    var isRecording = false
    var isBusy = false

    private let engine = AVAudioEngine()

    private var analyzer: SpeechAnalyzer?
    private var resultTask: Task<Void, Never>?
    private var continuation:
        AsyncStream<AnalyzerInput>.Continuation?

    private var tapInstalled = false
    private var recordingStartedAt: TimeInterval = 0

    private struct Caption {
        let range: CMTimeRange
        let text: String
        let isFinal: Bool
    }

    private var captions: [Caption] = []

    func start() async {

        guard !isBusy, !isRecording else { return }

        isBusy = true
        defer { isBusy = false }

        finalText = ""
        liveText = ""
        captions.removeAll()

        do {
            status = "Mikrofon izni kontrol ediliyor..."

            let permitted = await AVAudioApplication
                .requestRecordPermission()

            guard permitted else {
                status = "Mikrofon izni verilmedi."
                return
            }

            let locale = Locale(identifier: "tr-TR")

            guard let supportedLocale =
                await DictationTranscriber
                    .supportedLocale(equivalentTo: locale)
            else {
                status = "Türkçe desteklenmiyor."
                return
            }

            
            let transcriber = DictationTranscriber(
                locale: supportedLocale,
                contentHints: [.shortForm],
                transcriptionOptions: [],
                reportingOptions: [
                    .volatileResults,
                    .frequentFinalization
                ],
                attributeOptions: [.audioTimeRange]
            )


            status = "Türkçe model hazırlanıyor..."

            if let installation =
                try await AssetInventory
                    .assetInstallationRequest(
                        supporting: [transcriber]
                    ) {

               
                status = "Türkçe model indiriliyor: %0"

                let progressTask = Task { @MainActor in
                    while !Task.isCancelled {

                        let percent = Int(
                            installation.progress.fractionCompleted * 100
                        )

                        status = "Türkçe model indiriliyor: %\(percent)"

                        print("[Model Download] %\(percent)")

                        try? await Task.sleep(
                            for: .milliseconds(500)
                        )
                    }
                }

                defer {
                    progressTask.cancel()
                }

                try await installation.downloadAndInstall()

                status = "Türkçe model indirildi."

            }

            let speechAnalyzer = SpeechAnalyzer(
                modules: [transcriber]
            )

            analyzer = speechAnalyzer

            guard let targetFormat =
                await SpeechAnalyzer
                    .bestAvailableAudioFormat(
                        compatibleWith: [transcriber]
                    )
            else {
                throw LabError.unsupportedFormat
            }

            status = "Ses motoru hazırlanıyor..."

            let session = AVAudioSession.sharedInstance()

            try session.setCategory(
                .record,
                mode: .measurement,
                options: []
            )

            try session.setActive(true)

            let inputNode = engine.inputNode

            let inputFormat = inputNode.outputFormat(
                forBus: 0
            )

            guard inputFormat.sampleRate > 0,
                  inputFormat.channelCount > 0
            else {
                throw LabError.unsupportedFormat
            }

            guard let converter = AVAudioConverter(
                from: inputFormat,
                to: targetFormat
            ) else {
                throw LabError.unsupportedFormat
            }

            let (stream, inputContinuation) =
                AsyncStream<AnalyzerInput>.makeStream()

            continuation = inputContinuation

            try await speechAnalyzer.prepareToAnalyze(
                in: targetFormat
            )

            resultTask = Task { [weak self] in

                do {
                    for try await result
                        in transcriber.results {

                        guard !Task.isCancelled else {
                            break
                        }

                        self?.updateCaption(
                            text: String(
                                result.text.characters
                            ),
                            range: result.range,
                            isFinal: result.isFinal
                        )
                    }

                } catch {
                    self?.status =
                        "Tanıma hatası: \(error.localizedDescription)"
                }
            }

            try await speechAnalyzer.start(
                inputSequence: stream
            )

            inputNode.installTap(
                onBus: 0,
                bufferSize: 1024,
                format: inputFormat
            ) { buffer, _ in

                let ratio =
                    targetFormat.sampleRate /
                    buffer.format.sampleRate

                let capacity = AVAudioFrameCount(
                    ceil(Double(buffer.frameLength) * ratio)
                ) + 32

                guard let convertedBuffer =
                    AVAudioPCMBuffer(
                        pcmFormat: targetFormat,
                        frameCapacity: capacity
                    )
                else {
                    return
                }

                var supplied = false
                var conversionError: NSError?

                let conversionStatus = converter.convert(
                    to: convertedBuffer,
                    error: &conversionError
                ) { _, outStatus in

                    if supplied {
                        outStatus.pointee = .noDataNow
                        return nil
                    }

                    supplied = true
                    outStatus.pointee = .haveData

                    return buffer
                }

                guard conversionStatus != .error,
                      conversionError == nil,
                      convertedBuffer.frameLength > 0
                else {
                    return
                }

                inputContinuation.yield(
                    AnalyzerInput(
                        buffer: convertedBuffer
                    )
                )
            }

            tapInstalled = true

            engine.prepare()
            recordingStartedAt = ProcessInfo.processInfo.systemUptime
            try engine.start()

            isRecording = true
            status = "Canlı dinleniyor"

        } catch {

            await cleanup()

            status =
                "Hata: \(error.localizedDescription)"
        }
    }

    private func updateCaption(
        
        text: String,
        range: CMTimeRange,
        isFinal: Bool
    ) {
        let elapsed =
            ProcessInfo.processInfo.systemUptime
            - recordingStartedAt

        let audioEnd = CMTimeGetSeconds(range.end)

        if audioEnd.isFinite && recordingStartedAt > 0 {

            let latency = elapsed - audioEnd

            print("""
            [PERFORMANCE]
            Type: \(isFinal ? "FINAL" : "LIVE")
            Audio end: \(audioEnd) s
            Result received: \(elapsed) s
            Estimated latency: \(Int(latency * 1000)) ms
            Text: \(text)
            """)
        }


        // Aynı ses aralığı için eski geçici tahmini kaldır.
        // Yeni tahmin doğrudan onun yerini alır.

        captions.removeAll { caption in

            let overlaps =
                CMTimeCompare(caption.range.start, range.end) < 0 &&
                CMTimeCompare(range.start, caption.range.end) < 0

            return overlaps && !caption.isFinal
        }

        if !text.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).isEmpty {

            captions.append(
                Caption(
                    range: range,
                    text: text,
                    isFinal: isFinal
                )
            )
        }

        captions.sort {
            CMTimeCompare(
                $0.range.start,
                $1.range.start
            ) < 0
        }

        finalText = captions
            .filter { $0.isFinal }
            .map { $0.text }
            .joined(separator: " ")

        liveText = captions
            .filter { !$0.isFinal }
            .map { $0.text }
            .joined(separator: " ")

        print(
            "[Reality Speech]",
            isFinal ? "FINAL:" : "LIVE:",
            text
        )
    }

    func stop() async {

        guard !isBusy else { return }

        isBusy = true
        defer { isBusy = false }

        status = "Son altyazılar tamamlanıyor..."

        stopMicrophone()

        continuation?.finish()

        do {
            try await analyzer?
                .finalizeAndFinishThroughEndOfInput()

            await resultTask?.value

            status = "Test tamamlandı."

        } catch {
            await analyzer?.cancelAndFinishNow()

            resultTask?.cancel()

            status =
                "Durdurma hatası: \(error.localizedDescription)"
        }

        analyzer = nil
        continuation = nil
        resultTask = nil

        try? AVAudioSession.sharedInstance()
            .setActive(false)

        isRecording = false
    }

    private func stopMicrophone() {

        engine.stop()

        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
    }

    private func cleanup() async {

        stopMicrophone()

        continuation?.finish()

        resultTask?.cancel()

        await analyzer?.cancelAndFinishNow()

        analyzer = nil
        continuation = nil
        resultTask = nil

        try? AVAudioSession.sharedInstance()
            .setActive(false)

        isRecording = false
    }

    private enum LabError: LocalizedError {

        case unsupportedFormat

        var errorDescription: String? {
            "Uyumlu ses formatı bulunamadı."
        }
    }
}

#Preview {
    SpeechDiagnosticView()
}
