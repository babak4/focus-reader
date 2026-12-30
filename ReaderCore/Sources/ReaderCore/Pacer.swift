// What drives the highlight along, and the clock that pacing runs on.
import Foundation

/// Runs things later.
@MainActor public protocol Scheduler {
    /// Calls `f` after `s` seconds, unless the returned closure is called first.
    func after(_ s: TimeInterval, _ f: @escaping @MainActor () -> Void) -> () -> Void
}

public struct MainScheduler: Scheduler {
    public init() {}

    public func after(_ s: TimeInterval, _ f: @escaping @MainActor () -> Void) -> () -> Void {
        let task = Task {
            try? await Task.sleep(for: .seconds(s))
            if !Task.isCancelled { f() }
        }
        return { task.cancel() }
    }
}

/// Moves through one paragraph at a time. It is only given paragraphs that have words, and
/// reports nothing from a run once `stop` or a later `start` has been called.
@MainActor public protocol Pacer: AnyObject {
    /// The index of the word now current.
    var onWord: ((Int) -> Void)? { get set }
    /// The end of the paragraph.
    var onFinish: (() -> Void)? { get set }
    /// The run cannot go on, with a message for the reader.
    var onFailure: ((String) -> Void)? { get set }
    func start(_ paragraph: Paragraph, fromWord: Int)
    func stop()
}
