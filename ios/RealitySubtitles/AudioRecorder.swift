import AVFoundation
import Combine
import Foundation

@MainActor
final class AudioRecorder: ObservableObject {
    private var recorder: AVAudioRecorder?
    private var generation = 0
    @Published private(set) var isRecording = false
    @Published private(set) var isStarting = false
    @Published private(set) var message: String?
    nonisolated static let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("RealitySubtitlesRecordings", isDirectory: true)

    static func recover(recordings: URL = directory, documents: URL = .documentsDirectory) throws {
        for url in [recordings] + ["recording.m4a", "BenchmarkRecordings", "benchmark-next-number.txt"].map({ documents.appendingPathComponent($0) }) {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }

    func startRecording() async {
        guard !isStarting, !isRecording else { return }
        generation += 1
        let id = generation
        isStarting = true
        message = nil
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard generation == id else { return }
        defer { isStarting = false }
        guard allowed else { message = "Ayarlar’dan mikrofon erişimini açın."; return }
        let url = Self.directory.appendingPathComponent(UUID().uuidString + ".m4a")
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            let input = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ])
            guard input.record() else { throw CocoaError(.fileWriteUnknown) }
            recorder = input
            isRecording = true
        } catch {
            message = "Ses kaydı başlatılamadı. Mikrofonu kontrol edip tekrar deneyin."
            discard(url)
            deactivate()
        }
    }

    func finish() -> URL? {
        generation += 1
        isStarting = false
        guard let recorder else { return nil }
        recorder.stop()
        self.recorder = nil
        isRecording = false
        deactivate()
        return recorder.url
    }

    private func deactivate() {
        do { try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        catch { message = "Ses oturumu kapatılamadı." }
    }

    func discard(_ url: URL) {
        do { try FileManager.default.removeItem(at: url) }
        catch { message = "Geçici ses kaydı silinemedi." }
    }

    func cancel() {
        if let url = finish() { discard(url) }
    }
}
