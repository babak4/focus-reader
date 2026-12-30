import Foundation

@testable import ReaderCore

/// A clock that only moves when a test says so.
@MainActor final class ManualScheduler: Scheduler {
    private struct Timer {
        let id: Int
        let due: TimeInterval
        let action: @MainActor () -> Void
    }

    private(set) var now: TimeInterval = 0
    private var timers: [Timer] = []
    private var lastID = 0

    /// How long each timer still waiting has left.
    var pending: [TimeInterval] { timers.map { $0.due - now } }

    func after(_ s: TimeInterval, _ f: @escaping @MainActor () -> Void) -> () -> Void {
        lastID += 1
        let id = lastID
        timers.append(Timer(id: id, due: now + s, action: f))
        return { self.timers.removeAll { $0.id == id } }
    }

    /// Runs, in order, every timer due within the next `seconds`, including ones they add.
    func advance(by seconds: TimeInterval) {
        let end = now + seconds
        // The slack covers the rounding of summed fractions of a second.
        while let next = timers.filter({ $0.due <= end + 1e-9 })
            .min(by: { ($0.due, $0.id) < ($1.due, $1.id) })
        {
            timers.removeAll { $0.id == next.id }
            now = next.due
            next.action()
        }
        now = end
    }
}
