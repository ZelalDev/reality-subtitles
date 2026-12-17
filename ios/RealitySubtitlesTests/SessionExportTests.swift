import AVFoundation
import XCTest
@testable import RealitySubtitles

final class SessionExportTests: XCTestCase {
    func testFullTranscriptKeepsTurkishAndMarksDraft() {
        let lines = (1...305).map { "Bölüm \($0) · Iğdır, İzmir, Çeşme." }
        let text = TranscriptFile.contents(lines: lines, draft: "Son söz")
        XCTAssertTrue(text.hasPrefix(lines[0] + "\n"))
        XCTAssertTrue(text.hasSuffix(lines[304] + "\n[Kesinleşmemiş son bölüm]\nSon söz\n"))
        XCTAssertEqual(String(data: Data(text.utf8), encoding: .utf8), text)
        XCTAssertEqual(TranscriptFile.contents(lines: ["Merhaba."], draft: nil), "Merhaba.\n")
    }

    func testAudioTiming() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000,
                                                 channels: 1, interleaved: true))
        let pts = CMTime(value: 1600, timescale: 16000)
        let buffer = try XCTUnwrap(CaptionMovie.audioBuffer([Float](repeating: 0.2, count: 1600),
                                                           format: format.formatDescription, time: pts))
        XCTAssertEqual(buffer.numSamples, 1600)
        XCTAssertEqual(buffer.duration, pts)
        XCTAssertEqual(buffer.presentationTimeStamp, pts)
    }

    func testMissingVideoNeverOffersAudioOnlyFile() async throws {
        let movie = try CaptionMovie()
        movie.appendAudio(Array(repeating: 0.1, count: 1600))
        let result = await withCheckedContinuation { continuation in
            movie.finish { continuation.resume(returning: $0) }
        }
        XCTAssertNil(result.url)
        XCTAssertNotNil(result.issue)
        XCTAssertFalse(FileManager.default.fileExists(atPath: movie.url.path))
    }

    @MainActor
    func testCaptionedRecordingHasAudioAndVideo() async throws {
        try await verifyMovie(simulateVideoStall: false)
    }

    @MainActor
    func testStalledVideoReturnsPlayablePrefixWithWarning() async throws {
        try await verifyMovie(simulateVideoStall: true)
    }

    @MainActor
    private func verifyMovie(simulateVideoStall: Bool) async throws {
        let movie = try CaptionMovie()
        defer { try? FileManager.default.removeItem(at: movie.url) }
        var raw: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 720, 1280, kCVPixelFormatType_32BGRA, nil, &raw), kCVReturnSuccess)
        let pixel = try XCTUnwrap(raw)
        CVPixelBufferLockBaseAddress(pixel, [])
        memset(try XCTUnwrap(CVPixelBufferGetBaseAddress(pixel)), 0, CVPixelBufferGetDataSize(pixel))
        CVPixelBufferUnlockBaseAddress(pixel, [])
        movie.caption("İstanbul vapuru saat üçte kalkacak.", appearance: CaptionAppearance())
        let tone = (0..<1600).map { Float(sin(Double($0)*0.1) * 0.1) }
        for _ in 0..<15 {
            movie.appendAudio(tone)
            movie.appendVideo(pixel, time: CMClockGetTime(CMClockGetHostTimeClock()).seconds)
            try await Task.sleep(for: .milliseconds(100))
        }
        if simulateVideoStall {
            for _ in 0..<32 {
                movie.appendAudio(tone)
                try await Task.sleep(for: .milliseconds(100))
            }
            let issue = await movie.checkProgress(since: ProcessInfo.processInfo.systemUptime - 5)
            XCTAssertEqual(issue, .video)
        }
        let result: CaptionMovie.Result = await withCheckedContinuation { continuation in
            movie.finish { continuation.resume(returning: $0) }
        }
        XCTAssertEqual(result.issue, simulateVideoStall ? .video : nil)
        let asset = AVURLAsset(url: try XCTUnwrap(result.url))
        let tracks = try await asset.load(.tracks)
        XCTAssertEqual(tracks.filter { $0.mediaType == .audio }.count, 1)
        XCTAssertEqual(tracks.filter { $0.mediaType == .video }.count, 1)
        let duration = try await asset.load(.duration)
        XCTAssertGreaterThan(duration.seconds, 1)
        if simulateVideoStall { XCTAssertLessThan(duration.seconds, 3) }
        let generator = AVAssetImageGenerator(asset: asset)
        let frame = try await generator.image(at: CMTime(seconds: 0.7, preferredTimescale: 600)).image
        XCTAssertEqual(frame.width, 720)
        XCTAssertEqual(frame.height, 1280)
        let gray = try XCTUnwrap(CGContext(data: nil, width: 720, height: 1280, bitsPerComponent: 8,
                                           bytesPerRow: 720, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        gray.draw(frame, in: CGRect(x: 0, y: 0, width: 720, height: 1280))
        let data = try XCTUnwrap(gray.data)
        XCTAssertTrue(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: 720*1280)
            .contains(where: { $0 > 180 }), "Expected white caption pixels on black input")
    }
}
