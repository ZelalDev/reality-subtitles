import CryptoKit
import Foundation
import XCTest

nonisolated enum PrivateAcousticPolicy: String, CaseIterable, Sendable {
    case baseline, gain, zeroOnly, gainZeroOnly
    var gated: Bool { self == .zeroOnly || self == .gainZeroOnly }
    var gain: CaptionBlockGain.Policy { self == .gain || self == .gainZeroOnly ? .boundedGain : .baseline }
}

private final class PrivateAcousticBundleMarker: NSObject {}

/// Private manifest and canonical float32 PCM are generated locally and ignored
/// by git. No reference is taken from a recognition result.
struct PrivateAcousticCorpus: Codable, Sendable {
    struct Clip: Codable, Sendable {
        let id: String
        let file: String
        let reference: String
        let sampleCount: Int
        let pcmSHA256: String
        let replayPCMHash: String
    }
    let schemaVersion: Int
    let sampleRate: Int
    let clips: [Clip]

    enum Invalid: Error { case manifest, audio(String) }
    static let ids = ["normal", "quiet", "noisy", "noise", "room"]

    static func bundled() throws -> Self {
        guard let manifest = resource("private-acoustic.json") else {
            throw XCTSkip("Stage five private microphone recordings and verified references first")
        }
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: manifest))
        try value.validate()
        return value
    }

    func validate() throws {
        guard schemaVersion == 1, sampleRate == CaptionReplayInput.sampleRate,
              clips.map(\.id) == Self.ids,
              Set(clips.map(\.pcmSHA256)).count == clips.count,
              clips.allSatisfy({ $0.file == "private-acoustic-" + $0.id + ".pcm"
                  && $0.sampleCount >= sampleRate && $0.sampleCount <= 30 * sampleRate
                  && (["noise", "room"].contains($0.id)
                      ? $0.reference.isEmpty : !$0.reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) })
        else { throw Invalid.manifest }
    }

    func input(for clip: Clip) throws -> CaptionReplayInput {
        guard let url = Self.resource(clip.file) else { throw Invalid.audio(clip.id) }
        return try Self.decode(clip, data: Data(contentsOf: url))
    }

    static func decode(_ clip: Clip, data: Data) throws -> CaptionReplayInput {
        guard data.count == clip.sampleCount * 4, hash(data) == clip.pcmSHA256 else { throw Invalid.audio(clip.id) }
        let samples = data.withUnsafeBytes { raw in
            stride(from: 0, to: raw.count, by: 4).map {
                Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0, as: UInt32.self)))
            }
        }
        guard samples.allSatisfy({ $0.isFinite && (-1...1).contains($0) }) else { throw Invalid.audio(clip.id) }
        let input = CaptionReplayInput(speech: samples)
        let prefix = Data(repeating: 0, count: input.leadingPaddingSampleCount * 4)
        let suffix = Data(repeating: 0, count: input.trailingPaddingSampleCount * 4)
        guard hash(prefix + data + suffix) == clip.replayPCMHash else { throw Invalid.audio(clip.id) }
        return input
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func resource(_ name: String) -> URL? {
        let bundle = Bundle(for: PrivateAcousticBundleMarker.self)
        let path = name as NSString
        return bundle.url(forResource: path.deletingPathExtension, withExtension: path.pathExtension, subdirectory: "PrivateAcoustic")
            ?? bundle.url(forResource: path.deletingPathExtension, withExtension: path.pathExtension)
    }
}
