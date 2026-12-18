#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Arc's site controls button while a Boost is on for the page (GitHub #1769, @giladgd's two recordings of Arc at 1x):
/// the squircle is filled, its sliders cut out of the fill, and three four-pointed sparks twinkle round its corners,
/// top left, then bottom right, then top right. The burst starts as the button comes out over the address field and
/// comes back every 4.08 s while it stays out. Measured on the recordings sampled at 50 frames a second: the sparks
/// start 0.24, 0.46 and 0.66 s after the button shows, each grows and shrinks in 0.76 to 0.82 s, and they start again
/// 4.08 s later (1.0, 5.16, 9.08, 13.24 s in the first). Points are in SiteControlsGlyph's 18 pt box, y down.
public enum BoostSparks {
    public struct Spark: Equatable, Sendable {
        /// The spark's middle in the glyph's box.
        public let x: Double
        public let y: Double
        /// Its points' reach from the middle, fully grown.
        public let radius: Double
        /// Seconds after the button shows, and how long it lives.
        public let start: Double
        public let life: Double
    }

    public static let period = 4.08

    public static let sparks: [Spark] = [
        Spark(x: -1.5, y: 1.0, radius: 2.2, start: 0.24, life: 0.76),
        Spark(x: 19.5, y: 19.0, radius: 2.6, start: 0.46, life: 0.76),
        Spark(x: 18.5, y: 0.0, radius: 2.2, start: 0.66, life: 0.82),
    ]

    /// Whether the page's button is Arc's boosted one: a Boost of the user's own is on for its site. Cra's built-in
    /// Boosts (BuiltInBoosts), which Arc never had, don't light it.
    public static func lit(url: String, boosts: [Boost], isBuiltIn: (UUID) -> Bool) -> Bool {
        Boost.applying(to: url, from: boosts).contains { !isBuiltIn($0.id) }
    }

    /// How grown each spark is (0 to 1) `t` seconds after the button showed: a sine's hump over its life, again every
    /// period.
    public static func scales(at t: Double) -> [Double] {
        guard t >= 0 else { return sparks.map { _ in 0 } }
        let inCycle = t.truncatingRemainder(dividingBy: period)
        return sparks.map { s in
            let p = (inCycle - s.start) / s.life
            return p > 0 && p < 1 ? sin(.pi * p) : 0
        }
    }

    /// One spark, grown to `radius` round (0, 0), as points (y down): it starts at its top point and goes round in
    /// four quadratic curves (control, to) whose sides curve in, as Arc's. For a platform that builds its own path
    /// (Windows' PathGeometry); `star(radius:)` is the same on Apple's.
    public static func starCurves(radius: Double) -> (start: (x: Double, y: Double),
                                                       curves: [(control: (x: Double, y: Double), to: (x: Double, y: Double))]) {
        let pinch = radius * 0.18
        let points: [(x: Double, y: Double)] = [(0, -radius), (radius, 0), (0, radius), (-radius, 0)]
        let curves = (0..<4).map { i -> (control: (x: Double, y: Double), to: (x: Double, y: Double)) in
            let next = points[(i + 1) % 4]
            let mid = (x: (points[i].x + next.x) / 2, y: (points[i].y + next.y) / 2)
            let k = pinch / max(radius / 2, .ulpOfOne)
            return (control: (x: mid.x * k, y: mid.y * k), to: next)
        }
        return (start: points[0], curves: curves)
    }

    #if canImport(CoreGraphics)
    /// One spark, grown to `radius` round (0, 0): four points whose sides curve in, as Arc's.
    public static func star(radius: Double) -> CGPath {
        let path = CGMutablePath()
        let star = starCurves(radius: radius)
        path.move(to: CGPoint(x: star.start.x, y: star.start.y))
        for c in star.curves {
            path.addQuadCurve(to: CGPoint(x: c.to.x, y: c.to.y), control: CGPoint(x: c.control.x, y: c.control.y))
        }
        path.closeSubpath()
        return path
    }
    #endif
}

extension SiteControlsGlyph {
    /// Whether the boosted glyph has ink at (`x`, `y`) in its 18 pt box (y down): inside the squircle's outer edge and
    /// off the tracks and the knobs' rings, which are cut out of the fill (`filledOutline` on Apple's platforms).
    public static func boostedInk(x: Double, y: Double) -> Bool {
        let m = box / 2, half = frameHalf + frameStroke / 2
        guard pow(abs(x - m) / half, frameExponent) + pow(abs(y - m) / half, frameExponent) <= 1 else { return false }
        let reach = knobRadius + trackStroke / 2 - knobStroke / 2
        for (row, knob) in [(m - trackOffset, m + knobOffset), (m + trackOffset, m - knobOffset)] {
            if abs(hypot(x - knob, y - row) - knobRadius) <= knobStroke / 2 { return false }
            for (from, to) in [(m - trackHalf, knob - reach), (knob + reach, m + trackHalf)] {
                let nearest = min(max(x, from), to)
                if hypot(x - nearest, y - row) <= trackStroke / 2 { return false }
            }
        }
        return true
    }

    /// The boosted glyph's coverage in a `side`-point square drawn at `scale` pixels a point: a square of bytes, row
    /// by row from the top, 0 to 255, each the share of its `samples` × `samples` points with ink. For a platform
    /// with no path subtraction (Windows draws it as a bitmap in the glyph's colour).
    public static func boostedCoverage(side: Double, scale: Double, samples: Int = 4) -> (width: Int, coverage: [UInt8]) {
        let width = max(1, Int((side * scale).rounded(.up)))
        let toBox = box / (side * scale), n = max(1, samples)
        var out = [UInt8](repeating: 0, count: width * width)
        for py in 0..<width {
            for px in 0..<width {
                var hits = 0
                for j in 0..<n {
                    for i in 0..<n {
                        let x = (Double(px) + (Double(i) + 0.5) / Double(n)) * toBox
                        let y = (Double(py) + (Double(j) + 0.5) / Double(n)) * toBox
                        if boostedInk(x: x, y: y) { hits += 1 }
                    }
                }
                out[py * width + px] = UInt8((Double(hits) / Double(n * n) * 255).rounded())
            }
        }
        return (width, out)
    }

    #if canImport(CoreGraphics)
    /// The boosted glyph's ink in a `side`-point square: the squircle filled to its outer edge, with the tracks and the
    /// knobs' rings cut out of it (BoostSparks).
    public static func filledOutline(side: Double) -> CGPath {
        let s = side / box, m = box / 2, half = frameHalf + frameStroke / 2
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * s, y: y * s) }
        let frame = CGMutablePath()
        let steps = 144
        for i in 0..<steps {
            let t = Double(i) / Double(steps) * 2 * .pi
            let c = cos(t), n = sin(t), e = 2 / frameExponent
            let pt = p(m + half * copysign(pow(abs(c), e), c), m + half * copysign(pow(abs(n), e), n))
            if i == 0 { frame.move(to: pt) } else { frame.addLine(to: pt) }
        }
        frame.closeSubpath()
        var cut = CGMutablePath() as CGPath
        let reach = knobRadius + trackStroke / 2 - knobStroke / 2
        for (y, knob) in [(m - trackOffset, m + knobOffset), (m + trackOffset, m - knobOffset)] {
            let tracks = CGMutablePath()
            tracks.move(to: p(m - trackHalf, y))
            tracks.addLine(to: p(knob - reach, y))
            tracks.move(to: p(knob + reach, y))
            tracks.addLine(to: p(m + trackHalf, y))
            cut = cut.union(tracks.copy(strokingWithWidth: trackStroke * s, lineCap: .round, lineJoin: .round, miterLimit: 10))
            let ring = CGPath(ellipseIn: CGRect(x: (knob - knobRadius) * s, y: (y - knobRadius) * s,
                                                width: 2 * knobRadius * s, height: 2 * knobRadius * s), transform: nil)
            cut = cut.union(ring.copy(strokingWithWidth: knobStroke * s, lineCap: .round, lineJoin: .round, miterLimit: 10))
        }
        return frame.subtracting(cut)
    }
    #endif
}
