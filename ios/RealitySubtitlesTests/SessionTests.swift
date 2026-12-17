import Combine
import WhisperKit
import XCTest
@testable import RealitySubtitles

@MainActor
final class SessionTests: XCTestCase {
    func testAppleRequestsPendingResultsOnlyForNewUnansweredVoice() {
        let rate = LiveWindow.rate
        var monitor = AppleResultMonitor()
        func poll(_ seconds: Int, voice: Int, result: Int = 0) -> Bool {
            monitor.needsFinalization(captured: seconds * rate, voiceEnd: voice * rate, resultEnd: result * rate)
        }
        XCTAssertFalse(poll(30, voice: 0))
        XCTAssertFalse(poll(31, voice: 31))
        XCTAssertFalse(poll(33, voice: 32))
        XCTAssertTrue(poll(34, voice: 32))
        XCTAssertFalse(poll(50, voice: 32))
        XCTAssertFalse(poll(51, voice: 51))
        XCTAssertFalse(poll(54, voice: 54, result: 53))
        XCTAssertFalse(poll(55, voice: 55, result: 55))
        XCTAssertFalse(poll(56, voice: 56, result: 55))
        XCTAssertTrue(poll(59, voice: 59, result: 55))
    }

    func testAppleUntimedStartAppearsWithoutInventingTranscriptTimes() throws {
        var updates = AppleCaptionUpdates()
        var flow = LiveCaptionFlow()
        flow.receive(.init(session: 1, sequence: 0, payload: .started), now: 0)
        let draft = try XCTUnwrap(updates.receive("Merhaba", range: nil, final: false))
        XCTAssertTrue(draft.finalized.isEmpty)
        XCTAssertEqual(updates.audioEnd, 0)
        flow.receive(.init(session: 1, sequence: 1, payload: .recognition(draft, audioEnd: updates.audioEnd),
                           replacesDraft: true), now: 0.1)
        XCTAssertEqual(flow.text, "Merhaba")
        let final = try XCTUnwrap(updates.receive("Merhaba dünya", range: 0..<16000, final: true))
        flow.receive(.init(session: 1, sequence: 2, payload: .recognition(final, audioEnd: updates.audioEnd),
                           replacesDraft: true), now: 1.1)
        XCTAssertEqual(flow.text, "Merhaba dünya")
        XCTAssertEqual(final.finalized.first?.samples, 0..<16000)
        XCTAssertNil(updates.receive("Merhaba", range: nil, final: true))
    }

    func testAppleStreamReceivesSpeechFromFirstBufferWithoutSilence() {
        let processor = AudioProcessor()
        let window = LiveWindow()
        var forwarded: [Float] = []
        processor.audioBufferCallback = LiveCaptions.callback(processor, window, movie: nil) {
            forwarded.append(contentsOf: $0)
        }
        let block = (0..<1600).map { Float(sin(Double($0) * 0.1)) * 0.05 }
        for _ in 0..<10 { processor.processBuffer(block) }
        XCTAssertEqual(forwarded, Array(repeating: block, count: 10).flatMap { $0 })
    }

    func testAppleTakesPriorityAgainAfterWhisperFallback() async throws {
        var attempts: [String] = []
        for available in [false, true] {
            try await LiveCaptions.prepareAppleFirst {
                attempts.append("Apple")
                return available
            } whisper: {
                attempts.append("Whisper")
            }
        }
        XCTAssertEqual(attempts, ["Apple", "Whisper", "Apple"])
    }

    func testAppleAssetErrorFallsBackOnce() async throws {
        var attempts = 0
        try await LiveCaptions.prepareAppleFirst {
            throw URLError(.notConnectedToInternet)
        } whisper: {
            attempts += 1
        }
        XCTAssertEqual(attempts, 1)
    }

    func testCancelledApplePreparationDoesNotStartWhisper() async throws {
        do {
            try await LiveCaptions.prepareAppleFirst {
                throw CancellationError()
            } whisper: {
                XCTFail("Cancelled preparation must not load Whisper")
            }
            XCTFail("Cancellation should reach the caller")
        } catch is CancellationError {}
    }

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

    func testRestartWaitsForObsoleteAsyncRequestWithoutStartingOldCapture() async {
        let live = LiveCaptions()
        let oldRequested = expectation(description: "Old permission requested")
        let nextRequested = expectation(description: "New permission requested")
        var reply: CheckedContinuation<Bool, Never>?
        var nextStarted = false
        live.start(model: .tiny, permission: {
            await withCheckedContinuation { reply = $0; oldRequested.fulfill() }
        }) { XCTFail("A previous session must not start capture") }
        await fulfillment(of: [oldRequested], timeout: 2)
        live.stop()
        live.start(model: .tiny, permission: {
            nextStarted = true
            nextRequested.fulfill()
            return false
        }) { XCTFail("The new session was denied permission") }
        XCTAssertFalse(nextStarted)
        reply?.resume(returning: true)
        await fulfillment(of: [nextRequested], timeout: 2)
        XCTAssertFalse(live.recording)
        XCTAssertTrue(live.text.isEmpty)
    }

    func testFinalSnapshotDrainsShortTailAfterInFlightDecodeOnce() throws {
        let window = LiveWindow()
        let rate = LiveWindow.rate
        window.append(Array(repeating: 1, count: rate))
        let running = try XCTUnwrap(window.snapshot(after: 0))
        window.append(Array(repeating: 2, count: rate / 4))
        window.append(Array(repeating: 0, count: rate / 8), voiced: false)
        window.consume(running.audio.count)
        XCTAssertNil(try window.snapshot(after: rate))
        let tail = try XCTUnwrap(window.finalSnapshot())
        XCTAssertEqual(tail.offset, rate)
        XCTAssertEqual(tail.audio.first, 2)
        XCTAssertEqual(tail.audio.count, 3 * rate / 8)
        XCTAssertEqual(tail.trailingSilence, rate / 8)
        XCTAssertNil(try window.finalSnapshot())
        window.consume(tail.audio.count)
        XCTAssertEqual(window.finish().unresolved, 0)
    }

    func testFinalSnapshotSkipsSilenceAndReportsOverflow() throws {
        let window = LiveWindow()
        window.append([0, 0, 0], voiced: false)
        XCTAssertNil(try window.finalSnapshot())
        window.append(Array(repeating: 1, count: LiveWindow.capacity))
        XCTAssertThrowsError(try window.finalSnapshot())
    }

    func testWindowKeepsUnconfirmedAudioAndBoundsBacklog() throws {
        let window = LiveWindow()
        window.append(Array(repeating: 1, count: 32000))
        window.consume(16000)
        let sample = try XCTUnwrap(window.snapshot(after: 16000))
        XCTAssertEqual(sample.offset, 16000)
        XCTAssertEqual(sample.audio.count, 16000)
        window.append(Array(repeating: 0, count: LiveWindow.capacity))
        window.append([1, 2])
        XCTAssertThrowsError(try window.snapshot(after: 32000))
        let discarded = window.finish()
        XCTAssertEqual(discarded.unresolved, 16000)
        XCTAssertEqual(discarded.rejected, LiveWindow.capacity + 2)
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

    func testPauseCanTriggerDecodeBetweenRegularUpdates() throws {
        let window = LiveWindow()
        let rate = LiveWindow.rate
        window.append(Array(repeating: 1, count: rate))
        window.append(Array(repeating: 0, count: rate / 2), voiced: false)
        let first = try XCTUnwrap(window.snapshot(after: 0))
        window.append(Array(repeating: 0, count: rate / 2), voiced: false)
        let pause = try XCTUnwrap(window.snapshot(after: first.audio.count))
        XCTAssertEqual(pause.trailingSilence, rate)
        XCTAssertNil(try window.snapshot(after: pause.audio.count))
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
            window.consume(live.apply([.init(end: 1, text: "Merhaba")], offset: snapshot.offset,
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
            window.consume(live.apply([], offset: snapshot.offset, sampleCount: snapshot.audio.count,
                                      trailingSilence: snapshot.trailingSilence))
        }
        XCTAssertEqual(decodes, 2)
        XCTAssertEqual(live.text, "")
    }

    func testStopAndNewSessionDoNotCommitOrReusePendingText() {
        let live = LiveCaptions()
        var events: [CaptionEvent] = []
        let subscription = live.captionEvents.sink { events.append($0) }
        defer { subscription.cancel() }
        live.start(model: .tiny, permission: { false }) {}
        _ = live.apply([.init(end: 1, text: "Bir.")], sampleCount: 32000, trailingSilence: 16000)
        _ = live.apply([.init(end: 1, text: "İk")], offset: 32000, sampleCount: 16000, trailingSilence: 0)
        live.stop()
        live.stop()
        XCTAssertEqual(live.lines, ["Bir."])
        XCTAssertEqual(events.last?.payload, .ended(unfinalized: "İk"))
        let previous = events.last?.session
        live.start(model: .tiny, permission: { false }) {}
        XCTAssertTrue(live.text.isEmpty)
        XCTAssertEqual(events.last?.sequence, 0)
        XCTAssertNotEqual(events.last?.session, previous)
        live.stop()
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

    func testCameraIntentionalDisableAndBackgroundPreservation() throws {
        let suiteName = "RealityCameraTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let camera = RealityCamera(defaults: defaults)
        XCTAssertTrue(camera.isEnabled)
        XCTAssertEqual(camera.state, .idle)

        camera.continueWithoutCamera()
        XCTAssertFalse(camera.isEnabled)
        XCTAssertEqual(camera.state, .disabledByUser)

        camera.activateIfEnabled()
        XCTAssertEqual(camera.state, .disabledByUser)

        let restored = RealityCamera(defaults: defaults)
        XCTAssertFalse(restored.isEnabled)
        XCTAssertEqual(restored.state, .disabledByUser)

        restored.toggle()
        XCTAssertTrue(restored.isEnabled)

        restored.stopForBackground()
        XCTAssertTrue(restored.isEnabled)
    }
}
