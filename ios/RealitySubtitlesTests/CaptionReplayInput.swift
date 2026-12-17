import Foundation

struct CaptionReplayInput: Sendable {
    static let sampleRate = 16_000
    static let blockSize = 1_600
    static let leadingSilenceSamples = sampleRate
    static let trailingSilenceSamples = 4 * sampleRate

    struct Block: Sendable {
        let index: Int
        let endSample: Int
        let samples: [Float]

        var deliveryOffset: Duration {
            // Each deadline represents the capture time of the last sample in the block.
            .nanoseconds(Int64(endSample) * 1_000_000_000 / Int64(CaptionReplayInput.sampleRate))
        }
    }

    struct Delivery: Sendable {
        let planned: Double
        let actual: Double
        let accepted: Bool
        let caughtUp: Bool
    }

    let speechSampleCount: Int
    let leadingPaddingSampleCount: Int
    let trailingPaddingSampleCount: Int
    let leadingSilenceSampleCount: Int
    let trailingSilenceSampleCount: Int
    let blocks: [Block]
    var sampleCount: Int { blocks.last?.endSample ?? 0 }
    var duration: Duration { blocks.last?.deliveryOffset ?? .zero }

    init(speech: [Float], leading: [Float] = Array(repeating: 0, count: Self.leadingSilenceSamples),
         trailing: [Float] = Array(repeating: 0, count: Self.trailingSilenceSamples)) {
        speechSampleCount = speech.count
        leadingPaddingSampleCount = leading.count
        trailingPaddingSampleCount = trailing.count
        leadingSilenceSampleCount = leading.allSatisfy { $0 == 0 } ? leading.count : 0
        trailingSilenceSampleCount = trailing.allSatisfy { $0 == 0 } ? trailing.count : 0
        let pcm = leading + speech + trailing
        blocks = stride(from: 0, to: pcm.count, by: Self.blockSize).enumerated().map { index, start in
            let end = min(start + Self.blockSize, pcm.count)
            return Block(index: index, endSample: end, samples: Array(pcm[start..<end]))
        }
    }

    @concurrent
    func feed(from start: ContinuousClock.Instant, deliver: @Sendable (Block) throws -> Bool) async throws -> [Delivery] {
        let clock = ContinuousClock()
        var deliveries: [Delivery] = []
        for block in blocks {
            let deadline = start.advanced(by: block.deliveryOffset)
            try await clock.sleep(until: deadline, tolerance: .zero)
            try Task.checkCancellation()
            let caughtUp = deliveries.last.map { $0.actual >= block.deliveryOffset.secondsValue } ?? false
            let accepted = try deliver(block)
            deliveries.append(Delivery(planned: block.deliveryOffset.secondsValue,
                                       actual: start.duration(to: clock.now).secondsValue,
                                       accepted: accepted, caughtUp: caughtUp))
        }
        return deliveries
    }

    func report(_ deliveries: [Delivery], rejectedSuffixSamples: Int = 0) -> [String: Any] {
        let records = zip(blocks, deliveries).map { block, delivery -> [String: Any] in
            let accepted = delivery.accepted && block.endSample <= sampleCount - rejectedSuffixSamples
            return ["index": block.index, "sampleCount": block.samples.count,
                    "plannedAt": delivery.planned, "deliveredAt": delivery.actual,
                    "lateBy": max(0, delivery.actual - delivery.planned),
                    "accepted": accepted, "caughtUp": delivery.caughtUp]
        }
        return [
            "sampleRate": Self.sampleRate,
            "sampleCount": sampleCount,
            "blockSize": Self.blockSize,
            "blockCount": blocks.count,
            "inputSeconds": duration.secondsValue,
            "leadingSilenceSamples": leadingSilenceSampleCount,
            "trailingSilenceSamples": trailingSilenceSampleCount,
            "leadingPaddingSamples": leadingPaddingSampleCount,
            "trailingPaddingSamples": trailingPaddingSampleCount,
            "inputEndedAt": deliveries.last?.actual ?? 0,
            "rejectedBlocks": records.filter { ($0["accepted"] as? Bool) == false }.count,
            "catchUpBlocks": deliveries.filter(\.caughtUp).count,
            "deliveries": records
        ]
    }

    enum Phase: String, Codable, Sendable {
        case feeding, closing

        init(at arrival: Double, inputEndedAt: Double) {
            self = arrival < inputEndedAt ? .feeding : .closing
        }
    }

    static func phase(at arrival: Double, inputEndedAt: Double) -> String {
        Phase(at: arrival, inputEndedAt: inputEndedAt).rawValue
    }
}

extension Duration {
    var secondsValue: Double {
        let (seconds, attoseconds) = components
        return Double(seconds) + Double(attoseconds) / 1e18
    }
}
