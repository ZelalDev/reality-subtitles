import XCTest
@testable import RealitySubtitles

final class MovieProgressTests: XCTestCase {
    func testFirstFrameGracePeriodThenMissingVideo() {
        var progress = MovieProgress()
        progress.wroteAudio(at: 12)
        XCTAssertNil(progress.check(started: 10, now: 12.9, writing: true))
        XCTAssertEqual(progress.check(started: 10, now: 13, writing: true), .video)
        XCTAssertFalse(progress.hasBothTracks)
    }

    func testTemporaryDropsDoNotStopRecording() {
        var progress = MovieProgress()
        for second in stride(from: 0.0, through: 120, by: 2) {
            progress.wroteAudio(at: second)
            progress.wroteVideo(at: second)
            XCTAssertNil(progress.check(started: 0, now: second + 1.9, writing: true))
        }
        XCTAssertTrue(progress.hasBothTracks)
    }

    func testAudioStallPreservesFirstIssueAndBothTracks() {
        var progress = MovieProgress()
        progress.wroteAudio(at: 1)
        progress.wroteVideo(at: 4)
        XCTAssertEqual(progress.check(started: 0, now: 4, writing: true), .audio)
        XCTAssertEqual(progress.check(started: 0, now: 5, writing: false), .audio)
        XCTAssertTrue(progress.hasBothTracks)
    }

    func testWriterFailureHasNoGracePeriod() {
        var progress = MovieProgress()
        XCTAssertEqual(progress.check(started: 5, now: 5, writing: false), .writer)
        XCTAssertFalse(progress.hasBothTracks)
    }

    func testVideoStallAfterSuccessfulFrames() {
        var progress = MovieProgress()
        progress.wroteVideo(at: 4)
        progress.wroteAudio(at: 7)
        XCTAssertEqual(progress.check(started: 0, now: 7, writing: true), .video)
        XCTAssertTrue(progress.hasBothTracks)
    }
}
