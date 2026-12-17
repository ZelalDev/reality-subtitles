import CoreML
import Foundation

/// Test-only adapter for the pinned Silero v6 Core ML conversion.
/// One stream owns its LSTM state and context; never share between sessions.
nonisolated final class SileroStreamingVAD {
    static let sampleRate = 16_000
    static let frameSamples = 512
    static let contextSamples = 64
    static let modelName = "silero-vad-unified-v6.0.0"
    static let revision = "b419383c55c110e2c9271fa6ee0ea83d03c70d96"

    enum InputError: Error { case invalidSchema, nonfiniteAudio, finished, invalidOutput }

    struct Frame: Codable, Equatable {
        let startSample: Int
        let endSample: Int // exclusive; final zero padding is not counted
        let probability: Float
        let processingMs: Double
    }

    private let model: MLModel
    private var hidden: MLMultiArray
    private var cell: MLMultiArray
    private var context = [Float](repeating: 0, count: contextSamples)
    private var pending: [Float] = []
    private var cursor = 0
    private var finished = false

    static func loadModel(bundle: Bundle) throws -> MLModel {
        let url = bundle.url(forResource: modelName, withExtension: "mlmodelc")
            ?? bundle.url(forResource: modelName, withExtension: "mlmodelc", subdirectory: "SileroVADModel")
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        return try MLModel(contentsOf: url, configuration: configuration)
    }

    init(model: MLModel) throws {
        self.model = model
        let inputs = model.modelDescription.inputDescriptionsByName
        let outputs = model.modelDescription.outputDescriptionsByName
        let expectedInputs = ["audio_input": [1, 576], "hidden_state": [1, 128], "cell_state": [1, 128]]
        let expectedOutputs = ["vad_output": [1, 1, 1], "new_hidden_state": [1, 128], "new_cell_state": [1, 128]]
        func valid(_ descriptions: [String: MLFeatureDescription], _ expected: [String: [Int]]) -> Bool {
            descriptions.count == expected.count && expected.allSatisfy { name, shape in
                let constraint = descriptions[name]?.multiArrayConstraint
                return constraint?.shape.map(\.intValue) == shape && constraint?.dataType == .float32
            }
        }
        guard valid(inputs, expectedInputs), valid(outputs, expectedOutputs) else { throw InputError.invalidSchema }
        hidden = try Self.zeros([1, 128])
        cell = try Self.zeros([1, 128])
    }

    private static func zeros(_ shape: [Int]) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: .float32)
        for index in 0..<array.count { array[index] = 0 }
        return array
    }

    func consume(_ samples: [Float]) throws -> [Frame] {
        guard !finished else { throw InputError.finished }
        guard samples.allSatisfy(\.isFinite) else { throw InputError.nonfiniteAudio }
        pending.append(contentsOf: samples)
        var frames: [Frame] = []
        var offset = 0
        while pending.count - offset >= Self.frameSamples {
            let end = offset + Self.frameSamples
            frames.append(try predict(Array(pending[offset..<end]), validSamples: Self.frameSamples))
            offset = end
        }
        if offset > 0 { pending.removeFirst(offset) }
        return frames
    }

    func finish() throws -> [Frame] {
        guard !finished else { throw InputError.finished }
        finished = true
        guard !pending.isEmpty else { return [] }
        let count = pending.count
        let frame = pending + Array(repeating: Float.zero, count: Self.frameSamples - count)
        pending.removeAll()
        return [try predict(frame, validSamples: count)]
    }

    private func predict(_ frame: [Float], validSamples: Int) throws -> Frame {
        let clock = ContinuousClock()
        let start = clock.now
        let waveform = try Self.zeros([1, Self.contextSamples + Self.frameSamples])
        for (index, sample) in (context + frame).enumerated() { waveform[index] = NSNumber(value: sample) }
        let features = try MLDictionaryFeatureProvider(dictionary: [
            "audio_input": MLFeatureValue(multiArray: waveform),
            "hidden_state": MLFeatureValue(multiArray: hidden),
            "cell_state": MLFeatureValue(multiArray: cell)
        ])
        let prediction = try model.prediction(from: features)
        guard let probability = prediction.featureValue(for: "vad_output")?.multiArrayValue?[0].floatValue,
              probability.isFinite, (0...1).contains(probability),
              let nextHidden = prediction.featureValue(for: "new_hidden_state")?.multiArrayValue,
              let nextCell = prediction.featureValue(for: "new_cell_state")?.multiArrayValue,
              nextHidden.count == 128, nextCell.count == 128 else { throw InputError.invalidOutput }
        hidden = nextHidden
        cell = nextCell
        context = Array(frame.suffix(Self.contextSamples))
        let lower = cursor
        cursor += validSamples
        let elapsed = start.duration(to: clock.now).secondsValue * 1000
        return Frame(startSample: lower, endSample: cursor, probability: probability, processingMs: elapsed)
    }
}
