import Foundation

// Indicates sustained stereo imbalance, not an angle or a speaker identity.
nonisolated enum SoundSide: Equatable, Sendable { case left, right }

nonisolated struct SoundDirection {
    private var candidate: SoundSide?
    private var duration = 0.0
    private var lastTime = -Double.infinity
    private var confirmed: SoundSide?
    private var confirmedAt = -Double.infinity

    mutating func update(leftPower: Double, rightPower: Double, seconds: Double, now: Double) {
        guard now.isFinite, seconds.isFinite, seconds > 0, seconds <= 0.5,
              leftPower.isFinite, rightPower.isFinite, leftPower >= 0, rightPower >= 0 else {
            self = Self()
            return
        }
        if now < lastTime || now - lastTime > 0.5 { self = Self() }
        lastTime = now
        let louder = max(leftPower, rightPower)
        let quieter = min(leftPower, rightPower)
        // Reject quiet input (< -48 dBFS), centered sound and brief transients.
        guard louder >= 0.00001585, louder >= 2.0 * quieter else {
            candidate = nil
            duration = 0
            return
        }
        let side: SoundSide = leftPower > rightPower ? .left : .right
        if candidate != side {
            duration = 0
            candidate = side
            confirmed = nil
        }
        duration += seconds
        if duration >= 0.18 {
            confirmed = side
            confirmedAt = now
        }
    }

    func side(at now: Double) -> SoundSide? {
        guard now >= confirmedAt, now - confirmedAt <= 0.35 else { return nil }
        return confirmed
    }
}
