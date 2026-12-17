import Foundation
import CryptoKit

/// One-shot experimental gate. Only exact digital-zero prefix samples may
/// be dropped. VAD may shorten the wait, never authorize discarding content.
/// The serial lock owns both pending PCM and the optional predictor.
nonisolated final class SafeVADOnsetGate: @unchecked Sendable {
    static let preRollSamples = 1_600
    static let waitBudgetSamples = 1_600
    static let threshold: Float = 0.3

    enum Reason: String, Codable, Sendable { case voice, budget, predictorFailure, endOfInput, digitalSilenceOnly }
    struct Snapshot: Codable, Sendable {
        let inputSamples: Int
        let forwardedSamples: Int
        let analyzerStartSample: Int?
        let firstNonzeroSample: Int?
        let openedAtInputSample: Int?
        let reason: Reason?
        let bufferedSamples: Int
        let peakRetainedSamples: Int
        let predictorCalls: Int
    }

    private let lock = NSLock()
    private let predict: ([Float]) throws -> Bool
    private var pending: [Float] = []
    private var inputSamples = 0
    private var forwardedSamples = 0
    private var analyzerStartSample: Int?
    private var firstNonzero: Int?
    private var openedAt: Int?
    private var reason: Reason?
    private var peakRetained = 0
    private var predictorCalls = 0
    private var predictorFailed = false

    init(predict: @escaping ([Float]) throws -> Bool) {
        self.predict = predict
    }

    func consume(_ samples: [Float], isLast: Bool = false) -> [Float] {
        lock.withLock {
            let previous = inputSamples
            inputSamples += samples.count
            if analyzerStartSample != nil {
                forwardedSamples += samples.count
                return samples
            }
            let nonzero = samples.firstIndex { $0 != 0 }
            if firstNonzero == nil {
                guard let nonzero else {
                    // Only zero samples can be omitted. A detector error disables waiting
                    // when content next arrives; it never permits suppressing that content.
                    if !predictorFailed && !samples.isEmpty {
                        predictorCalls += 1
                        do { _ = try predict(samples) } catch { predictorFailed = true }
                    }
                    pending = Array((pending + samples.suffix(Self.preRollSamples)).suffix(Self.preRollSamples))
                    if isLast { pending.removeAll(); reason = .digitalSilenceOnly }
                    peakRetained = max(peakRetained, pending.count)
                    return []
                }
                firstNonzero = previous + nonzero
                let prefix = Array((pending + samples.prefix(nonzero).suffix(Self.preRollSamples)).suffix(Self.preRollSamples))
                pending = prefix + samples[nonzero...]
            } else {
                pending += samples
            }

            // If prediction throws, release all held content in the current delivery.
            var positive = false
            if !predictorFailed && !samples.isEmpty {
                predictorCalls += 1
                do { positive = try predict(samples) } catch { predictorFailed = true }
            }
            let opening: Reason?
            if predictorFailed { opening = .predictorFailure }
            else if positive { opening = .voice }
            else if let firstNonzero, inputSamples - firstNonzero >= Self.waitBudgetSamples { opening = .budget }
            else if isLast { opening = .endOfInput }
            else { opening = nil }

            guard let opening else {
                peakRetained = max(peakRetained, pending.count)
                return []
            }
            analyzerStartSample = inputSamples - pending.count
            openedAt = inputSamples
            reason = opening
            let output = pending
            forwardedSamples += output.count
            pending.removeAll()
            return output
        }
    }

    func snapshot() -> Snapshot {
        lock.withLock {
            Snapshot(inputSamples: inputSamples, forwardedSamples: forwardedSamples,
                     analyzerStartSample: analyzerStartSample, firstNonzeroSample: firstNonzero,
                     openedAtInputSample: openedAt, reason: reason, bufferedSamples: pending.count,
                     peakRetainedSamples: peakRetained, predictorCalls: predictorCalls)
        }
    }

    func originalRange(_ range: Range<Int>) -> Range<Int>? {
        lock.withLock {
            analyzerStartSample.map { (range.lowerBound + $0)..<(range.upperBound + $0) }
        }
    }
}

/// Hashes the actual Float32 buffers submitted before format conversion.
nonisolated final class SafeOnsetForwardTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var hash = SHA256()
    private var count = 0
    private var firstAt: Double?

    func record(_ samples: [Float], at time: Double) {
        lock.withLock {
            if firstAt == nil { firstAt = time }
            count += samples.count
            let bits = samples.map { $0.bitPattern.littleEndian }
            bits.withUnsafeBytes { hash.update(data: Data($0)) }
        }
    }

    struct Snapshot: Codable, Sendable {
        let forwardedSamples: Int
        let forwardedPCMHash: String
        let firstForwardedAtSeconds: Double?
    }

    func snapshot() -> Snapshot {
        lock.withLock {
            Snapshot(forwardedSamples: count,
                forwardedPCMHash: hash.finalize().map { String(format: "%02x", $0) }.joined(),
                firstForwardedAtSeconds: firstAt)
        }
    }
}
