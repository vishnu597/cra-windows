// CGFloat and CGRect come from Foundation off Apple platforms (Windows, Linux).
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Switching spaces with a mouse wheel over the sidebar (issue #93). macOS turns Shift + wheel
/// into a horizontal wheel before an app sees it, so this reads a wheel's horizontal deltas, the
/// same as a mouse's own sideways wheel; Arc 1.171 switches on both. Arc pages this way through
/// `PageSwipeController`'s `NonGesturalScrollState {cumulativeDistance, lastEventTime,
/// lastTriggerTime}`: quick wheel events add up, and past one line the next or previous space
/// comes in, at most once per `cooldown` (docs/arc-reverse-engineering.md, "Shift + wheel").
public struct WheelSpaceSwitch: Sendable {
    /// More than this many lines (AppKit's `scrollingDeltaX` for a wheel) switch: one slow
    /// notch does nothing, a flick does (Arc: 1 line never, 2 lines always).
    public static let distance: CGFloat = 1
    /// A longer gap between wheel events forgets what had added up (Arc's constant: 0.05 s;
    /// two notches 35 ms apart switch, 65 ms apart never).
    public static let pause: TimeInterval = 0.05
    /// After a switch the wheel does nothing for this long (Arc: one switch for a 0.245 s burst,
    /// two for 0.254 s).
    public static let cooldown: TimeInterval = 0.25

    public private(set) var cumulativeDistance: CGFloat = 0
    public private(set) var lastEventTime: TimeInterval = -.infinity
    public private(set) var lastTriggerTime: TimeInterval = -.infinity

    public init() {}

    /// Feeds one wheel event of `dx` lines at `time`. Returns the page step it makes: +1 toward
    /// the next space, −1 toward the previous one, 0 none. `inverted` is the event's
    /// `isDirectionInvertedFromDevice` (natural scrolling, on by default in macOS), which flips
    /// `dx` back to the wheel's own direction. Like Arc 1.171 the direction is the sign of the
    /// total XOR `inverted`: a negative `dx` from a device that isn't inverted goes to the next
    /// space, so the same wheel turn pages the same way whatever the scroll direction setting
    /// (issue #93).
    public mutating func step(dx: CGFloat, inverted: Bool, at time: TimeInterval) -> Int {
        // Arc returns before noting the time, so the cooldown's events count for nothing.
        guard dx != 0, time - lastTriggerTime > Self.cooldown else { return 0 }
        if time - lastEventTime > Self.pause { cumulativeDistance = 0 }
        lastEventTime = time
        cumulativeDistance += dx
        guard abs(cumulativeDistance) > Self.distance else { return 0 }
        let step = (cumulativeDistance < 0) != inverted ? 1 : -1
        cumulativeDistance = 0
        lastTriggerTime = time
        return step
    }

    /// The lines a mouse wheel event (not a trackpad's) pages by over the sidebar, nil for one that scrolls the
    /// list. A sideways wheel pages by its horizontal delta. Shift + wheel pages too: macOS 26 hands it to the app
    /// already turned sideways, but a reporter on macOS 15 saw Shift + wheel do nothing while the event carried
    /// Shift and its vertical lines (#925), so with Shift held the vertical lines page as well, the same way a
    /// turned-sideways event would.
    public static func pagingDelta(dx: CGFloat, dy: CGFloat, shift: Bool) -> CGFloat? {
        if abs(dx) > abs(dy) { return dx }
        guard shift else { return nil }
        if dx != 0 { return dx }
        return dy != 0 ? dy : nil
    }

    /// The lines a scroll event pages by over the sidebar, nil for one that scrolls the list or belongs to a swipe.
    /// A plain wheel's `scrollingDX`/`scrollingDY` are lines and page by `pagingDelta`. Smoothing tools (Vorssaint,
    /// Mos) send a side wheel's notch as small precise events with no gesture phase (#746), which Cra used to leave to
    /// the trackpad's swipe, so the side wheel did nothing over the sidebar: a sideways one pages by `lineDX`
    /// (AppKit's `deltaX`, its line equivalent), so its frames add up like a plain wheel's flick. A precise `phased`
    /// event (a gesture or momentum phase: a trackpad or Magic Mouse) is the swipe's, which follows pixels. A phased
    /// event in lines (a Wacom pen's Pan/Scroll button, #1083) pages like a plain wheel, as it did before #746.
    /// `swipeOff`: Settings' "Swipe between spaces in the sidebar" is off (#1003, not in Arc). Then no wheel pages
    /// either, sideways, with Shift or smoothed: each is left to the list, and only clicks, the keys and a mouse's
    /// back and forward buttons switch spaces.
    public static func sidebarLines(precise: Bool, phased: Bool, scrollingDX: CGFloat, scrollingDY: CGFloat,
                                    lineDX: CGFloat, shift: Bool, swipeOff: Bool = false) -> CGFloat? {
        guard !swipeOff, !(phased && precise) else { return nil }
        guard precise else { return pagingDelta(dx: scrollingDX, dy: scrollingDY, shift: shift) }
        return abs(scrollingDX) > abs(scrollingDY) ? lineDX : nil
    }

    /// Where a wheel step goes, the Library being the page before the first space as in a swipe.
    public enum Target: Equatable, Sendable {
        case space(Int)
        case openLibrary
        case closeLibrary
    }

    /// The page `step` leads to from space `index` of `count`, or from the Library when
    /// `inLibrary`; nil at either end (Arc doesn't wrap). `libraryAllowed` is false where a swipe
    /// can't bring the Library in either (a hidden or floating sidebar).
    public static func target(step: Int, index: Int, count: Int, inLibrary: Bool, libraryAllowed: Bool) -> Target? {
        if inLibrary { return step > 0 ? .closeLibrary : nil }
        let next = index + step
        if next < 0 { return libraryAllowed && step < 0 ? .openLibrary : nil }
        return next < count && step != 0 ? .space(next) : nil
    }

    /// A Windows wheel event (WM_MOUSEWHEEL or WM_MOUSEHWHEEL's delta, 120 a notch) as the lines
    /// `step` reads, signed like AppKit's `scrollingDeltaX` from a device that isn't inverted
    /// (Windows has no natural scrolling for a mouse). Shift + wheel down (a negative delta) goes
    /// to the next space as on the Mac, and so does tilting a sideways wheel right (a positive
    /// WM_MOUSEHWHEEL delta, a negative `scrollingDeltaX` on the Mac). One notch is one line, so
    /// a single slow notch does nothing and a flick switches, as in Arc.
    public static func lines(windowsDelta delta: Int, horizontal: Bool) -> CGFloat {
        let notches = CGFloat(delta) / 120
        return horizontal ? -notches : notches
    }

    /// The Windows sidebar's wheel routing, before either a space switch or a pull past the last space (#1003).
    /// A nil result leaves WinUI's wheel unhandled. Use the same on/off and Shift policy as the Mac after converting
    /// Windows' delta units/direction; ordinary vertical wheels remain the list's.
    public static func sidebarLines(windowsDelta delta: Int, horizontal: Bool, shift: Bool,
                                    swipeOff: Bool = false) -> CGFloat? {
        let deltaLines = lines(windowsDelta: delta, horizontal: horizontal)
        return sidebarLines(precise: false, phased: false, scrollingDX: horizontal ? deltaLines : 0,
                            scrollingDY: horizontal ? 0 : deltaLines, lineDX: 0, shift: shift, swipeOff: swipeOff)
    }

    /// Spaces ▸ Previous/Next Space (⌥⌘←/→): the next or previous space, wrapping at both ends, as Arc's do (Arc
    /// 1.176.1 with a docked sidebar: Previous Space on the first space goes to the last, Next Space on the last to the
    /// first; #1408). The keys never bring the Library in: a swipe, the wheel and a mouse's back button do. In the
    /// Library Next Space takes it back out to the first space, and nothing comes before it (#707). `libraryAllowed`
    /// doesn't change where the keys go.
    public static func menuTarget(step: Int, index: Int, count: Int, inLibrary: Bool, libraryAllowed: Bool) -> Target? {
        if inLibrary { return step > 0 ? .closeLibrary : nil }
        guard count > 1, step != 0 else { return nil }
        return .space(((index + step) % count + count) % count)
    }
}
