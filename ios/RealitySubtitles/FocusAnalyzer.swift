import AVFoundation
import Vision

// Keep camera delivery independent of the slower landmark analysis.
nonisolated final class FocusAnalyzer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let send: (@Sendable (FocusFrame) -> Void)?
    private weak var movie: CaptionMovie?
    private let vision = DispatchQueue(label: "RealitySubtitles.landmarks", qos: .userInitiated)
    private let available = DispatchSemaphore(value: 1)
    private struct Frame: @unchecked Sendable { let buffer: CVPixelBuffer }
    private var last = -Double.infinity
    init(send: (@Sendable (FocusFrame) -> Void)?, movie: CaptionMovie?) {
        self.send = send
        self.movie = movie
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let time = sampleBuffer.presentationTimeStamp.seconds
        guard time.isFinite, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        movie?.appendVideo(buffer, time: time)
        guard let send, time - last >= 0.125 || time < last,
              available.wait(timeout: .now()) == .success else { return }
        last = time
        let frame = Frame(buffer: buffer)
        vision.async { [available] in
            defer { available.signal() }
            Self.analyze(frame.buffer, time: time, send: send)
        }
    }

    private static func analyze(_ buffer: CVPixelBuffer, time: Double, send: (FocusFrame) -> Void) {
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        let request = VNDetectFaceLandmarksRequest()
        do {
            try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([request])
        } catch {
            send(FocusFrame(size: size, time: time, detections: []))
            return
        }
        let detections = (request.results ?? []).compactMap { face -> FocusFrame.Detection? in
            let box = face.boundingBox
            guard box.width * size.width >= 40, box.height > 0 else { return nil }
            func pixels(_ lip: VNFaceLandmarkRegion2D?) -> [CGPoint] {
                guard let lip else { return [] }
                return lip.normalizedPoints.map {
                    CGPoint(x: CGFloat($0.x) * box.width * size.width, y: CGFloat($0.y) * box.height * size.height)
                }
            }
            let opening = LipMotion.opening(outer: pixels(face.landmarks?.outerLips),
                                           inner: pixels(face.landmarks?.innerLips))
            return .init(box: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height),
                         opening: opening)
        }
        send(FocusFrame(size: size, time: time, detections: detections))
    }
}
