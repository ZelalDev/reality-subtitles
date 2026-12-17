import Foundation
import CoreGraphics

// Coordinates are normalized to the portrait video buffer, origin at top left.
nonisolated struct FocusFrame: Sendable {
    struct Detection: Sendable {
        let box: CGRect
        let opening: Double?
    }
    let size: CGSize
    let time: Double
    let detections: [Detection]
}

nonisolated struct SpeakerFocus: Sendable {
    struct Face: Identifiable, Sendable {
        let id: Int
        var box: CGRect
        var motion = LipMotion()
        var seen: Double
    }
    struct Audio: Sendable {
        let active: Bool
        let side: SoundSide?
        static let quiet = Audio(active: false, side: nil)
    }

    private var candidate: Int?
    private var candidateSince = 0.0
    private var lastEvidence = -Double.infinity
    private(set) var automatic: Int?
    private var tracks: [Face] = []
    private var nextID = 0
    private(set) var size = CGSize.zero
    private(set) var faces: [Face] = []
    private(set) var locked: Int?
    var target: Int? {
        if let locked { return faces.contains { $0.id == locked } ? locked : nil }
        return faces.count == 1 ? faces.first?.id : automatic
    }

    mutating func toggle(_ id: Int) {
        guard faces.contains(where: { $0.id == id }) else { return }
        locked = locked == id ? nil : id
        candidate = nil
        automatic = nil
    }

    mutating func update(_ frame: FocusFrame, audio: Audio = .quiet) {
        size = frame.size
        tracks.removeAll { frame.time - $0.seen > 0.45 || frame.time < $0.seen }
        if let locked, !tracks.contains(where: { $0.id == locked }) { self.locked = nil }
        // Match by overlap, independently of Vision's changing result order.
        // Missing tracks remain eligible briefly, but never anchor a visible caption.
        var pairs: [(track: Int, detection: Int, score: CGFloat)] = []
        for (i, t) in tracks.enumerated() {
            for (j, d) in frame.detections.enumerated() {
                let overlap = t.box.intersection(d.box)
                guard !overlap.isNull else { continue }
                let area = overlap.width * overlap.height
                let score = area / (t.box.width*t.box.height + d.box.width*d.box.height - area)
                if score > 0.22 { pairs.append((i, j, score)) }
            }
        }
        var matches: [Int: Int] = [:]
        var used = Set<Int>()
        for pair in pairs.sorted(by: { $0.score > $1.score }) {
            guard matches[pair.detection] == nil, used.insert(pair.track).inserted else { continue }
            matches[pair.detection] = pair.track
        }
        faces = []
        for (j, d) in frame.detections.enumerated() {
            var face: Face
            if let i = matches[j] {
                face = tracks[i]
                let old = face.box
                func blend(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + 0.65 * (b - a) }
                face.box = CGRect(x: blend(old.minX, d.box.minX), y: blend(old.minY, d.box.minY),
                                  width: blend(old.width, d.box.width), height: blend(old.height, d.box.height))
            } else {
                nextID += 1
                face = Face(id: nextID, box: d.box, seen: frame.time)
            }
            face.seen = frame.time
            face.motion.append(opening: d.opening, at: frame.time)
            faces.append(face)
        }
        tracks = faces + tracks.enumerated().compactMap { used.contains($0.offset) ? nil : $0.element }
        selectSpeaker(audio: audio, at: frame.time)
    }

    private mutating func selectSpeaker(audio: Audio, at time: Double) {
        guard locked == nil, faces.count > 1, time.isFinite else {
            candidate = nil
            automatic = nil
            return
        }
        if !faces.contains(where: { $0.id == automatic }) || time < lastEvidence || time - lastEvidence > 0.45 {
            automatic = nil
        }
        guard audio.active else { candidate = nil; return }

        // Require several changes, not just a single open mouth. Use a shorter
        // window than the decorative motion indicator to follow turn-taking.
        let matching = faces.filter { face in
            if let side = audio.side {
                guard side == .left ? face.box.midX < 0.45 : face.box.midX > 0.55 else { return false }
            }
            let recent = face.motion.samples.filter { time - $0.timestamp <= 0.7 }
            guard recent.count >= 4, let first = recent.first, time - first.timestamp >= 0.35 else { return false }
            let openings = recent.map(\.opening)
            let changes = zip(openings, openings.dropFirst()).filter { abs($0 - $1) >= 0.02 }
            return changes.count >= 2 && (openings.max()! - openings.min()!) >= 0.04
        }
        guard matching.count == 1, let id = matching.first?.id else {
            candidate = nil
            return
        }
        if candidate != id || time < candidateSince {
            candidate = id
            candidateSince = time
        }
        // A short hold absorbs a missed frame. Never switch on a single observation.
        if automatic == id || time - candidateSince >= 0.24 {
            automatic = id
            lastEvidence = time
        }
    }

    static func project(_ box: CGRect, image: CGSize, preview: CGRect) -> CGRect {
        guard image.width > 0, image.height > 0 else { return .null }
        let scale = max(preview.width/image.width, preview.height/image.height)
        let w = image.width * scale, h = image.height * scale
        return CGRect(x: preview.midX + (box.minX - 0.5)*w, y: preview.midY + (box.minY - 0.5)*h,
                      width: box.width*w, height: box.height*h)
    }

    static func captionCenter(face: CGRect?, text: CGSize, bounds: CGRect) -> CGPoint {
        let bottom = CGPoint(x: bounds.midX, y: bounds.maxY - text.height/2)
        guard let face, !face.isNull, text.width <= bounds.width else { return bottom }
        let x = min(bounds.maxX - text.width/2, max(bounds.minX + text.width/2, face.midX))
        if face.maxY + 14 + text.height <= bounds.maxY {
            return CGPoint(x: x, y: face.maxY + 14 + text.height/2)
        }
        if face.minY - 32 - text.height >= bounds.minY {
            return CGPoint(x: x, y: face.minY - 32 - text.height/2)
        }
        return bottom
    }
}
