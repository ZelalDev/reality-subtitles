import Foundation

nonisolated struct CaptionStabilizer {
    struct Hypothesis {
        let start: Float
        let end: Float
        let text: String
    }

    struct Finalized: Equatable {
        let id: Int
        let text: String
        let samples: Range<Int>
    }

    struct Update: Equatable {
        let finalized: [Finalized]
        let stable: String
        let provisional: String
        let resolvedSamples: Int
        let unrecognizedSamples: Int
        var draftStartSample: Int? = nil
    }

    private var previousWords: [String] = []
    private var nextOffset: Int?
    private var nextID = 0
    private var displayed = ""
    private var emptyEndpointVoiceEnd: Int?

    mutating func apply(_ hypotheses: [Hypothesis], offset: Int, count: Int,
                        trailingSilence: Int, rate: Int, endOfInput: Bool = false) -> Update {
        if let nextOffset, offset != nextOffset {
            previousWords = []
            displayed = ""
            emptyEndpointVoiceEnd = nil
        }

        let segments = hypotheses.filter { hypothesis in
            let text = hypothesis.text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch text.lowercased(with: Locale(identifier: "tr_TR")) {
            case "", "(müzik)", "[müzik]", "(music)", "[music]": return false
            default: return true
            }
        }
        let endpoint = endOfInput || trailingSilence >= rate
        if segments.isEmpty {
            previousWords = []
            let voiceEnd = offset + count - trailingSilence
            let repeatedEmptyEndpoint = emptyEndpointVoiceEnd == voiceEnd
            emptyEndpointVoiceEnd = endpoint ? voiceEnd : nil
            if endpoint && (displayed.isEmpty || (repeatedEmptyEndpoint && !endOfInput)) {
                displayed = ""
                emptyEndpointVoiceEnd = nil
                nextOffset = offset + count
                return Update(finalized: [], stable: "", provisional: "", resolvedSamples: count, unrecognizedSamples: count)
            }
            nextOffset = offset
            return Update(finalized: [], stable: "", provisional: displayed, resolvedSamples: 0, unrecognizedSamples: 0)
        }

        emptyEndpointVoiceEnd = nil
        let words = Self.words(Self.text(segments))
        let keys = words.map(Self.key)
        let common = Self.commonPrefix(keys, previousWords)
        var finalized: [Finalized] = []
        var cursor = 0
        var confirmedWords = 0

        for segment in segments {
            let length = Self.words(segment.text).count
            guard let boundary = Self.boundary(segment, after: cursor, count: count, rate: rate) else { break }
            // Outside silence, require a repeated prefix and room after its boundary in this decode.
            guard endpoint || (confirmedWords + length <= common && boundary.upperBound <= count - rate / 2) else { break }
            finalized.append(Finalized(id: nextID, text: Self.text([segment]),
                                       samples: (offset + boundary.lowerBound)..<(offset + boundary.upperBound)))
            nextID += 1
            cursor = boundary.upperBound
            confirmedWords += length
        }

        let pending = Self.text(segments.dropFirst(finalized.count))
        let remainder = Self.words(pending)
        let remainingKeys = Array(keys.dropFirst(confirmedWords))
        let stableCount = max(0, common - confirmedWords)
        let stable = remainder.prefix(stableCount).joined(separator: " ")

        if !finalized.isEmpty || displayed.isEmpty {
            displayed = pending
        } else {
            let shown = Self.words(displayed).map(Self.key)
            let unchanged = Self.commonPrefix(remainingKeys, shown)
            // Publish extensions immediately. Require consensus beyond the first changed word for rewrites.
            if unchanged == shown.count || stableCount > unchanged {
                displayed = pending
            }
        }

        // Only retire the entire snapshot when the final boundary covers the voiced region.
        let coversVoice = cursor >= count - trailingSilence
        let resolved = endpoint && finalized.count == segments.count && coversVoice ? count : cursor
        nextOffset = offset + resolved
        previousWords = resolved == count ? [] : remainingKeys
        return Update(finalized: finalized, stable: stable, provisional: displayed,
                      resolvedSamples: resolved, unrecognizedSamples: 0)
    }

    private static func boundary(_ segment: Hypothesis, after cursor: Int, count: Int, rate: Int) -> Range<Int>? {
        let start = Double(segment.start) * Double(rate)
        let end = Double(segment.end) * Double(rate)
        // Float timestamps can be fractionally outside the sample lattice after conversion.
        guard start.isFinite, end.isFinite, start >= 0, end <= Double(count) + 0.5,
              end > start else { return nil }
        let upper = Int(end.rounded())
        let lower = Int(start.rounded())
        guard lower >= cursor, upper > lower else { return nil }
        return lower..<upper
    }

    private static func text(_ segments: some Sequence<Hypothesis>) -> String {
        segments.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: " ")
    }

    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func key(_ word: String) -> String {
        let text = word.precomposedStringWithCanonicalMapping
        let trimmed = text.trimmingCharacters(in: .punctuationCharacters)
        return (trimmed.isEmpty ? text : trimmed).lowercased(with: Locale(identifier: "tr_TR"))
    }

    private static func commonPrefix(_ lhs: [String], _ rhs: [String]) -> Int {
        zip(lhs, rhs).prefix { $0.0 == $0.1 }.count
    }
}

nonisolated struct CaptionEvent: Equatable {
    enum Payload: Equatable {
        case started
        case recognition(CaptionStabilizer.Update, audioEnd: Int)
        case audioDiscarded(samples: Int, reason: DiscardReason)
        case ended(unfinalized: String)
    }

    enum DiscardReason: String {
        case noRecognition, overflow, stopped
    }

    let session: Int
    let sequence: Int
    let payload: Payload
    var reachedSilenceEndpoint: Bool? = nil
    var replacesDraft = false
}
