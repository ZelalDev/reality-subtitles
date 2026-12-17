import Foundation
import CryptoKit

private final class CorpusBundleMarker: NSObject {}

struct CaptionCorpus: Codable, Sendable {
    struct Source: Codable, Sendable {
        let dataset: String
        let revision: String
        let config: String
        let split: String
        let original: String
        let kind: String
        let license: String
        let url: String
        let rows: [Int]
    }

    enum Partition: String, Codable, Sendable { case development, holdout }

    struct Clip: Codable, Sendable {
        let id: String
        let source: String
        let sourceRow: Int
        let partition: Partition
        let reference: String
        let file: String
        let sampleCount: Int
        let pcmSHA256: String
        let wavSHA256: String
        let sourceAudioSHA256: String
        let replayPCMHash: String
        let sourceSentenceID: Int?
        let sourceRecording: String?
        let sourceGenderCode: Int?
    }

    let schemaVersion: Int
    let language: String
    let sampleRate: Int
    let channels: Int
    let pcmEncoding: String
    let sources: [String: Source]
    let clips: [Clip]

    enum InvalidCorpus: Error {
        case missingResource(String), invalidManifest, invalidAudio(String), unknownClip(String)
    }

    static func bundled() throws -> CaptionCorpus {
        let manifest = try JSONDecoder().decode(Self.self, from: Data(contentsOf: resource("caption-corpus-v1.json")))
        guard manifest.schemaVersion == 1, manifest.language == "tr-TR",
              manifest.sampleRate == CaptionReplayInput.sampleRate, manifest.channels == 1,
              manifest.pcmEncoding == "signed16LittleEndian", !manifest.clips.isEmpty,
              Set(manifest.clips.map(\.id)).count == manifest.clips.count,
              Set(manifest.clips.map(\.pcmSHA256)).count == manifest.clips.count,
              manifest.clips.allSatisfy({ clip in
                  manifest.sources[clip.source]?.rows.contains(clip.sourceRow) == true &&
                  !clip.reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                  clip.sampleCount > 0 && clip.file == clip.id + ".wav"
              }) else { throw InvalidCorpus.invalidManifest }
        return manifest
    }

    func input(for id: String) throws -> CaptionReplayInput {
        guard let clip = clips.first(where: { $0.id == id }) else { throw InvalidCorpus.unknownClip(id) }
        let wav = try Data(contentsOf: Self.resource(clip.file))
        // The importer writes a canonical 44-byte PCM WAV header.
        guard wav.count == 44 + clip.sampleCount * 2,
              Self.sha256(wav) == clip.wavSHA256,
              wav.prefix(4) == Data("RIFF".utf8),
              wav[8..<12] == Data("WAVE".utf8),
              wav[36..<40] == Data("data".utf8) else { throw InvalidCorpus.invalidAudio(id) }
        let pcm = Data(wav.dropFirst(44))
        guard Self.sha256(pcm) == clip.pcmSHA256 else { throw InvalidCorpus.invalidAudio(id) }
        let samples = pcm.withUnsafeBytes { raw in
            stride(from: 0, to: raw.count, by: 2).map { offset -> Float in
                let bits = UInt16(raw[offset]) | (UInt16(raw[offset + 1]) << 8)
                return Float(Int16(bitPattern: bits)) / 32768
            }
        }
        return CaptionReplayInput(speech: samples)
    }

    private static func resource(_ name: String) throws -> URL {
        let bundle = Bundle(for: CorpusBundleMarker.self)
        let path = name as NSString
        let stem = path.deletingPathExtension
        let ext = path.pathExtension
        guard let url = bundle.url(forResource: stem, withExtension: ext, subdirectory: "CorpusV1")
                ?? bundle.url(forResource: stem, withExtension: ext) else {
            throw InvalidCorpus.missingResource(name)
        }
        return url
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
