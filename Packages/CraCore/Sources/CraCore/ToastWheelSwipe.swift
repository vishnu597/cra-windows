// CGFloat comes from Foundation off Apple platforms (Windows, Linux).
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Two fingers swiped up on a toast send it away (ToastSwipe, #1967), from a wheel's events, for Windows, where a
/// precision touchpad's swipe arrives as mouse wheel deltas with no begin or end. An event after a pause begins a new
/// swipe, and a mouse wheel's whole notches are left out, as the Mac leaves out scrolls that have no fingers' phase.
public struct ToastWheelSwipe: Sendable {
    /// One notch of a mouse wheel (WHEEL_DELTA); a touchpad sends finer steps.
    public static let notch = 120
    /// Travel per notch: three lines of 16 DIPs, what a Windows list scrolls by.
    public static let pointsPerNotch: CGFloat = 48
    /// Quiet this long and the fingers have lifted (NewSpaceWheelPull's).
    public static let liftPause: TimeInterval = NewSpaceWheelPull.liftPause

    private var swipe = ToastSwipe()
    private var lastEventTime: TimeInterval = -.infinity

    public init() {}

    /// One wheel event of `delta` (positive scrolls up) at `time`; `inverted`: the content follows the fingers, so fingers
    /// moving up send negative deltas. True once, when the toast should go.
    public mutating func move(delta: Int, horizontal: Bool, inverted: Bool, at time: TimeInterval) -> Bool {
        guard delta % Self.notch != 0 else { return false }
        if time - lastEventTime > Self.liftPause { swipe.begin() }
        lastEventTime = time
        let points = CGFloat(delta) / CGFloat(Self.notch) * Self.pointsPerNotch
        return swipe.move(dx: horizontal ? points : 0, dy: horizontal ? 0 : points, inverted: inverted)
    }

    /// Whether the content follows the fingers, from `ScrollDirection` under the touchpad's settings
    /// (HKCU\Software\Microsoft\Windows\CurrentVersion\PrecisionTouchPad): 0 or missing is Windows' default, "Down
    /// motion scrolls up"; anything else is "Down motion scrolls down".
    public static func inverted(scrollDirection: UInt32?) -> Bool { (scrollDirection ?? 0) == 0 }
}
