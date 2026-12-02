import WhisperKit
import XCTest
@testable import RealitySubtitles

@MainActor
final class SessionTests: XCTestCase {
    func testStopDuringPermission() async {
        let live = LiveCaptions()
        var reply: CheckedContinuation<Bool, Never>?
        let requested = expectation(description: "Permission requested")
        let answered = expectation(description: "Permission answered")
        live.start(model: .tiny, permission: {
            let allowed = await withCheckedContinuation { reply = $0; requested.fulfill() }
            answered.fulfill()
            return allowed
        }) { XCTFail("Stopped session must not start capture") }
        await fulfillment(of: [requested], timeout: 2)
        live.stop()
        reply?.resume(returning: true)
        await fulfillment(of: [answered], timeout: 2)
        XCTAssertFalse(live.active)
        XCTAssertFalse(live.recording)
    }

    func testWindowKeepsUnconfirmedAudioAndBoundsBacklog() throws {
        let window = LiveWindow()
        window.append(Array(repeating: 1, count: 32000))
        window.consume(16000)
        let sample = try XCTUnwrap(window.snapshot(after: 16000))
        XCTAssertEqual(sample.offset, 16000)
        XCTAssertEqual(sample.audio.count, 16000)
        window.append(Array(repeating: 0, count: LiveWindow.capacity))
        XCTAssertThrowsError(try window.snapshot(after: 32000))
    }

    func testHourOfAudioKeepsOnlyPendingWindow() throws {
        let window = LiveWindow()
        let second = Array(repeating: Float(0.1), count: LiveWindow.rate)
        var lastEnd = 0
        for index in 1...3600 {
            window.append(second)
            let snapshot = try XCTUnwrap(window.snapshot(after: lastEnd))
            lastEnd = snapshot.offset + snapshot.audio.count
            XCTAssertEqual(lastEnd, index * LiveWindow.rate)
            XCTAssertLessThanOrEqual(snapshot.audio.count, LiveWindow.rate * 2)
            window.consume(snapshot.audio.count - LiveWindow.rate)
        }
    }

    func testSilenceRetainsOnlyPreroll() throws {
        let window = LiveWindow()
        let second = Array(repeating: Float.zero, count: LiveWindow.rate)
        for _ in 0..<60 {
            window.append(second, voiced: false)
            XCTAssertNil(try window.snapshot(after: 0))
        }
        window.append(second)
        let start = try XCTUnwrap(window.snapshot(after: 0))
        XCTAssertEqual(start.audio.count, LiveWindow.rate * 3 / 2)
        XCTAssertEqual(start.offset + start.audio.count, LiveWindow.rate * 61)
    }

    func testPauseBoundaryPreservesSpeechArrivingDuringDecode() throws {
        let window = LiveWindow()
        let second = Array(repeating: Float.zero, count: LiveWindow.rate)
        window.append(second)
        window.append(second, voiced: false)
        let utterance = try XCTUnwrap(window.snapshot(after: 0))
        XCTAssertEqual(utterance.trailingSilence, LiveWindow.rate)
        window.append(second)
        window.consume(utterance.audio.count)
        let next = try XCTUnwrap(window.snapshot(after: utterance.audio.count))
        XCTAssertEqual(next.offset, utterance.audio.count)
        XCTAssertEqual(next.trailingSilence, 0)
    }

    func testUnusableBoundaryDoesNotDuplicateTranscript() {
        let live = LiveCaptions()
        for _ in 0..<2 {
            let count = live.apply([.init(end: 0, text: "Bir"), .init(end: 1, text: " iki")],
                                   sampleCount: LiveWindow.rate, trailingSilence: 0)
            XCTAssertEqual(count, 0)
            XCTAssertTrue(live.lines.isEmpty)
            XCTAssertEqual(live.partial, "Bir iki")
        }
    }

    func testOneUtteranceFollowedBySilence() throws {
        let live = LiveCaptions()
        let window = LiveWindow()
        let second = Array(repeating: Float.zero, count: LiveWindow.rate)
        var end = 0
        var decodes = 0
        for tick in 0..<16 {
            window.append(second, voiced: tick == 0)
            guard let snapshot = try window.snapshot(after: end) else { continue }
            end = snapshot.offset + snapshot.audio.count
            decodes += 1
            window.consume(live.apply([.init(end: 1, text: "Merhaba")],
                                      sampleCount: snapshot.audio.count, trailingSilence: snapshot.trailingSilence))
        }
        XCTAssertEqual(decodes, 2)
        XCTAssertEqual(live.lines, ["Merhaba"])
        XCTAssertTrue(live.partial.isEmpty)
    }

    func testEmptyResultAfterNoiseReturnsToIdle() throws {
        let live = LiveCaptions()
        let window = LiveWindow()
        let second = Array(repeating: Float.zero, count: LiveWindow.rate)
        var end = 0
        var decodes = 0
        for tick in 0..<16 {
            window.append(second, voiced: tick == 0)
            guard let snapshot = try window.snapshot(after: end) else { continue }
            end = snapshot.offset + snapshot.audio.count
            decodes += 1
            window.consume(live.apply([], sampleCount: snapshot.audio.count,
                                      trailingSilence: snapshot.trailingSilence))
        }
        XCTAssertEqual(decodes, 2)
        XCTAssertEqual(live.text, "")
    }

    func testPartialReplacementAndPause() {
        let live = LiveCaptions()
        live.update(confirmed: ["Bir."], pending: "İk")
        live.update(confirmed: [], pending: "İki.")
        XCTAssertEqual(live.text, "Bir.\nİki.")
        live.stop()
        live.stop()
        XCTAssertEqual(live.lines, ["Bir.", "İki."])
    }

    func testRecoveryAndPerRecordingDeletion() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let recordings = directory.appendingPathComponent("audio")
        try FileManager.default.createDirectory(at: recordings, withIntermediateDirectories: true)
        let first = recordings.appendingPathComponent("one.m4a")
        let second = recordings.appendingPathComponent("two.m4a")
        try Data().write(to: first)
        try Data().write(to: second)
        AudioRecorder().discard(first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        try AudioRecorder.recover(recordings: recordings, documents: directory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: recordings.path))
    }
}
