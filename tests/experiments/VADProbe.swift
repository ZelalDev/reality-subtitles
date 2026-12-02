import Foundation
import AVFoundation

// Mac-only comparison. Compile alongside the pinned SileroVAD.swift.
@main
struct VADProbe {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else {
            throw NSError(domain: "Expected compiled model and mono 16 kHz WAV", code: 1)
        }
        let model = try SileroVAD(modelURL: URL(fileURLWithPath: CommandLine.arguments[1]))
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: CommandLine.arguments[2]))
        guard file.processingFormat.sampleRate == 16000, file.processingFormat.channelCount == 1,
              file.length > 0, file.length <= 16000 * 60,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.length)) else {
            throw NSError(domain: "Expected up to one minute of 16 kHz mono", code: 2)
        }
        try file.read(into: buffer)
        let speech = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        var state: UInt32 = 123
        let noise = speech.map { _ -> Float in
            state = state &* 1664525 &+ 1013904223
            return (Float(state) / Float(UInt32.max) - 0.5) * 0.08
        }
        for (name, signal) in [("speech", speech), ("noise", noise), ("mixture", zip(speech, noise).map(+))] {
            // Match the pinned capture gate with 100 ms frames and a 20-frame noise floor.
            var history: [Float] = []
            var energyFrames = 0
            var energyPositive = 0
            for start in stride(from: 0, to: signal.count, by: 1600) {
                let frame = signal[start..<min(start + 1600, signal.count)]
                let rms = sqrt(frame.reduce(0) { $0 + $1 * $1 } / Float(frame.count))
                let floorDB = 20 * log10(max(1e-8, history.min() ?? .infinity))
                let relative = (20 * log10(rms) - floorDB) / -floorDB
                if relative > 0.3 { energyPositive += 1 }
                history.append(rms)
                if history.count > 20 { history.removeFirst() }
                energyFrames += 1
            }
            print(name, "energy-positive", energyPositive, "/", energyFrames)
            model.reset()
            var positive = 0
            var frames = 0
            let padded = Array(repeating: Float.zero, count: 64) + signal
            let clock = ContinuousClock()
            let elapsed = try clock.measure {
                for start in stride(from: 0, through: padded.count - 576, by: 512) {
                    if try model.isSpeech(Array(padded[start..<start + 576])) { positive += 1 }
                    frames += 1
                }
            }
            print(name, positive, "/", frames, "speech-positive frames;", elapsed)
        }
    }
}
