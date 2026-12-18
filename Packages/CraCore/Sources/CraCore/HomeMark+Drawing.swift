#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// The Cra mark as a shell that has no arc primitive draws it (Windows' XAML paths take lines): each segment as points
/// along its arc, where it sits over the bar, and its four tones as sRGB.
extension HomeMark {
    /// Segment `i` (HomeMark.segments order) as `steps` + 1 points along its arc on the 64 pt canvas (y down), from its
    /// `from` end to its `to` end, the short way round (the SVG's sweep 0: anticlockwise on screen).
    public static func polyline(_ i: Int, steps: Int = 24) -> [CGPoint] {
        guard segments.indices.contains(i), steps > 0 else { return [] }
        let seg = segments[i]
        let c = center(from: seg.from, to: seg.to)
        let a0 = atan2(seg.from.y - c.y, seg.from.x - c.x)
        var turn = atan2(seg.to.y - c.y, seg.to.x - c.x) - a0
        while turn > 0 { turn -= 2 * .pi }
        while turn <= -2 * .pi { turn += 2 * .pi }
        return (0...steps).map { k in
            let a = a0 + turn * CGFloat(k) / CGFloat(steps)
            return CGPoint(x: c.x + radius * cos(a), y: c.y + radius * sin(a))
        }
    }

    /// Where the mark's canvas goes over a bar at `bar` (top-left origin), drawn `width` wide: its foot `gapToBar` above
    /// the bar's top, nudged 4 canvas units right as the Mac draws it (the C's opening leaves its middle left of the
    /// circle's). The canvas is 64 units wide and 56 tall: the strokes end there.
    public static func frame(bar: CGRect, width: CGFloat = width) -> CGRect {
        let s = width / 64
        return CGRect(x: bar.midX - 32 * s + 4 * s, y: bar.minY - gapToBar - 56 * s, width: 64 * s, height: 56 * s)
    }

    /// Whether the mark shows over a bar whose top is `barTop` from the card's top: not on a card too short for it.
    public static func shows(barTop: CGFloat) -> Bool { barTop >= RiseLayout.markAboveBar - 10 }

    /// The four segments' colours (sRGB, `segments` order) for a space whose colour is `accent`: made vivid, then in
    /// tones from the foot up (`vivid`, `tones`).
    public static func colors(accent: RGB) -> [RGB] {
        let v = vivid(red: accent.r, green: accent.g, blue: accent.b)
        return tones(hue: v.hue, saturation: v.saturation, brightness: v.brightness).map { t in
            let c = SpaceTheme.rgb(h: t.hue, s: t.saturation, v: t.brightness)
            return RGB(c.0, c.1, c.2)
        }
    }
}
