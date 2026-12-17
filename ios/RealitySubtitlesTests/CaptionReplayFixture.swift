import Foundation
import WhisperKit
import XCTest

private final class FixtureBundleMarker: NSObject {}

enum CaptionReplayFixture {
    static var directory: URL { URL.documentsDirectory.appendingPathComponent("rs-replay-v1") }

    enum Recording: String {
        case short = "speech"
        case long = "speech-long"
        case noisy = "speech-noisy"
    }

    static func load(_ recording: Recording = .short) throws -> CaptionReplayInput {
        let name = (recording == .noisy ? Recording.long : recording).rawValue
        let candidates = ["wav", "m4a"].flatMap { ext in
            [directory.appendingPathComponent(name + "." + ext),
             Bundle(for: FixtureBundleMarker.self).url(forResource: name, withExtension: ext)]
                .compactMap { $0 }
        }
        guard let file = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw XCTSkip("Stage the Turkish speech fixture: " + name + ".wav or .m4a")
        }
        let speech = try AudioProcessor.loadAudioAsFloatArray(fromPath: file.path)
        return CaptionReplayInput(speech: recording == .noisy ? CaptionReplayNoise.mix(speech) : speech)
    }
}

extension CaptionBenchmarkReport {
    func attachment() throws -> XCTAttachment {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let attachment = XCTAttachment(data: try encoder.encode(self), uniformTypeIdentifier: "public.json")
        attachment.name = "Caption-benchmark-\(session.engine.rawValue).json"
        attachment.lifetime = .keepAlways
        return attachment
    }
}
