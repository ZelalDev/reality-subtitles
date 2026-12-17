import AVFoundation
import Accelerate
import WhisperKit

// One tap supplies the level meter and the original 16 kHz mono audio pipeline.
nonisolated private final class StereoTap: @unchecked Sendable {
    private let lock = NSLock()
    private var meter = SoundDirection()
    private let mono: AVAudioFormat
    private let converter: AVAudioConverter
    private weak var processor: AudioProcessor?

    init?(format: AVAudioFormat, processor: AudioProcessor) {
        guard format.channelCount == 2, !format.isInterleaved, format.commonFormat == .pcmFormatFloat32,
              format.sampleRate > 0,
              let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1),
              let target = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
              let converter = AVAudioConverter(from: mono, to: target) else { return nil }
        self.mono = mono
        self.converter = converter
        self.processor = processor
    }

    func side(at time: Double) -> SoundSide? { lock.withLock { meter.side(at: time) } }

    func consume(_ incoming: AVReadOnlyAudioPCMBuffer) {
        let buffer = AVAudioPCMBuffer(copying: incoming)
        let count = buffer.frameLength
        guard let processor, count > 0, buffer.format.channelCount == 2,
              !buffer.format.isInterleaved, let channels = buffer.floatChannelData,
              let mix = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: count),
              let out = mix.floatChannelData?[0] else { return }
        mix.frameLength = count
        let n = vDSP_Length(count)
        var left: Float = 0, right: Float = 0
        vDSP_measqv(channels[0], 1, &left, n)
        vDSP_measqv(channels[1], 1, &right, n)
        let time = ProcessInfo.processInfo.systemUptime
        lock.withLock {
            meter.update(leftPower: Double(left), rightPower: Double(right),
                         seconds: Double(count)/mono.sampleRate, now: time)
        }
        var half: Float = 0.5
        vDSP_vadd(channels[0], 1, channels[1], 1, out, 1, n)
        vDSP_vsmul(out, 1, &half, out, 1, n)
        guard let pcm = try? AudioProcessor.resampleBuffer(mix, with: converter), pcm.frameLength > 0 else { return }
        processor.processBuffer(AudioProcessor.convertBufferToArray(buffer: pcm))
    }
}

@MainActor
final class StereoCapture {
    private let session = AVAudioSession.sharedInstance()
    private var tap: StereoTap?
    private var restore: (() -> Void)?

    func start(_ processor: AudioProcessor, callback: @escaping ([Float]) -> Void) -> Bool {
        do {
            try processor.setupAudioSessionForDevice()
            guard let mic = session.currentRoute.inputs.first, mic.portType == .builtInMic,
                  let source = mic.dataSources?.first(where: {
                      $0.orientation == .back && $0.supportedPolarPatterns?.contains(.stereo) == true
                  }) else { return false }

            let oldPattern = source.preferredPolarPattern
            let oldSource = mic.preferredDataSource
            let oldOrientation = session.preferredInputOrientation
            restore = { [session] in
                try? source.setPreferredPolarPattern(oldPattern)
                try? mic.setPreferredDataSource(oldSource)
                try? session.setPreferredInputOrientation(oldOrientation)
            }
            try source.setPreferredPolarPattern(.stereo)
            try session.setPreferredInputOrientation(.portrait)
            try mic.setPreferredDataSource(source)
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard validRoute, let analyzer = StereoTap(format: format, processor: processor) else {
                reset()
                return false
            }
            processor.audioBufferCallback = callback
            try input.installAudioTap(onBus: 0, bufferSize: AVAudioFrameCount(processor.minBufferLength),
                                      format: format) { buffer, _ in analyzer.consume(buffer) }
            processor.audioEngine = engine
            engine.prepare()
            try engine.start()
            tap = analyzer
            return true
        } catch {
            processor.stopRecording()
            reset()
            return false
        }
    }

    private var validRoute: Bool {
        session.currentRoute.inputs.first?.portType == .builtInMic &&
        session.inputOrientation == .portrait && session.inputNumberOfChannels == 2 &&
        session.inputDataSource?.selectedPolarPattern == .stereo
    }

    var available: Bool { tap != nil && validRoute }

    func side(at time: Double) -> SoundSide? {
        guard let tap, validRoute else { return nil }
        return tap.side(at: time)
    }

    func reset() {
        tap = nil
        restore?()
        restore = nil
    }
}
