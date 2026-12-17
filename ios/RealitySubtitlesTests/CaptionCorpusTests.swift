import XCTest

final class CaptionCorpusTests: XCTestCase {
    func testCorpusFixturesAndReplayHashes() throws {
        let corpus = try CaptionCorpus.bundled()
        XCTAssertEqual(corpus.clips.count, 12)
        XCTAssertEqual(corpus.clips.filter { $0.partition == .development }.count, 6)
        XCTAssertEqual(corpus.clips.filter { $0.partition == .holdout }.count, 6)
        for clip in corpus.clips {
            let input = try corpus.input(for: clip.id)
            XCTAssertEqual(input.speechSampleCount, clip.sampleCount, clip.id)
            XCTAssertEqual(input.sampleCount, clip.sampleCount + 80_000, clip.id)
            let session = CaptionBenchmarkReport.replaySession(engine: .appleSpeech, model: nil,
                locale: corpus.language, input: input, closingMethod: .finalizeAndFinishThroughEndOfInput)
            XCTAssertEqual(session.inputPCMHash, clip.replayPCMHash, clip.id)
        }
        XCTAssertThrowsError(try corpus.input(for: "missing"))
    }
}
