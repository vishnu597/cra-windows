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
