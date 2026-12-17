import XCTest
@testable import RealitySubtitles

final class SubRipTests: XCTestCase {
    func testUTF8AndTimestamps() {
        let result = SubRip.contents([.init(id: 0, text: "  Iğdır,\nİzmir. ", samples: 8_000..<24_000),
                                     .init(id: 1, text: "Çeşme.", samples: 57_600_000..<57_620_000)])
        XCTAssertEqual(result, "1\r\n00:00:00,500 --> 00:00:01,500\r\nIğdır, İzmir.\r\n\r\n2\r\n01:00:00,000 --> 01:00:01,250\r\nÇeşme.\r\n\r\n")
    }

    func testLongSegmentPreservesWordsAndContinuousTimes() {
        let words = (1...50).map { "söz\($0)" }
        let result = SubRip.contents([.init(id: 0, text: words.joined(separator: " "), samples: 0..<320_000)])
        let blocks = result.components(separatedBy: "\r\n\r\n").filter { !$0.isEmpty }
        XCTAssertGreaterThan(blocks.count, 1)
        var previous = "00:00:00,000"
        var output: [String] = []
        for (i, block) in blocks.enumerated() {
            let lines = block.components(separatedBy: "\r\n")
            XCTAssertEqual(lines[0], String(i + 1))
            let times = lines[1].components(separatedBy: " --> ")
            XCTAssertEqual(times.first, previous)
            XCTAssertGreaterThan(times[1], previous)
            previous = times[1]
            XCTAssertLessThanOrEqual(lines.count, 4)
            for line in lines.dropFirst(2) {
                XCTAssertLessThanOrEqual(line.count, 42)
                output += line.components(separatedBy: " ")
            }
        }
        XCTAssertEqual(previous, "00:00:20,000")
        XCTAssertEqual(output, words)
    }

    func testHistoryExportIncludesOlderFinalsAndExcludesDraft() {
        var history = ConversationHistory()
        history.receive(.init(session: 1, sequence: 0, payload: .started))
        let segments = (0..<305).map { i in
            CaptionStabilizer.Finalized(id: i, text: "Satır \(i)", samples: (i * 16000)..<((i + 1) * 16000))
        }
        let update = CaptionStabilizer.Update(finalized: segments, stable: "", provisional: "Taslak",
                                              resolvedSamples: 0, unrecognizedSamples: 0)
        history.receive(.init(session: 1, sequence: 1, payload: .recognition(update, audioEnd: 305 * 16000)))
        history.receive(.init(session: 1, sequence: 2, payload: .ended(unfinalized: "Taslak")))
        let result = SubRip.contents(history.timedSegments)
        XCTAssertEqual(history.entries.count, 300)
        XCTAssertTrue(result.contains("Satır 0\r\n"))
        XCTAssertTrue(result.contains("Satır 304\r\n"))
        XCTAssertFalse(result.contains("Taslak"))
        history.receive(.init(session: 2, sequence: 0, payload: .started))
        XCTAssertTrue(history.timedSegments.isEmpty)
    }
}
