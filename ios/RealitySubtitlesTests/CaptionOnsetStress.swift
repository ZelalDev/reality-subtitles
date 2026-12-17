import Foundation

// Deterministic test conditions, not recordings of real ambient noise.
enum CaptionOnsetStress {
    enum Condition: String, CaseIterable, Sendable {
        case quiet, extremeQuiet, leadingNoise, immediate
    }

    struct Case: Sendable {
        let clipID: String
        let condition: Condition
        let input: CaptionReplayInput
        let sourceSignalStart: Int
        let sourceSignalEnd: Int
        var id: String { "stress-\(condition.rawValue)-\(clipID)" }
    }

    static func make(corpus: CaptionCorpus, clipID: String, condition: Condition) throws -> Case {
        let original = try corpus.input(for: clipID)
        let pcm = original.blocks.flatMap(\.samples)
        var speech = Array(pcm[original.leadingPaddingSampleCount..<(original.leadingPaddingSampleCount + original.speechSampleCount)])
        var leading = Array(repeating: Float.zero, count: CaptionReplayInput.leadingSilenceSamples)
        switch condition {
        case .quiet:
            speech = speech.map { $0 / 32 } // -30.10 dB
        case .extremeQuiet:
            speech = speech.map { $0 / 1024 } // -60.21 dB; diagnostic only
        case .leadingNoise:
            // Broadband deterministic noise, leading padding only. Peak <= 0.0078125.
            var state: UInt32 = 0x5245414C
            leading = leading.map { _ in
                state = state &* 1_664_525 &+ 1_013_904_223
                return Float(Int32(state >> 16) - 32_768) / 4_194_304
            }
        case .immediate:
            leading = []
            if let first = speech.firstIndex(where: { $0 != 0 }) {
                speech = Array(speech[first...])
            }
        }
        let input = CaptionReplayInput(speech: speech, leading: leading)
        return Case(clipID: clipID, condition: condition, input: input,
                    sourceSignalStart: leading.count, sourceSignalEnd: leading.count + speech.count)
    }

    // A small paired hardware screen; the offline matrix covers every development clip.
    static func deviceCases(corpus: CaptionCorpus) throws -> [Case] {
        try [make(corpus: corpus, clipID: "corpus-fleurs-005", condition: .quiet),
             make(corpus: corpus, clipID: "corpus-media-060", condition: .leadingNoise),
             make(corpus: corpus, clipID: "corpus-fleurs-005", condition: .immediate)]
    }
}
