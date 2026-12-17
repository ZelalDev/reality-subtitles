import Foundation

nonisolated struct ControlVisibility {
    static let inactivity: TimeInterval = 3

    struct Timer: Equatable {
        let revision: Int
        let deadline: TimeInterval
    }

    private(set) var isVisible = true
    private(set) var timer: Timer?
    private var isLive = false
    private var isPinned = false
    private var revision = 0

    mutating func setLive(_ live: Bool, now: TimeInterval) {
        guard isLive != live else { return }
        isLive = live
        show(now: now)
    }

    mutating func setPinned(_ pinned: Bool, now: TimeInterval) {
        guard isPinned != pinned else { return }
        isPinned = pinned
        show(now: now)
    }

    mutating func tapScene(now: TimeInterval) {
        guard isLive, !isPinned else { return }
        if isVisible {
            isVisible = false
            timer = nil
        } else {
            show(now: now)
        }
    }

    mutating func interact(now: TimeInterval) {
        guard isVisible else { return }
        show(now: now)
    }

    mutating func expire(_ token: Timer, now: TimeInterval) {
        guard timer == token, now >= token.deadline else { return }
        timer = nil
        isVisible = false
    }

    private mutating func show(now: TimeInterval) {
        isVisible = true
        revision += 1
        timer = isLive && !isPinned ? Timer(revision: revision, deadline: now + Self.inactivity) : nil
    }
}
