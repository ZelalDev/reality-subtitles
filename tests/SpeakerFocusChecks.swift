import Foundation

@main struct SpeakerFocusChecks {
    static func main() {
        let image = CGSize(width: 1080, height: 1920)
        var focus = SpeakerFocus()
        func face(_ x: CGFloat, _ lip: Double = 0.1) -> FocusFrame.Detection {
            .init(box: CGRect(x: x, y: 0.2, width: 0.2, height: 0.18), opening: lip)
        }
        func tick(_ time: Double, _ detections: [FocusFrame.Detection]) {
            focus.update(.init(size: image, time: time, detections: detections))
        }
        tick(0, [face(0.15)])
        let a = focus.faces[0].id
        assert(focus.target == a)
        tick(0.15, [face(0.16), face(0.6)])
        assert(focus.target == nil)
        focus.toggle(a)
        tick(0.3, [face(0.59), face(0.17)])
        tick(0.45, [face(0.57), face(0.18, 0.21)])
        assert(focus.faces[1].id == a && focus.target == a)
        assert(focus.faces[1].motion.hasMovement && !focus.faces[0].motion.hasMovement)
        tick(0.6, [face(0.56)])
        assert(focus.target == nil && focus.locked == a)
        tick(0.75, [face(0.2), face(0.55)])
        assert(focus.target == a)
        focus.toggle(a)
        assert(focus.locked == nil && focus.target == nil)
        focus.toggle(a)
        tick(0.9, [])
        assert(focus.faces.isEmpty && focus.target == nil)
        tick(1.3, [])
        assert(focus.locked == nil)
        tick(1.5, [face(0.2)])
        assert(focus.target != a && !focus.faces[0].motion.hasMovement)

        let viewport = CGRect(x: 0, y: -59, width: 393, height: 852)
        let projected = SpeakerFocus.project(CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2),
                                             image: image, preview: viewport)
        assert(abs(projected.midX - viewport.midX) < 0.001)
        assert(abs(projected.midY - viewport.midY) < 0.001)
        assert(abs(projected.height - 170.4) < 0.001)
        let bounds = CGRect(x: 16, y: 24, width: 361, height: 640)
        let text = CGSize(width: 220, height: 60)
        func center(_ face: CGRect?) -> CGPoint {
            SpeakerFocus.captionCenter(face: face, text: text, bounds: bounds)
        }
        assert(center(nil) == CGPoint(x: bounds.midX, y: 634))
        assert(center(CGRect(x: 10, y: 220, width: 80, height: 120)) == CGPoint(x: 126, y: 384))
        assert(center(CGRect(x: 300, y: 520, width: 80, height: 120)) == CGPoint(x: 267, y: 458))
        assert(center(bounds) == center(nil))
        print("PASS: focus selection, motion, occlusion, expiry, aspect fill and caption placement")
    }
}
