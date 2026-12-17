import Foundation

@main struct SoundDirectionChecks {
    static func main() {
        var meter = SoundDirection()
        var now = 0.0
        func feed(_ left: Double, _ right: Double, blocks: Int = 1, seconds: Double = 0.1) -> SoundSide? {
            for _ in 0..<blocks {
                now += seconds
                meter.update(leftPower: left, rightPower: right, seconds: seconds, now: now)
            }
            return meter.side(at: now)
        }
        assert(feed(0, 0, blocks: 10) == nil)
        assert(feed(0.000001, 0, blocks: 5) == nil)
        assert(feed(0.2, 0.2, blocks: 5) == nil)
        assert(feed(0.019, 0.01, blocks: 5) == nil)
        assert(feed(0.1, 0.01) == nil)
        assert(feed(0.1, 0.01) == .left)
        assert(feed(0.01, 0.1) == nil)
        assert(feed(0.01, 0.1) == .right)
        assert(feed(0.1, 0.1, blocks: 4) == nil)
        assert(feed(0.01, 0.1, blocks: 5, seconds: 0.04) == .right)
        assert(meter.side(at: now + 0.36) == nil)
        now += 2
        assert(feed(0.01, 0.1) == nil)
        assert(feed(0.01, 0.1) == .right)
        assert(feed(.nan, 0) == nil)
        for _ in 0..<10 {
            assert(feed(0, 0.9) == nil)
            assert(feed(0.9, 0) == nil)
        }
        assert(feed(0, 0, blocks: 5) == nil)
        print("PASS: quiet, centered, threshold, transients, stable sides, reversal, expiry, gaps and invalid input")
    }
}
