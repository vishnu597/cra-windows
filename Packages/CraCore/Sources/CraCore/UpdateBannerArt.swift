#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// The colours an update banner card takes from its space (the Mac's `BannerPalette` in
/// UpdateBanner.swift, which draws them with AppKit; Windows reads them here). Arc's purple space
/// (#9E6EC4): the card fades from white 94 % at its top left to 58 % toward the bottom right; text
/// is a dark tint of the space (secondary 70 %, the ✕ 36 %); the heart a paler space colour at
/// 60 %; icons the space colour, darker on hover; sparkles a lighter, greyer tone. On a pale space
/// the brightness those tones are built from is capped where the icon reaches the purple space's
/// contrast (luminance 0.21, about 4:1 on white). Over a dark space the card is a faint white and
/// the text is the sidebar's own (nil here).
public struct UpdateBannerTones: Equatable, Sendable {
    public struct Tone: Equatable, Sendable {
        public var color: RGB
        public var alpha: Double
        public init(_ color: RGB, _ alpha: Double = 1) { (self.color, self.alpha) = (color, alpha) }
    }

    /// The card's fill at its top-left and bottom-right ends, white at these opacities.
    public let fill: (start: Double, end: Double)
    public let hoverFill: (start: Double, end: Double)
    /// Text over a light space; nil over a dark one, which uses the sidebar's text colours.
    public let title: Tone?
    public let secondary: Tone?
    public let tertiary: Tone?
    public let accent: Tone
    public let icon: Tone
    public let hoverIcon: Tone
    public let heart: Tone
    /// A row icon's tile: white 3 % over dark, black 1.5 % over light.
    public let tile: Tone
    public let dark: Bool

    /// Arc's purple, for a space with no colour.
    static let fallback = (r: 0.55, g: 0.45, b: 0.75)

    /// `themeHex` is the space's accent, or its first colour (the Mac's `shown.accent ?? shown.colors.first`).
    public init(themeHex: String?, dark: Bool) {
        self.dark = dark
        let c = HexColor.components(themeHex ?? "") ?? Self.fallback
        let (h, s, measured) = SpaceTheme.hsb(c.r, c.g, c.b)
        func hsb(_ s: Double, _ v: Double, _ a: Double = 1) -> Tone {
            let o = SpaceTheme.rgb(h: h, s: max(0, min(1, s)), v: max(0, min(1, v)))
            return Tone(RGB(o.0, o.1, o.2), a)
        }
        func lin(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        func iconLuminance(_ v: Double) -> Double {
            let o = SpaceTheme.rgb(h: h, s: max(0, min(1, s * 0.89)), v: max(0, min(1, v * 0.913)))
            return 0.2126 * lin(o.0) + 0.7152 * lin(o.1) + 0.0722 * lin(o.2)
        }
        var v = measured
        if !dark, iconLuminance(v) > 0.21 {
            var lo = 0.0, hi = v
            for _ in 0..<20 {
                let m = (lo + hi) / 2
                if iconLuminance(m) > 0.21 { hi = m } else { lo = m }
            }
            v = lo
        }
        fill = dark ? (0.12, 0.07) : (0.94, 0.58)
        hoverFill = dark ? (0.16, 0.11) : (0.96, 0.66)
        let ink = hsb(s * 1.2, 0.216)
        title = dark ? nil : ink
        secondary = dark ? nil : Tone(ink.color, 0.7)
        tertiary = dark ? nil : Tone(ink.color, 0.36)
        accent = dark ? hsb(s * 0.55, 0.95) : hsb(s * 0.9, min(1, max(v, 0.55) * 1.04))
        icon = dark ? accent : hsb(s * 0.89, v * 0.913)
        hoverIcon = dark ? hsb(s * 0.4, 1) : hsb(s * 1.28, v * 0.78)
        heart = dark ? hsb(s * 0.5, 0.95, 0.45) : hsb(s * 0.735, v, 0.6)
        tile = dark ? Tone(.white, 0.03) : Tone(.black, 0.015)
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.fill == b.fill && a.hoverFill == b.hoverFill && a.title == b.title && a.secondary == b.secondary
            && a.tertiary == b.tertiary && a.accent == b.accent && a.icon == b.icon && a.hoverIcon == b.hoverIcon
            && a.heart == b.heart && a.tile == b.tile && a.dark == b.dark
    }

    /// Where the fill's gradient ends, in the card's unit square from its top-left corner: Arc's
    /// fill falls 0.15 % per point across and 0.05 % per point down (the Mac's `BannerCard.layout`).
    public static func fillEnd(width: Double, height: Double) -> (x: Double, y: Double) {
        let span = 0.94 - 0.58
        let a = 0.0015 * width / span, b = 0.0005 * height / span
        let n = max(0.0001, a * a + b * b)
        return (a / n, b / n)
    }
}

/// The ready card's heart with a download arrow knocked out of it, and its heart-shaped ripple,
/// as polygons in Arc's 247 × 229 design box (the Mac's `UpdateHeartView`, whose curves AppKit
/// fills itself), and Arc's update-heart-animation (60 fps, 120 frames): the arrow lifts 10 units
/// by frame 15, dips 17.5 below rest by frame 45 and is home by 80; the ripple grows from 100 % to
/// 129 % and fades from 80 % to 0 between frames 26 and 107. It plays when the card appears and
/// loops while it's hovered.
public enum UpdateHeart {
    public static let box = (width: 247.0, height: 229.0)
    /// The ripple scales about this point.
    public static let centre = CGPoint(x: 123.5, y: 114.5)
    public static let cycle = 2.0
    public static let frames = 120.0

    /// The heart's outline, top cleft at (123.5, 36), point at (123.5, 229).
    public static func heart(steps: Int = 12) -> [CGPoint] {
        let curves: [(CGPoint, CGPoint, CGPoint)] = [
            (CGPoint(x: 62, y: 184), CGPoint(x: 0, y: 136), CGPoint(x: 0, y: 72)),
            (CGPoint(x: 0, y: 30), CGPoint(x: 28, y: 0), CGPoint(x: 66, y: 0)),
            (CGPoint(x: 94, y: 0), CGPoint(x: 114, y: 16), CGPoint(x: 123.5, y: 36)),
            (CGPoint(x: 133, y: 16), CGPoint(x: 153, y: 0), CGPoint(x: 181, y: 0)),
            (CGPoint(x: 219, y: 0), CGPoint(x: 247, y: 30), CGPoint(x: 247, y: 72)),
            (CGPoint(x: 247, y: 136), CGPoint(x: 185, y: 184), CGPoint(x: 123.5, y: 229)),
        ]
        var points = [CGPoint(x: 123.5, y: 229)]
        for (c1, c2, end) in curves {
            let start = points[points.count - 1]
            for i in 1...steps {
                let t = Double(i) / Double(steps), u = 1 - t
                let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                points.append(CGPoint(x: a * start.x + b * c1.x + c * c2.x + d * end.x,
                                      y: a * start.y + b * c1.y + c * c2.y + d * end.y))
            }
        }
        points.removeLast() // back at the point it started from
        return points
    }

    /// The heart scaled by `scale` about `centre` (the ripple's inner edge is a 75 % heart).
    public static func heart(scaledBy scale: Double) -> [CGPoint] {
        heart().map { CGPoint(x: centre.x + ($0.x - centre.x) * scale, y: centre.y + ($0.y - centre.y) * scale) }
    }

    /// The arrow's outline, `dy` units below its resting place: a stem and a chevron stroked 17
    /// units wide with round caps and joins, merged into one shape (measured from Arc's banner).
    public static func arrow(dy: Double, arcSteps: Int = 8) -> [CGPoint] {
        let r = 8.5
        let top = CGPoint(x: 123.5, y: 73 + dy)
        let tip = CGPoint(x: 123.5, y: 155 + dy)
        let left = CGPoint(x: 85, y: 123.5 + dy), right = CGPoint(x: 162, y: 123.5 + dy)
        func unit(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            let dx = b.x - a.x, dy = b.y - a.y, n = (dx * dx + dy * dy).squareRoot()
            return CGPoint(x: dx / n, y: dy / n)
        }
        func plus(_ p: CGPoint, _ d: CGPoint, _ k: Double) -> CGPoint { CGPoint(x: p.x + d.x * k, y: p.y + d.y * k) }
        var points: [CGPoint] = []
        /// Round from angle `from` up to `to` about `c` (y down, so a rising angle turns clockwise on screen).
        func arc(_ c: CGPoint, from: Double, to: Double) {
            for i in 0...arcSteps {
                let a = from + (to - from) * Double(i) / Double(arcSteps)
                points.append(CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)))
            }
        }
        func angle(_ d: CGPoint) -> Double { atan2(d.y, d.x) }
        let dr = unit(tip, right), dl = unit(tip, left)
        let upR = CGPoint(x: dr.y, y: -dr.x), downR = CGPoint(x: -upR.x, y: -upR.y)
        let upL = CGPoint(x: -dl.y, y: dl.x), downL = CGPoint(x: -upL.x, y: -upL.y)
        // Where each arm's upper edge meets the stem's side.
        func meet(_ up: CGPoint, _ d: CGPoint, x: Double) -> CGPoint {
            let from = plus(tip, up, r)
            return plus(from, d, (x - from.x) / d.x)
        }
        arc(top, from: .pi, to: 2 * .pi)
        points.append(meet(upR, dr, x: top.x + r))
        var a = angle(upR)
        arc(right, from: a, to: a + .pi)
        a = angle(downR)
        var b = angle(downL)
        if b < a { b += 2 * .pi }
        arc(tip, from: a, to: b)
        a = angle(downL)
        arc(left, from: a, to: a + .pi)
        points.append(meet(upL, dl, x: top.x - r))
        return points
    }

    /// Where the arrow sits at a moment of the cycle, `seconds` from its start.
    public static func arrowOffset(at seconds: Double) -> Double {
        track(seconds, frames: [0, 15, 45, 80, 120], values: [0, -10, 17.5, 0, 0],
              curves: [UnitBezier(x1: 0.333, y1: 0, x2: 0.288, y2: 1), UnitBezier(x1: 0.522, y1: 0, x2: 0.29, y2: 1),
                       UnitBezier(x1: 0.333, y1: 0, x2: 0.066, y2: 1), linear])
    }

    /// The ripple's scale and opacity at a moment of the cycle.
    public static func ripple(at seconds: Double) -> (scale: Double, opacity: Double) {
        let keys: [Double] = [0, 26, 107, 120]
        return (track(seconds, frames: keys, values: [1, 1, 1.29, 1.29],
                      curves: [linear, UnitBezier(x1: 0.245, y1: 0, x2: 0.671, y2: 1), linear]),
                track(seconds, frames: keys, values: [0.8, 0.8, 0, 0],
                      curves: [linear, UnitBezier(x1: 0.167, y1: 0, x2: 0.357, y2: 1), linear]))
    }

    private static let linear = UnitBezier(x1: 0, y1: 0, x2: 1, y2: 1)

    private static func track(_ seconds: Double, frames keys: [Double], values: [Double], curves: [UnitBezier]) -> Double {
        let f = min(max(seconds / cycle * frames, 0), frames)
        for i in 0..<(keys.count - 1) where f <= keys[i + 1] {
            let p = (f - keys[i]) / (keys[i + 1] - keys[i])
            return values[i] + (values[i + 1] - values[i]) * curves[i].solve(p)
        }
        return values[values.count - 1]
    }
}

/// The "Cra updated!" card's twinkling sparkles beside its title (the Mac's `SparklesView`): five
/// four-point stars with concave sides, the big one just past the title's last glyph, each
/// growing from 75 % to full and back and brightening from 55 % to full every 1.6 s (ease in and
/// out), starting at its own delay.
public enum UpdateSparkles {
    public struct Star: Equatable, Sendable {
        /// The star's centre as a fraction of the sparkles' box (x is its right edge less half its size).
        public var x: Double, y: Double
        /// Its width and height.
        public var size: Double
        public var delay: Double
    }

    public static let stars: [Star] = [
        Star(x: 1.0, y: 0.2333, size: 8, delay: 0), Star(x: 0.06, y: 0.88, size: 2.5, delay: 0.5),
        Star(x: 0.42, y: 0.12, size: 2, delay: 0.9), Star(x: 0.62, y: 0.84, size: 1.8, delay: 1.3),
        Star(x: 0.24, y: 0.1, size: 1.6, delay: 0.25),
    ]
    public static let period = 1.6
    /// The box: 4 in from the card's left and 2 down, 36 tall, as wide as the title's text plus
    /// 18.4 (the title starts 12 in, so the big star's centre is 6.4 past its last glyph), leaving
    /// 36 for the ✕.
    public static func box(titleWidth: Double, cardWidth: Double) -> (x: Double, y: Double, width: Double, height: Double) {
        (4, 2, max(0, min(cardWidth - 36, titleWidth + 18.4)), 36)
    }

    /// The star's centre in its box.
    public static func centre(_ star: Star, width: Double, height: Double) -> CGPoint {
        CGPoint(x: width * star.x - star.size / 2, y: height * star.y)
    }

    /// The star's outline about its centre: its four points joined by gently concave curves.
    public static func outline(size: Double, steps: Int = 6) -> [CGPoint] {
        let r = size / 2, k = r * 0.1
        let corners = [CGPoint(x: 0, y: -r), CGPoint(x: r, y: 0), CGPoint(x: 0, y: r), CGPoint(x: -r, y: 0)]
        let controls = [CGPoint(x: k, y: -k), CGPoint(x: k, y: k), CGPoint(x: -k, y: k), CGPoint(x: -k, y: -k)]
        var points: [CGPoint] = []
        for i in 0..<4 {
            let a = corners[i], c = controls[i], b = corners[(i + 1) % 4]
            for j in 0..<steps {
                let t = Double(j) / Double(steps), u = 1 - t
                points.append(CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x,
                                      y: u * u * a.y + 2 * u * t * c.y + t * t * b.y))
            }
        }
        return points
    }

    /// A star's scale and opacity `seconds` after the sparkles start (75 % and 55 % until its delay).
    public static func twinkle(_ star: Star, at seconds: Double) -> (scale: Double, opacity: Double) {
        let t = seconds - star.delay
        guard t > 0 else { return (0.75, 0.55) }
        let u = UnitBezier(x1: 0.42, y1: 0, x2: 0.58, y2: 1).solve(t.truncatingRemainder(dividingBy: period) / period)
        let peak = u < 0.5 ? u * 2 : (1 - u) * 2
        return (0.75 + 0.25 * peak, 0.55 + 0.45 * peak)
    }
}

/// How the "Cra updated!" card pops in (the Mac's `UpdatedCard.appear`): from 90 % and turned
/// 0.05 rad anticlockwise to rest on a spring (mass 1, stiffness 220, damping 16) about its centre,
/// fading in over 0.2 s.
public enum UpdatedCardEntrance {
    public static let fadeDuration = 0.2
    public static let startScale = 0.9
    /// In degrees (WinUI turns by degrees; the Mac's 0.05 rad anticlockwise).
    public static let startRotation = -0.05 * 180 / .pi

    static let stiffness = 220.0, damping = 16.0
    static var omega: Double { stiffness.squareRoot() }
    static var zeta: Double { damping / (2 * stiffness.squareRoot()) }

    /// How far from start (0) to rest (1) the spring has come; it overshoots a little.
    public static func progress(at seconds: Double) -> Double {
        guard seconds > 0 else { return 0 }
        let decay = zeta * omega, wd = omega * (1 - zeta * zeta).squareRoot()
        return 1 - exp(-decay * seconds) * (cos(wd * seconds) + decay / wd * sin(wd * seconds))
    }

    /// When the spring has come within 0.1 % of rest for good (its envelope has).
    public static var settlingDuration: Double { log(1000) / (zeta * omega) }

    public static func state(at seconds: Double) -> (scale: Double, rotation: Double, opacity: Double) {
        let p = seconds >= settlingDuration ? 1 : progress(at: seconds)
        return (startScale + (1 - startScale) * p, startRotation * (1 - p), min(1, max(0, seconds / fadeDuration)))
    }
}
