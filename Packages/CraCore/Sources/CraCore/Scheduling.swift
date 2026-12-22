import Foundation

/// The clock behind every decision Cra makes from time: auto-archive, tab sleep, live folder
/// expiry, the command file poll. The app runs on its `LiveScheduler`; a test passes a manual
/// one and advances it, so a 30-minute timer runs in a millisecond (Tests/Support/ManualScheduler).
/// Animation and hover delays stay on Timer: they perform, they don't decide.
@MainActor
public protocol Scheduler: AnyObject {
    var now: Date { get }
    @discardableResult func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> ScheduledWork
    @discardableResult func every(_ interval: TimeInterval, _ work: @escaping @MainActor () -> Void) -> ScheduledWork
}

/// Cancels the work it came from; letting it go does not.
@MainActor
public final class ScheduledWork {
    private var onCancel: (() -> Void)?
    public private(set) var isCancelled = false
    public init(onCancel: @escaping () -> Void) { self.onCancel = onCancel }
    public func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        onCancel?()
        onCancel = nil
    }
}

/// What a scheduler has started and not finished: each work is held here with its timer until it is cancelled or has run
/// for the last time, so letting its `ScheduledWork` go doesn't stop it. Windows' scheduler held only the timer, and work
/// whose handle nobody kept never ran (a Peek's bar stayed dark after Dark websites went off; PC test, 22 Dec 2026).
@MainActor
public final class RunningWork {
    private var running: [Int: ScheduledWork] = [:]
    private var next = 0

    public init() {}

    public var count: Int { running.count }

    /// `start` starts the timer, which calls `fire` each time it is due, and returns what stops it, or nil
    /// when there is no timer to be had.
    public func start(repeats: Bool, _ work: @escaping @MainActor () -> Void,
                      timer start: (_ fire: @escaping @MainActor () -> Void) -> (() -> Void)?) -> ScheduledWork {
        next += 1
        let key = next
        let stop = start { [weak self] in
            guard let self, self.running[key] != nil else { return }
            if !repeats { self.running[key] = nil }
            work()
        }
        guard let stop else { return ScheduledWork {} }
        let handle = ScheduledWork { [weak self] in
            stop()
            self?.running[key] = nil
        }
        running[key] = handle
        return handle
    }
}
