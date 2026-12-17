import AVFoundation
import CoreImage
import UIKit

// The audio engine already supplies mono Float32 PCM at 16 kHz. Reuse it instead
// of opening a second microphone or changing the speech session's audio route.
nonisolated final class CaptionMovie: @unchecked Sendable {
    private let queue = DispatchQueue(label: "RealitySubtitles.movie", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 2)
    private let writer: AVAssetWriter
    private let sound: AVAssetWriterInput.SampleBufferReceiver
    private let pixels: AVAssetWriterInput.PixelBufferReceiver
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let format: CMAudioFormatDescription
    private var origin: Double?
    private var sampleCount: Int64 = 0
    private var lastVideo = -Double.infinity
    private var overlay: CIImage?
    private var progress = MovieProgress()
    private var closed = false
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CaptionMovies", isDirectory: true)
    let url: URL

    init() throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        guard let pcm = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000,
                                      channels: 1, interleaved: true) else { throw CocoaError(.fileWriteUnknown) }
        format = pcm.formatDescription
        let base = Self.folder.appendingPathComponent("Reality-\(UUID().uuidString.prefix(8))")
        let mp4 = try AVAssetWriter(outputURL: base.appendingPathExtension("mp4"), fileType: .mp4)
        let aac: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000,
                                 AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48000]
        let audio: AVAssetWriterInput
        if mp4.canApply(outputSettings: aac, forMediaType: .audio) {
            writer = mp4
            audio = AVAssetWriterInput(mediaType: .audio, outputSettings: aac, sourceFormatHint: format)
        } else {
            // Preserve sound even on systems with no AAC encoder.
            writer = try AVAssetWriter(outputURL: base.appendingPathExtension("mov"), fileType: .mov)
            audio = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: format)
        }
        url = writer.outputURL
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 720, AVVideoHeightKey: 1280,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 3_000_000,
                                             AVVideoAllowFrameReorderingKey: false] as [String: Any]
        ])
        var attributes = CVPixelBufferCreationAttributes(pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA),
                                                         size: .init(width: 720, height: 1280))
        attributes.backing = .ioSurface
        guard writer.canAdd(video) else { throw CocoaError(.fileWriteUnknown) }
        pixels = writer.inputPixelBufferReceiver(for: video, pixelBufferAttributes: attributes)
        guard writer.canAdd(audio) else { throw CocoaError(.fileWriteUnknown) }
        sound = writer.inputReceiver(for: audio)
        // Preserve independently readable fragments if finalization is interrupted.
        writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
        do {
            try writer.start()
        } catch {
            try? FileManager.default.removeItem(at: url)
            if (error as? AVError)?.code == .encoderNotFound { throw MovieProgress.Issue.encoder }
            throw error
        }
        writer.startSession(atSourceTime: .zero)
    }

    func checkProgress(since started: TimeInterval) async -> MovieProgress.Issue? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard !closed else { continuation.resume(returning: nil); return }
                let issue = progress.check(started: started, now: ProcessInfo.processInfo.systemUptime,
                                           writing: writer.status == .writing)
                continuation.resume(returning: issue)
            }
        }
    }

    func appendAudio(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        let start = CMClockGetTime(CMClockGetHostTimeClock()).seconds - Double(samples.count)/16000
        queue.async { [self] in
            guard !closed, progress.issue == nil else { return }
            if origin == nil { origin = start }
            let pts = CMTime(value: sampleCount, timescale: 16000)
            guard writer.status == .writing,
                  let buffer = Self.audioBuffer(samples, format: format, time: pts) else { progress.fail(.writer); return }
            let ready = CMReadySampleBuffer(unsafeBuffer: buffer)
            // Bounded retry on the writer queue only. Never block the microphone callback.
            do {
                for attempt in 0...5 {
                    if try sound.appendImmediately(ready) {
                        sampleCount += Int64(samples.count)
                        progress.wroteAudio(at: ProcessInfo.processInfo.systemUptime)
                        return
                    }
                    if attempt < 5 { Thread.sleep(forTimeInterval: 0.004) }
                }
                progress.fail(.audio)
            } catch { progress.fail(.writer) }
        }
    }

    static func audioBuffer(_ samples: [Float], format: CMAudioFormatDescription, time: CMTime) -> CMSampleBuffer? {
        let bytes = samples.count * MemoryLayout<Float>.stride
        var block: CMBlockBuffer?
        guard bytes > 0, CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil,
            blockLength: bytes, blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
            dataLength: bytes, flags: 0, blockBufferOut: &block) == noErr, let block else { return nil }
        let result = samples.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block,
                                          offsetIntoDestination: 0, dataLength: bytes)
        }
        guard result == noErr else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 16000),
                                        presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var stride = MemoryLayout<Float>.stride
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format,
            sampleCount: samples.count, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &stride, sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }

    @MainActor func caption(_ text: String, appearance: CaptionAppearance) {
        guard !text.isEmpty else { queue.async { self.overlay = nil }; return }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let label = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: appearance.size * 1.8, weight: .medium),
            .foregroundColor: UIColor.white, .paragraphStyle: style
        ])
        let rect = label.boundingRect(with: CGSize(width: 636, height: 1100),
                                     options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).integral
        let size = CGSize(width: rect.width + 36, height: rect.height + 20)
        let options = UIGraphicsImageRendererFormat()
        options.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: options).image { _ in
            UIColor.black.withAlphaComponent(appearance.opacity).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 10).fill()
            label.draw(with: CGRect(x: 18, y: 10, width: rect.width, height: rect.height),
                       options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        let cg = image.cgImage
        queue.async { [self] in
            overlay = cg.map { CIImage(cgImage: $0).transformed(by: .init(translationX: floor((720-size.width)/2), y: 112)) }
        }
    }

    private struct Frame: @unchecked Sendable { let buffer: CVPixelBuffer }

    func appendVideo(_ buffer: CVPixelBuffer, time: Double) {
        guard time.isFinite, slots.wait(timeout: .now()) == .success else { return }
        let frame = Frame(buffer: buffer)
        queue.async { [self] in
            defer { slots.signal() }
            guard !closed, progress.issue == nil, let origin, time >= origin, time - lastVideo >= 1.0/31,
                  let pool = pixels.pixelBufferPool else { return }
            autoreleasepool {
                guard let output = try? pool.makeMutablePixelBuffer() else { return }
                let source = CIImage(cvPixelBuffer: frame.buffer)
                let scale = max(720/source.extent.width, 1280/source.extent.height)
                let scaled = source.transformed(by: .init(scaleX: scale, y: scale))
                let crop = scaled.transformed(by: .init(translationX: 360-scaled.extent.midX, y: 640-scaled.extent.midY))
                output.withUnsafeBuffer { context.render(overlay?.composited(over: crop) ?? crop, to: $0) }
                let pts = CMTime(seconds: time - origin, preferredTimescale: 60000)
                do {
                    if try pixels.appendImmediately(CVReadOnlyPixelBuffer(output), with: pts) {
                        lastVideo = time
                        progress.wroteVideo(at: ProcessInfo.processInfo.systemUptime)
                    }
                } catch { progress.fail(.writer) }
            }
        }
    }

    struct Result: Sendable {
        let url: URL?
        let issue: MovieProgress.Issue?
    }

    func finish(_ completion: @escaping @Sendable (Result) -> Void) {
        queue.async { [self] in
            guard !closed else { completion(Result(url: nil, issue: .writer)); return }
            closed = true
            guard progress.hasBothTracks else {
                if writer.status == .writing { writer.cancelWriting() }
                try? FileManager.default.removeItem(at: url)
                completion(Result(url: nil, issue: progress.issue ?? (sampleCount == 0 ? .audio : .video)))
                return
            }
            // An input stall can leave a perfectly usable prefix. Close both
            // tracks even when the monitor has already stopped accepting data.
            guard writer.status == .writing else {
                validateFile(issue: progress.issue ?? .writer, completion: completion)
                return
            }
            if progress.issue != nil, let origin {
                // Don't export seconds of frozen video or silence while waiting for the stall timeout.
                let commonEnd = min(Double(sampleCount) / 16000, lastVideo - origin + 1.0 / 30)
                if commonEnd > 0 {
                    writer.endSession(atSourceTime: CMTime(seconds: commonEnd, preferredTimescale: 60000))
                }
            }
            pixels.finish()
            sound.finish()
            writer.finishWriting { [self] in
                let issue = progress.issue ?? (writer.status == .completed ? nil : .writer)
                validateFile(issue: issue, completion: completion)
            }
        }
    }

    private func validateFile(issue: MovieProgress.Issue?, completion: @escaping @Sendable (Result) -> Void) {
        let file = url
        Task {
            let asset = AVURLAsset(url: file)
            do {
                let (playable, duration, tracks) = try await asset.load(.isPlayable, .duration, .tracks)
                guard playable, duration.isNumeric, duration.seconds > 0,
                      let video = tracks.first(where: { $0.mediaType == .video }),
                      let audio = tracks.first(where: { $0.mediaType == .audio }),
                      try await video.load(.timeRange).duration.seconds > 0,
                      try await audio.load(.timeRange).duration.seconds > 0 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                completion(Result(url: file, issue: issue))
            } catch {
                try? FileManager.default.removeItem(at: file)
                completion(Result(url: nil, issue: issue ?? .writer))
            }
        }
    }
}
