#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// The Peek's favicon on a favorite tile (#381), as it comes and goes in Arc (#1767, measured frame by frame on giladgd's
/// recordings, 17 Dec 2026). In: it starts at the tile's middle, a tenth of its size and clear, and springs out to its
/// corner, overshooting it about 2 pt and settling some 0.35 s after it started (AppTrayItemBadgeView's spring: response
/// 0.4 s, damping ratio 0.6). Out: back to the tile's middle, shrinking and fading, in about 0.1 s with only an ease out.
/// Cra had it grow and shrink where it sits, at the corner.
public enum FavoritePeekBadgeMotion {
    /// The badge's size where it starts and ends, against its own.
    public static let smallScale: CGFloat = 0.1
    /// The spring in.
    public static let inResponse: Double = 0.4
    public static let inDampingRatio: Double = 0.6
    /// The way out: this long, easing out only.
    public static let outDuration: Double = 0.1

    /// From the badge's middle to the tile's, in the tile's coordinates: where the badge starts on its way in and
    /// where it ends on its way out.
    public static func offset(badge: CGRect, tile: CGRect) -> CGVector {
        CGVector(dx: tile.midX - badge.midX, dy: tile.midY - badge.midY)
    }

    /// The spring's stiffness and damping for a unit mass, from SwiftUI's response and damping ratio.
    public static var inStiffness: Double { pow(2 * .pi / inResponse, 2) }
    public static var inDamping: Double { 4 * .pi * inDampingRatio / inResponse }

    /// How far along the spring in is `t` seconds after it starts, 0 at the tile's middle and 1 at the corner: an
    /// underdamped unit spring from rest (CASpringAnimation with `inStiffness` and `inDamping`), for a shell that steps
    /// it itself (Windows). It passes 1 and comes back, Arc's overshoot.
    public static func springProgress(at t: Double) -> Double {
        guard t > 0 else { return 0 }
        let w0 = 2 * Double.pi / inResponse, z = inDampingRatio
        let wd = w0 * (1 - z * z).squareRoot()
        return 1 - exp(-z * w0 * t) * (cos(wd * t) + z * w0 / wd * sin(wd * t))
    }

    /// When the spring in has settled within half a percent, in seconds.
    public static var springSettles: Double {
        var t = 0.0
        var last = 0.0
        for i in 1...400 {
            let time = Double(i) / 200
            if abs(springProgress(at: time) - 1) > 0.005 { last = time }
            t = time
        }
        return min(t, last + 0.005)
    }

    /// Arc's badge before the peeked page has an icon (#1767): the 16 pt place the icon takes, a rounded square in the
    /// badge's opposite colour at 13 % (#222222 on the dark badge's black, measured), 4 pt corners, where Cra drew a globe.
    public static let placeholderSide: CGFloat = 16
    public static let placeholderCorner: CGFloat = 4
    public static let placeholderOpacity: CGFloat = 0.13
}

/// Which icon the Peek badge shows (#1767): the page the Peek is on now. Arc changes it as the Peek goes from page to
/// page; Cra kept the first page's. A page that is not on a site (about:blank, a data: page) keeps the one it had.
public enum PeekBadgeIcon {
    public static func key(afterGoingTo url: String, current: String?) -> String? {
        FaviconKey.sectionKey(for: url) ?? current
    }
}
