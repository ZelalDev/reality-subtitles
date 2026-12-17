import Foundation

nonisolated enum SubRip {
    // Both recognizers use the same 16 kHz input clock, not UI arrival times.
    static func contents(_ segments: [CaptionStabilizer.Finalized]) -> String {
        var output = ""
        var number = 1
        var previousEnd = 0
        for segment in segments {
            let range = segment.samples
            guard range.lowerBound >= 0, !range.isEmpty else { continue }
            let start = max(previousEnd, milliseconds(range.lowerBound))
            let end = max(milliseconds(range.lowerBound) + 1, milliseconds(range.upperBound))
            guard end > start else { continue }
            let words = segment.text.split(whereSeparator: \.isWhitespace)
            guard !words.isEmpty else { continue }
            let chunks = split(words)
            let cues = chunks.count > end - start ? [words.joined(separator: " ")] : chunks
            let minimum = min(1000, (end - start) / cues.count)
            // No word timestamps are guaranteed. Divide only long segments,
            // preserving their measured start and end and all intervening gaps.
            let total = cues.reduce(0) { $0 + $1.count }
            var elapsed = 0
            var from = start
            for (index, cue) in cues.enumerated() {
                elapsed += cue.count
                let remaining = cues.count - index - 1
                let proposed = start + Int(Double(end - start) * (Double(elapsed) / Double(total)))
                let to = remaining == 0 ? end : min(end - remaining * minimum, max(from + minimum, proposed))
                guard to > from else { continue }
                output += "\(number)\r\n\(stamp(from)) --> \(stamp(to))\r\n\(cue)\r\n\r\n"
                number += 1
                from = to
            }
            previousEnd = end
        }
        return output
    }

    private static func milliseconds(_ sample: Int) -> Int {
        sample / 16 + (sample % 16 >= 8 ? 1 : 0)
    }

    private static func stamp(_ ms: Int) -> String {
        String(format: "%02ld:%02ld:%02ld,%03ld", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }

    private static func split(_ words: [Substring]) -> [String] {
        var lines: [String] = []
        var line = ""
        for word in words {
            if !line.isEmpty && line.count + 1 + word.count > 42 {
                lines.append(line)
                line = ""
            }
            if !line.isEmpty { line += " " }
            line += word
        }
        if !line.isEmpty { lines.append(line) }
        return stride(from: 0, to: lines.count, by: 2).map { i in
            lines[i..<min(i + 2, lines.count)].joined(separator: "\r\n")
        }
    }
}
