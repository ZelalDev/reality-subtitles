import Foundation
import WhisperKit
import XCTest

/// Fallback for environments where the macOS AAC converter is unavailable.
/// This is an import-only test; no recognizer output can affect reference text.
@MainActor
final class PrivateAcousticImportTests: XCTestCase {
    private struct Source: Decodable {
        let id: String
        let file: String
        let sourceSHA256: String
    }
    private struct Imported: Encodable {
        let id: String
        let sourceSHA256: String
        let pcm: Data
        let sampleCount: Int
        let pcmSHA256: String
    }

    func testDecodePrivateSources() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Use the physical device audio decoder")
        #else
        let bundle = Bundle(for: Self.self)
        func resource(_ name: String) -> URL? {
            let path = name as NSString
            return bundle.url(forResource: path.deletingPathExtension, withExtension: path.pathExtension, subdirectory: "PrivateAcousticImport")
                ?? bundle.url(forResource: path.deletingPathExtension, withExtension: path.pathExtension)
        }
        guard let manifest = resource("private-acoustic-import-sources.json") else {
            throw XCTSkip("Stage the private source manifest")
        }
        let sources = try JSONDecoder().decode([Source].self, from: Data(contentsOf: manifest))
        guard sources.map(\.id) == PrivateAcousticCorpus.ids,
              Set(sources.map(\.sourceSHA256)).count == sources.count else {
            throw PrivateAcousticCorpus.Invalid.manifest
        }
        var results: [Imported] = []
        for source in sources {
            guard source.file.hasPrefix("private-source-" + source.id + "."),
                  !source.file.contains("/"), let url = resource(source.file),
                  PrivateAcousticCorpus.hash(try Data(contentsOf: url)) == source.sourceSHA256 else {
                throw PrivateAcousticCorpus.Invalid.audio(source.id)
            }
            let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: url.path)
            guard samples.count >= 16_000, samples.count <= 480_000,
                  samples.allSatisfy({ $0.isFinite && (-1...1).contains($0) }) else {
                throw PrivateAcousticCorpus.Invalid.audio(source.id)
            }
            let bits = samples.map { $0.bitPattern.littleEndian }
            let pcm = bits.withUnsafeBytes { Data($0) }
            results.append(.init(id: source.id, sourceSHA256: source.sourceSHA256,
                pcm: pcm, sampleCount: samples.count, pcmSHA256: PrivateAcousticCorpus.hash(pcm)))
        }
        let attachment = XCTAttachment(data: try JSONEncoder().encode(results), uniformTypeIdentifier: "public.json")
        attachment.name = "private-acoustic-import.json"
        attachment.lifetime = .keepAlways
        add(attachment)
        #endif
    }
}
