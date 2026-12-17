import Foundation

// Experimental one-shot onset gate, not a speech classifier. Once open, even
// pauses and low-energy samples pass through unchanged. Keep a short pre-roll
// and only omit a very low-amplitude prefix; do not delete recognized words.
nonisolated final class AppleSpeechOnsetGate: @unchecked Sendable {
    static let amplitudeThreshold: Float = 0.001 // -60 dBFS peak amplitude
    static let preRollSamples = 1_600 // 100 ms at the shared 16 kHz rate

    enum Policy: String, Sendable {
        case amplitude = "onsetGate-v1"
        case digitalSilenceOnly = "onsetGate-zeroOnly-v2"
    }
    let policy: Policy

    init(policy: Policy = .amplitude) { self.policy = policy }

    private func isOnset(_ sample: Float) -> Bool {
        switch policy {
        case .amplitude: !sample.isFinite || abs(sample) >= Self.amplitudeThreshold
        case .digitalSilenceOnly: sample != 0 // Includes nonfinite data; never silently discard it.
        }
    }

    struct Snapshot: Sendable, Equatable {
        let inputSamples: Int
        let forwardedSamples: Int
        let analyzerStartSample: Int?
        let bufferedSamples: Int
        var omittedPrefixSamples: Int { analyzerStartSample ?? inputSamples - bufferedSamples }
    }

    private let lock = NSLock()
    private var pending: [Float] = []
    private var inputSamples = 0
    private var forwardedSamples = 0
    private var analyzerStartSample: Int?

    func consume(_ samples: [Float]) -> [Float] {
        lock.withLock {
            let previous = inputSamples
            inputSamples += samples.count
            if analyzerStartSample != nil {
                forwardedSamples += samples.count
                return samples
            }
            // Nonfinite data must not be treated as silence or silently discarded.
            guard let onset = samples.firstIndex(where: isOnset) else {
                pending = Array((pending + samples.suffix(Self.preRollSamples)).suffix(Self.preRollSamples))
                return []
            }
            let prefix = Array((pending + samples.prefix(onset).suffix(Self.preRollSamples)).suffix(Self.preRollSamples))
            analyzerStartSample = previous + onset - prefix.count
            let output = prefix + samples[onset...]
            forwardedSamples += output.count
            pending.removeAll()
            return output
        }
    }

    func snapshot() -> Snapshot {
        lock.withLock {
            Snapshot(inputSamples: inputSamples, forwardedSamples: forwardedSamples,
                     analyzerStartSample: analyzerStartSample, bufferedSamples: pending.count)
        }
    }

    // Analyzer timestamps start at the first forwarded sample. Rebase them to
    // the original capture/replay timeline; nil until the analyzer has audio.
    func originalRange(_ range: Range<Int>) -> Range<Int>? {
        lock.withLock {
            guard let offset = analyzerStartSample else { return nil }
            return (range.lowerBound + offset)..<(range.upperBound + offset)
        }
    }
}
