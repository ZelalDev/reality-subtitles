import AVFoundation
import CryptoKit
import Foundation
@testable import RealitySubtitles

/// Experimental causal block gain. No sample removal, no denoising claim.
/// A 100 ms replay block is buffered by the existing feeder, not by this policy.
nonisolated struct CaptionBlockGain {
    enum Policy: String, Sendable { case baseline, boundedGain }
    static let targetRMS = 0.05
    static let maxGain = 128.0
    static let peakCeiling = 0.90
    static let minimumRMS = 0.00001
    static let rampSamples = 160

    struct Result {
        let samples: [Float]
        let inputRMS: Double
        let inputPeak: Double
        let startGain: Double
        let targetGain: Double
    }
    let policy: Policy
    private var previousGain = 1.0
    init(policy: Policy) { self.policy = policy }

    mutating func process(_ samples: [Float]) throws -> Result {
        guard !samples.isEmpty, samples.allSatisfy({ $0.isFinite && (-1...1).contains($0) }) else {
            throw AppleSpeechInput.FormatError.conversion
        }
        let rms = sqrt(samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count))
        let peak = samples.reduce(0.0) { max($0, abs(Double($1))) }
        if policy == .baseline {
            return .init(samples: samples, inputRMS: rms, inputPeak: peak, startGain: 1, targetGain: 1)
        }
        // Do not attenuate existing near-full-scale input; never increase its peak.
        let peakLimit = peak > 0 ? max(1, Self.peakCeiling / peak) : Self.maxGain
        let desired = rms >= Self.minimumRMS ? max(1, min(Self.maxGain, Self.targetRMS / rms, peakLimit)) : 1
        // On a sudden loud block immediately cap old gain before smoothing.
        let start = min(previousGain, peakLimit)
        let output = samples.enumerated().map { index, sample in
            let fraction = min(1, Double(index + 1) / Double(Self.rampSamples))
            let gain = start + (desired - start) * fraction
            return Float(Double(sample) * gain)
        }
        previousGain = desired
        return .init(samples: output, inputRMS: rms, inputPeak: peak, startGain: start, targetGain: desired)
    }
}

/// Serial audit of actual converter output. The conditioner and hash state
/// belong to this lock; only the replay feeder calls process/record.
nonisolated final class CaptionAcousticProbe: @unchecked Sendable {
    struct Block: Codable, Sendable {
        let index: Int
        let sampleCount: Int
        let inputRMS: Double
        let inputPeak: Double
        let startGain: Double
        let targetGain: Double
        let conditionedRMS: Double
        let conditionedPeak: Double
        let originalNonzero: Int
        let originalNonzeroToInt16Zero: Int
        let originalZeroToInt16Nonzero: Int
        let int16RailSamples: Int
        let quantizationSquaredError: Double
        let processingMs: Double
    }

    struct Snapshot: Codable, Sendable {
        let conditionedPCMHash: String
        let analyzerPCM16Hash: String
        let analyzerPCM16: Data?
        let blocks: [Block]
    }

    private let lock = NSLock()
    private let retainPCM: Bool
    private var conditioner: CaptionBlockGain
    private var conditionedHash = SHA256()
    private var int16Hash = SHA256()
    private var int16PCM = Data()
    private var blocks: [Block] = []
    init(policy: CaptionBlockGain.Policy, retainPCM: Bool = true) {
        conditioner = CaptionBlockGain(policy: policy)
        self.retainPCM = retainPCM
    }

    func process(_ samples: [Float], index: Int, adapter: AppleSpeechInput) throws -> AVAudioPCMBuffer {
        try lock.withLock {
            let clock = ContinuousClock()
            let start = clock.now
            let result = try conditioner.process(samples)
            let processingMs = start.duration(to: clock.now).secondsValue * 1000
            let output = try adapter.convertPCM(result.samples)
            guard output.format.commonFormat == .pcmFormatInt16,
                  output.format.sampleRate == 16_000, output.format.channelCount == 1,
                  Int(output.frameLength) == samples.count,
                  let channel = output.int16ChannelData?[0] else {
                throw AppleSpeechInput.FormatError.conversion
            }
            let bits = result.samples.map { $0.bitPattern.littleEndian }
            bits.withUnsafeBytes { conditionedHash.update(data: Data($0)) }
            let quantized = Array(UnsafeBufferPointer(start: channel, count: samples.count))
            let pcm = quantized.map(\.littleEndian)
            pcm.withUnsafeBytes { bytes in
                let data = Data(bytes)
                int16Hash.update(data: data)
                if retainPCM { int16PCM.append(data) }
            }
            var nonzero = 0, lost = 0, created = 0, rails = 0
            var squaredError = 0.0
            for i in samples.indices {
                let q = quantized[i]
                if samples[i] != 0 { nonzero += 1; if q == 0 { lost += 1 } }
                else if q != 0 { created += 1 }
                if q == .min || q == .max { rails += 1 }
                let error = Double(q) / 32768 - Double(result.samples[i])
                squaredError += error * error
            }
            blocks.append(.init(index: index, sampleCount: samples.count, inputRMS: result.inputRMS,
                inputPeak: result.inputPeak, startGain: result.startGain, targetGain: result.targetGain,
                conditionedRMS: sqrt(result.samples.reduce(0.0) { $0 + Double($1)*Double($1) } / Double(samples.count)),
                conditionedPeak: result.samples.reduce(0.0) { max($0, abs(Double($1))) },
                originalNonzero: nonzero, originalNonzeroToInt16Zero: lost, originalZeroToInt16Nonzero: created,
                int16RailSamples: rails, quantizationSquaredError: squaredError, processingMs: processingMs))
            return output
        }
    }

    func snapshot() -> Snapshot {
        lock.withLock {
            Snapshot(conditionedPCMHash: conditionedHash.finalize().map { String(format: "%02x", $0) }.joined(),
                     analyzerPCM16Hash: int16Hash.finalize().map { String(format: "%02x", $0) }.joined(),
                     analyzerPCM16: retainPCM ? int16PCM : nil, blocks: blocks)
        }
    }
}
