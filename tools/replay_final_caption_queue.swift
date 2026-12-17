import Foundation
let reports = try CommandLine.arguments.dropFirst().map { path -> [String: Any] in
    let report = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as! [String: Any]
    let events = report["events"] as! [[String: Any]]
    var results: [[String: Any]] = []
    for policy in [CaptionPresentation.QueuePolicy.baseline, .boundedCatchUp] {
        var presentation = CaptionPresentation(queuePolicy: policy)
        presentation.receive(.init(session: 0, sequence: 0, payload: .started), now: 0)
        for (i, event) in events.enumerated() {
            let at = event["at"] as! Double
            while let deadline = presentation.deadline, deadline <= at { presentation.advance(now: deadline) }
            let segments = (event["finalized"] as! [[String: Any]]).map { s in
                CaptionStabilizer.Finalized(id: s["id"] as! Int, text: s["text"] as! String, samples: (s["startSample"] as! Int)..<(s["endSample"] as! Int))
            }
            let update = CaptionStabilizer.Update(finalized: segments, stable: "", provisional: "", resolvedSamples: 0, unrecognizedSamples: 0)
            presentation.receive(.init(session: 0, sequence: i+1, payload: .recognition(update, audioEnd: Int(((event["audioEnd"] as! Double)*16000).rounded()))), now: at)
        }
        while let deadline = presentation.deadline { presentation.advance(now: deadline) }
        results.append(["policy": String(describing: policy), "skippedPhrases": presentation.skippedPhrases, "maximumQueueDelaySeconds": presentation.maximumQueueDelay, "peakQueue": presentation.peakQueueSize])
    }
    return ["file": URL(fileURLWithPath: path).lastPathComponent, "results": results]
}
let data = try JSONSerialization.data(withJSONObject: reports, options: [.prettyPrinted,.sortedKeys])
print(String(decoding: data, as: UTF8.self))
