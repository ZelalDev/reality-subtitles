import Foundation

enum CaptionVADProbe {
    struct Case: Sendable {
        let id: String
        let clipID: String?
        let input: CaptionReplayInput
        // Only digitally constructed padding/controls are known non-speech.
        let nonSpeechRanges: [Range<Int>]
    }

    struct Observation: Codable, Sendable {
        let speechDetected: Bool
        let startSample: Int?
        let endSample: Int?
        let receivedAtSeconds: Double
    }

    static func padding(_ input: CaptionReplayInput) -> [Range<Int>] {
        [0..<input.leadingPaddingSampleCount,
         (input.sampleCount - input.trailingPaddingSampleCount)..<input.sampleCount].filter { !$0.isEmpty }
    }

    static func cases(corpus: CaptionCorpus) throws -> [Case] {
        let clean = try corpus.input(for: "corpus-fleurs-005")
        let stress = try CaptionOnsetStress.deviceCases(corpus: corpus)
        let source = clean.blocks.flatMap(\.samples)
        let speech = Array(source[clean.leadingPaddingSampleCount..<(clean.leadingPaddingSampleCount + clean.speechSampleCount)])
        let mixed = CaptionReplayInput(speech: CaptionReplayNoise.mix(speech))
        let silent = CaptionReplayInput(speech: Array(repeating: 0, count: 48_000), leading: [], trailing: [])
        var state: UInt32 = 0x5245414C
        let noise = (0..<48_000).map { _ -> Float in
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(Int32(state >> 16) - 32_768) / 4_194_304
        }
        let noiseOnly = CaptionReplayInput(speech: noise, leading: [], trailing: [])
        return [Case(id: "vad-clean", clipID: "corpus-fleurs-005", input: clean, nonSpeechRanges: padding(clean))]
            + stress.map { Case(id: "vad-" + $0.condition.rawValue, clipID: $0.clipID, input: $0.input, nonSpeechRanges: padding($0.input)) }
            + [Case(id: "vad-mixedNoise", clipID: "corpus-fleurs-005", input: mixed, nonSpeechRanges: padding(mixed)),
               Case(id: "vad-silenceOnly", clipID: nil, input: silent, nonSpeechRanges: [0..<silent.sampleCount]),
               Case(id: "vad-noiseOnly", clipID: nil, input: noiseOnly, nonSpeechRanges: [0..<noiseOnly.sampleCount])]
    }
}
