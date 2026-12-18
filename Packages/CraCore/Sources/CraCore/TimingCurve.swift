import Foundation

/// Core Animation's timing curves as cubic Béziers, for a shell that steps its own animations frame by frame (Windows,
/// where Cra's sidebar motion runs on a timer): how far along an animation is at a fraction of its duration.
public struct TimingCurve: Equatable, Sendable {
    public var x1, y1, x2, y2: Double

    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        (self.x1, self.y1, self.x2, self.y2) = (x1, y1, x2, y2)
    }

    /// CAMediaTimingFunction(name: .easeOut), what the Mac's sidebar presses and the jump button use.
    public static let easeOut = TimingCurve(0, 0, 0.58, 1)
    /// Core Animation's default (SidebarHoverTiming.spaceDockCurve).
    public static let `default` = TimingCurve(0.25, 0.1, 0.25, 1)
    public static let linear = TimingCurve(0, 0, 1, 1)

    private static func bezier(_ t: Double, _ a: Double, _ b: Double) -> Double {
        3 * a * t * (1 - t) * (1 - t) + 3 * b * t * t * (1 - t) + t * t * t
    }

    /// The progress (0...1) at `time`, a fraction (0...1) of the duration.
    public func progress(at time: Double) -> Double {
        let x = max(0, min(1, time))
        var lo = 0.0, hi = 1.0
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if Self.bezier(mid, x1, x2) < x { lo = mid } else { hi = mid }
        }
        return Self.bezier((lo + hi) / 2, y1, y2)
    }

    /// The value `elapsed` seconds into a move from `from` to `to` over `duration` seconds on this curve.
    public func value(from: Double, to: Double, elapsed: Double, duration: Double) -> Double {
        guard duration > 0, elapsed < duration else { return to }
        return from + (to - from) * progress(at: elapsed / duration)
    }
}
