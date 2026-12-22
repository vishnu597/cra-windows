import CraCore
import Testing

/// The work a scheduler has started (RunningWork, which Windows' WinScheduler keeps its timers in).
@MainActor
struct RunningWorkTests {
    /// A timer that is due when the test says so.
    private final class Timer {
        var fire: (@MainActor () -> Void)?
        var stopped = 0
    }

    private func start(_ running: RunningWork, _ timer: Timer, repeats: Bool, _ work: @escaping @MainActor () -> Void) -> ScheduledWork {
        running.start(repeats: repeats, work) { fire in
            timer.fire = fire
            return { timer.stopped += 1 }
        }
    }

    /// PC test, 22 Dec 2026: Dark websites went off with a Peek open and its bar stayed dark. The reading of the page's
    /// colour was asked for half a second later, and nobody kept the work.
    @Test func workNobodyKeepsStillRuns() {
        let running = RunningWork(), once = Timer(), again = Timer()
        var ran = (once: 0, again: 0)
        _ = start(running, once, repeats: false) { ran.once += 1 }
        _ = start(running, again, repeats: true) { ran.again += 1 }
        #expect(running.count == 2)
        once.fire?()
        again.fire?()
        again.fire?()
        #expect(ran.once == 1 && ran.again == 2)
        #expect(running.count == 1, "work that runs once is let go of")
        once.fire?()
        #expect(ran.once == 1)
    }

    @Test func cancelledWorkStopsItsTimerAndNeverRuns() {
        let running = RunningWork(), timer = Timer()
        var ran = 0
        let work = start(running, timer, repeats: true) { ran += 1 }
        timer.fire?()
        work.cancel()
        work.cancel()
        timer.fire?()
        #expect(ran == 1 && timer.stopped == 1 && running.count == 0)
    }

    @Test func workCanCancelItself() {
        let running = RunningWork(), timer = Timer()
        var ran = 0, work: ScheduledWork?
        work = start(running, timer, repeats: true) { ran += 1; work?.cancel() }
        timer.fire?()
        timer.fire?()
        #expect(ran == 1 && running.count == 0)
    }

    @Test func withoutATimerNothingIsHeld() {
        let running = RunningWork()
        let work = running.start(repeats: false, {}) { _ in nil }
        work.cancel()
        #expect(running.count == 0)
    }
}
