import Foundation

/// What a pinned tab's sidebar row shows while the pointer rests on its favicon away from its
/// pinned page (Arc's HoverSubtitleState, GitHub #139 and #189). The pinned page's icon stands in
/// for the page's own (with ⌘ or Ctrl, which separates, the page's own stays), the slash after the
/// icon hides, and "Back to Pinned URL" (or "Separate From Pinned Tab") stands in for the line
/// under the title. When that line appears or goes, the title slides between its centred and
/// two-line places over `duration` while the line fades, easing out.
public enum PinnedIconHover {
    public static let duration = PinnedIconClick.hoverSubtitleSlide
    public static var reset: String { L10n.tr("Back to Pinned URL") }
    public static var separate: String { L10n.tr("Separate From Pinned Tab") }

    /// The line under the title: the hover's while on the icon, else the row's own (nil: none).
    public static func subtitle(overIcon: Bool, separating: Bool, resting: String?) -> String? {
        overIcon ? (separating ? separate : reset) : resting
    }

    /// Whether going between the two states moves the title (a line appears or goes), rather than
    /// only changing the line's words.
    public static func slides(from old: String?, to new: String?) -> Bool {
        (old == nil) != (new == nil)
    }

    /// The favicon's cache key: the pinned page's (its picked icon, else its site's) on the icon,
    /// the page's own otherwise or while separating.
    public static func iconKey(overIcon: Bool, separating: Bool, own: String?, customIconKey: String?, savedURL: String) -> String? {
        guard overIcon, !separating else { return own }
        return customIconKey ?? FaviconKey.key(for: savedURL)
    }

    /// Arc's slash after the icon: away from the pinned page only, hidden on the icon and, on a
    /// row that isn't open, while the pointer is anywhere on it.
    public static func showsSlash(navigatedAway: Bool, overIcon: Bool, rowHovered: Bool, highlighted: Bool) -> Bool {
        navigatedAway && !overIcon && !(rowHovered && !highlighted)
    }

    /// Ease-out progress at `elapsed` seconds (0 to 1, clamped): Core Animation's .easeOut curve.
    public static func progress(elapsed: Double) -> Double {
        let t = min(max(elapsed / duration, 0), 1)
        return UnitBezier(x1: 0, y1: 0, x2: 0.58, y2: 1).solve(t)
    }
}

/// A cubic Bézier timing curve from (0,0) to (1,1), solved for y at x (as CAMediaTimingFunction).
struct UnitBezier {
    let x1: Double, y1: Double, x2: Double, y2: Double

    func solve(_ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        // Bisection on the curve's x: monotonic for control points inside [0, 1].
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<40 {
            let cx = Self.coordinate(t, x1, x2)
            if abs(cx - x) < 1e-7 { break }
            if cx < x { lo = t } else { hi = t }
            t = (lo + hi) / 2
        }
        return Self.coordinate(t, y1, y2)
    }

    private static func coordinate(_ t: Double, _ p1: Double, _ p2: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t
    }
}
