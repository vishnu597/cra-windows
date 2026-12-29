import Foundation

/// A complete frame for the Windows download animation, on the shared trajectory in DownloadMotion.
extension DownloadFlightPath {
    public var duration: Double { Double(landing) }
    public static let launchDiameter = 32.0
    public static let maxDiameter = 48.0
    public static let arrivalDiameter = 10.0
    /// The blue glow around it (the Mac's shadow radius).
    public static let glowRadius = 9.0

    public struct Frame: Equatable, Sendable {
        public var center: CGPoint
        public var diameter: Double
        /// The arrow's turn, radians in y-down coordinates: -π/4 points it ↘, 0 ↓.
        public var angle: Double
        public var opacity: Double
    }

    /// The glyph `t` seconds after launch (clamped to the flight).
    public func frame(at t: Double) -> Frame {
        let t = min(max(0, t), duration)
        let p = duration > 0 ? t / duration : 1
        let apexP = duration > 0 ? Double(apexTime) / duration : 0
        let diameter = Double(diameter(at: CGFloat(t)))
        let turn = min(1, p / 0.5)
        let angle = -(1 - turn * turn * (3 - 2 * turn)) * (Double.pi / 4)
        let opacity = apexP > 0 ? min(1, p / apexP) : 1
        return Frame(center: point(at: CGFloat(t)), diameter: diameter, angle: angle, opacity: opacity)
    }
}

extension DownloadLanding {
    /// Translate the two pieces separately on Windows. A delayed frame samples where
    /// the shared curve is now, so a slow dispatcher cannot leave either piece down.
    public static func offset(after elapsed: Double, glyph: Bool) -> Double {
        let values = glyph ? glyphOffsets : offsets
        let time = max(0, elapsed / duration)
        guard let end = times.firstIndex(where: { $0 > time }), end > 0 else { return 0 }
        let start = end - 1
        let t = (time - times[start]) / (times[end] - times[start])
        return Double(values[start]) * (1 - t) + Double(values[end]) * t
    }
}

extension DownloadLandingButton {
    /// From the host's top-left, in DIPs. The upstream geometry counts up from the bottom.
    public static func topDown(page: CGRect, right: Bool) -> (button: CGRect, badge: CGPoint)? {
        guard page.width >= size + 2 * inset, page.height >= size + 2 * inset else { return nil }
        let flipped = CGRect(x: page.minX, y: -page.maxY, width: page.width, height: page.height)
        let button = frame(onPage: flipped, sidebarOnRight: right)
        let badge = badgeCentre(on: button, sidebarOnRight: right)
        return (CGRect(x: button.minX, y: -button.maxY, width: button.width, height: button.height),
                CGPoint(x: badge.x, y: -badge.y))
    }

    /// Slide in from the sidebar's edge. The stay starts when the glyph arrives.
    public static func fraction(at elapsed: Double, landing: Double, reducedMotion: Bool) -> Double {
        let until = max(landing, reducedMotion ? 0 : slide) + stays
        guard elapsed >= 0 else { return 0 }
        if reducedMotion { return elapsed < until ? 1 : 0 }
        let progress = min(1, elapsed / slide, max(0, 1 - (elapsed - until) / slide))
        return 1 - pow(1 - progress, 3)
    }
}
