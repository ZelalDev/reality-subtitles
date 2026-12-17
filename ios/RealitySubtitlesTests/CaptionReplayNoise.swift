import Foundation

// Reproducible broadband stress input, not a recording of an actual noisy environment.
// SNR is measured across the original recording, excluding replay padding.
enum CaptionReplayNoise {
    static let snrDB = 10.0
    static let seed: UInt64 = 0x5245414C495459

    static func mix(_ speech: [Float]) -> [Float] {
        guard !speech.isEmpty else { return speech }
        var state = seed
        var noise = speech.map { _ -> Double in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 32) / Double(UInt32.max) * 2 - 1
        }
        let mean = noise.reduce(0, +) / Double(noise.count)
        noise = noise.map { $0 - mean }
        let signalPower = speech.reduce(0.0) { $0 + Double($1) * Double($1) }
        let noisePower = noise.reduce(0.0) { $0 + $1 * $1 }
        guard signalPower > 0, noisePower > 0 else { return speech }
        let gain = sqrt(signalPower / noisePower / pow(10, snrDB / 10))
        let mixed = zip(speech, noise).map { Double($0) + $1 * gain }
        let peak = mixed.reduce(0.0) { max($0, abs($1)) }
        // Uniform attenuation preserves SNR without clipping.
        let scale = min(1, 0.99 / peak)
        return mixed.map { Float($0 * scale) }
    }
}
