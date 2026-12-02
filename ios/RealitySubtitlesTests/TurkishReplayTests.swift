import Foundation
import WhisperKit
import XCTest
@testable import RealitySubtitles

@MainActor
final class TurkishReplayTests: XCTestCase {
    // Opt in by staging offline assets in the development app container.
    func testTurkishCaptionReplay() async throws {
        let root = URL.documentsDirectory.appendingPathComponent("rs-replay-v1")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: root.path), "Stage the Turkish replay fixture first")
        let kit = try await WhisperKit(WhisperKitConfig(modelFolder: root.appendingPathComponent("model").path,
            tokenizerFolder: root.appendingPathComponent("tokenizer"), verbose: false, load: true, download: false))
        let speech = try AudioProcessor.loadAudioAsFloatArray(fromPath: root.appendingPathComponent("speech.wav").path)
        let rate = LiveWindow.rate
        let input = Array(repeating: Float.zero, count: rate) + speech + Array(repeating: Float.zero, count: rate * 4)
        let live = LiveCaptions()
        let window = LiveWindow()
        let start = ProcessInfo.processInfo.systemUptime
        var now: Double { ProcessInfo.processInfo.systemUptime - start }
        var cursor = 0
        var decodedEnd = 0
        var energies: [Float] = []
        var decodeSeconds = 0.0
        var events: [[String: Any]] = []
        var processedWindow = 0
        while cursor < input.count {
            try await Task.sleep(for: .milliseconds(200))
            let available = min(Int(now * Double(rate)), input.count)
            while cursor < available {
                let end = min(cursor + rate / 10, input.count)
                guard end <= available else { break }
                let frame = Array(input[cursor..<end])
                let relative = AudioProcessor.calculateRelativeEnergy(of: frame, relativeTo: energies.min() ?? .infinity)
                energies.append(AudioProcessor.calculateAverageEnergy(of: frame))
                if energies.count > 20 { energies.removeFirst() }
                window.append(frame, voiced: relative > 0.3)
                cursor = end
            }
            guard let snapshot = try window.snapshot(after: decodedEnd) else { continue }
            decodedEnd = snapshot.offset + snapshot.audio.count
            let began = now
            let results: [TranscriptionResult] = try await kit.transcribe(audioArray: snapshot.audio,
                decodeOptions: DecodingOptions(task: .transcribe, language: "tr", detectLanguage: false, skipSpecialTokens: true))
            decodeSeconds += now - began
            processedWindow += snapshot.audio.count
            window.consume(live.apply(results.flatMap(\.segments), sampleCount: snapshot.audio.count,
                                      trailingSilence: snapshot.trailingSilence))
            events.append(["at": now, "audioEnd": Double(decodedEnd) / Double(rate), "text": live.text,
                           "committed": live.lines.count])
        }
        let report: [String: Any] = ["text": live.text, "events": events, "decodeSeconds": decodeSeconds,
            "inputSeconds": Double(input.count) / Double(rate), "decodedSeconds": Double(processedWindow) / Double(rate),
            "speechFileSeconds": Double(speech.count) / Double(rate)]
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted]),
                                       uniformTypeIdentifier: "public.json")
        attachment.name = "Turkish-replay.json"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertFalse(live.text.isEmpty)
    }
}
