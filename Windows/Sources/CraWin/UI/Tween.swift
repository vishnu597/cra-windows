import CraCore
import Foundation
import WinAppSDK
import WindowsFoundation

/// One number moved to a target over a duration on a Core Animation curve (TimingCurve), a frame
/// at a time on the UI thread: the Windows sidebar's presses, hovers and the jump button, which
/// the Mac animates with Core Animation. A new target starts from wherever the number is now.
/// Windows' Animation effects off (reduceMotion) sets it at once.
@MainActor
final class Tween {
    private(set) var value: Double
    private var from: Double
    private var to: Double
    private var started = 0.0
    private var duration = 0.0
    private var curve = TimingCurve.easeOut
    private var timer: WinAppSDK.DispatcherQueueTimer?
    private let apply: @MainActor (Double) -> Void

    init(_ value: Double = 1, apply: @escaping @MainActor (Double) -> Void) {
        self.value = value
        from = value
        to = value
        self.apply = apply
    }

    /// Where the number is heading.
    var target: Double { to }

    func go(to target: Double, duration: Double, curve: TimingCurve = .easeOut) {
        guard target != to || value != target else { return }
        from = value
        to = target
        self.curve = curve
        started = ProcessInfo.processInfo.systemUptime
        self.duration = WinAppearance.reduceMotion ? 0 : duration
        guard self.duration > 0 else { return set(target) }
        if timer == nil {
            guard let made = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer() else { return set(target) }
            made.interval = WindowsFoundation.TimeSpan(duration: 16 * 10_000)
            made.isRepeating = true
            made.tick.addHandler { [weak self] _, _ in self?.frame() }
            timer = made
        }
        try? timer?.start()
        frame()
    }

    /// Stops where it is.
    func stop() {
        try? timer?.stop()
        from = value
        to = value
    }

    /// Straight to `target`, no motion.
    func set(_ target: Double) {
        try? timer?.stop()
        from = target
        to = target
        value = target
        apply(target)
    }

    private func frame() {
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        value = curve.value(from: from, to: to, elapsed: elapsed, duration: duration)
        apply(value)
        if elapsed >= duration { try? timer?.stop() }
    }
}
