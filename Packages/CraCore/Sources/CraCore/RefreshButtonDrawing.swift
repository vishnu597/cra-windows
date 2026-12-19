import Foundation

/// The refresh button's glyph for a shell that draws its own frames and paths (Windows): Arc's double-headed ↻ laid out
/// on screen, and the ↻ ⇄ ✕ swap and the spin as values at a time. The Mac draws the same from `DoubleArrowGlyph` in
/// SidebarRowViews and animates them with Core Animation.
public extension DoubleArrowGlyph {
    /// The glyph in a square `size` points wide, y down, as the Mac lays it over arrow.clockwise's image: the circle's
    /// outer edge at 0.47 of `size`, its centre a sixteenth of `size` below the middle.
    struct Screen: Equatable, Sendable {
        public let centre: Point
        /// The circle's line, through the middle of its stroke.
        public let radius: Double
        public let lineWidth: Double
        /// The circle starts at its right and runs clockwise on screen, down and round the long way, to its top, where
        /// `strokes[0]` carries the line on into the back head. The others are strokes of their own.
        public let arcStart: Point
        public let arcEnd: Point
        public let strokes: [[Point]]

        /// The circle as `steps` straight lines (a shell without arcs), from `arcStart` round to `arcEnd`: three
        /// quarters of a turn, clockwise on screen.
        public func arcPoints(steps: Int = 36) -> [Point] {
            (0...max(1, steps)).map { i in
                let angle = Double(i) / Double(max(1, steps)) * 1.5 * Double.pi
                return (centre.x + radius * cos(angle), centre.y + radius * sin(angle))
            }
        }

        public static func == (a: Screen, b: Screen) -> Bool {
            func same(_ p: Point, _ q: Point) -> Bool { p.x == q.x && p.y == q.y }
            return same(a.centre, b.centre) && a.radius == b.radius && a.lineWidth == b.lineWidth
                && same(a.arcStart, b.arcStart) && same(a.arcEnd, b.arcEnd)
                && a.strokes.count == b.strokes.count
                && zip(a.strokes, b.strokes).allSatisfy { $0.count == $1.count && zip($0, $1).allSatisfy { same($0, $1) } }
        }
    }

    static func screen(size: Double) -> Screen {
        let k = size * 0.47 / outerRadius
        let c: Point = (size / 2, size / 2 + size / 16)
        func at(_ p: Point) -> Point { (c.x + p.x * k, c.y - p.y * k) }
        let r = circleRadius * k
        return Screen(centre: c, radius: r, lineWidth: lineWidth * k,
                      arcStart: (c.x + r, c.y), arcEnd: (c.x, c.y - r),
                      strokes: [Array(tail.dropFirst()).map(at), backLowerArm.map(at), frontHead.map(at)])
    }
}

public extension RefreshButton {
    /// How far the ↻ ⇄ ✕ swap is `t` seconds in, 0...1 on its ease-out.
    static func swapProgress(at t: TimeInterval) -> Double {
        guard t > 0 else { return 0 }
        guard t < swapDuration else { return 1 }
        return LoadingIndicator.Ease.easeOut(t / swapDuration)
    }

    /// The glyph coming in during a swap: its scale (from `swapScale` up to 1) and its opacity.
    static func incoming(at t: TimeInterval) -> (scale: Double, opacity: Double) {
        let p = swapProgress(at: t)
        return (swapScale + (1 - swapScale) * p, p)
    }

    /// The spin's angle in degrees at `t` seconds, clockwise positive on screen.
    static func spinDegrees(_ spin: Spin, at t: TimeInterval) -> Double {
        let turns = spinTurns(at: t) * 360
        return spin == .clockwise ? turns : -turns
    }
}
