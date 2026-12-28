import CraCore
import Foundation
import UWP
import WindowsFoundation
import WinUI

/// The Boost editor's colour wheel (the Mac's ColorWheel, CraCore BoostWheel): a 147 DIP white
/// square under a ring of every hue (brushed grey until tinted), a faint orbit through both
/// handles, the arc from the big handle to the small one in the small one's colour, and the two
/// handles. Dragging the big handle picks the hue and strength; dragging the small one, the hue
/// dark pixels take. Windows has no angular gradient: the ring is 96 short strokes, each in the
/// gradient's colour at its angle.
@MainActor
final class BoostWheelView {
    let root = Canvas()
    static let side = 147.0
    private var c: Double { Self.side / 2 }

    var onEditing: (Bool) -> Void = { _ in }
    var onPick: (Double, Double) -> Void = { _, _ in }
    var onDarkHue: (Double) -> Void = { _ in }

    private var hue: Double, strength: Double, darkHue: Double
    private var dragging: BoostWheel.Handle?
    private let ringLayer = Canvas()
    private let orbit = WinUI.Ellipse()
    private let connector = WinUI.Path()
    private let big = WinUI.Ellipse()
    private let small = WinUI.Ellipse()

    init(hue: Double, strength: Double, darkHue: Double) {
        (self.hue, self.strength, self.darkHue) = (hue, strength, darkHue)
        root.width = Self.side
        root.height = Self.side
        let ground = Border()
        ground.width = Self.side
        ground.height = Self.side
        ground.cornerRadius = CornerRadius(topLeft: 28, topRight: 28, bottomRight: 28, bottomLeft: 28)
        ground.background = UI.brush(255, 255, 255)
        root.children.append(ground)
        root.children.append(ringLayer)
        orbit.stroke = UI.brush(235, 235, 235)
        orbit.strokeThickness = 1.5
        root.children.append(orbit)
        connector.strokeThickness = 2
        connector.strokeStartLineCap = .round
        connector.strokeEndLineCap = .round
        root.children.append(connector)
        for (handle, r) in [(small, Double(BoostWheel.smallHandleRadius)), (big, Double(BoostWheel.bigHandleRadius))] {
            handle.width = r * 2
            handle.height = r * 2
            handle.stroke = UI.brush(255, 255, 255)
            handle.strokeThickness = 3
            handle.isHitTestVisible = false
            root.children.append(handle)
        }
        root.background = UI.clear
        root.pointerPressed.addHandler { [weak self] _, args in
            guard let self, let args, let p = try? args.getCurrentPoint(self.root),
                  (try? self.root.capturePointer(args.pointer)) == true else { return }
            args.handled = true
            let h = BoostWheel.handles(hue: self.hue, strength: self.strength, darkHue: self.darkHue)
            let at = CGPoint(x: Double(p.position.x) - self.c, y: Double(p.position.y) - self.c)
            self.dragging = BoostWheel.grabbedHandle(at: at, big: h.big, small: h.small)
            self.onEditing(true)
            self.drag(to: at)
        }
        root.pointerMoved.addHandler { [weak self] _, args in
            guard let self, self.dragging != nil, let args, let p = try? args.getCurrentPoint(self.root) else { return }
            args.handled = true
            self.drag(to: CGPoint(x: Double(p.position.x) - self.c, y: Double(p.position.y) - self.c))
        }
        root.pointerReleased.addHandler { [weak self] _, args in
            args?.handled = true
            self?.endDrag()
        }
        root.pointerCaptureLost.addHandler { [weak self] _, _ in self?.endDrag() }
        root.pointerCanceled.addHandler { [weak self] _, _ in self?.endDrag() }
        draw(ringChanged: true)
    }

    func show(hue: Double, strength: Double, darkHue: Double) {
        let wasTinted = self.strength > 0
        (self.hue, self.strength, self.darkHue) = (hue, strength, darkHue)
        draw(ringChanged: wasTinted != (strength > 0))
    }

    private func endDrag() {
        guard dragging != nil else { return }
        dragging = nil
        onEditing(false)
    }

    private func drag(to offset: CGPoint) {
        if dragging == .small {
            let dark = BoostWheel.darkHue(pickedAt: offset, hue: hue)
            onDarkHue(dark)
        } else {
            let picked = BoostWheel.pick(offset)
            onPick(picked.hue, picked.strength)
        }
    }

    private func draw(ringChanged: Bool) {
        if ringChanged { drawRing() }
        let h = BoostWheel.handles(hue: hue, strength: strength, darkHue: darkHue)
        let r = hypot(Double(h.big.x), Double(h.big.y))
        orbit.width = r * 2
        orbit.height = r * 2
        try? Canvas.setLeft(orbit, c - r)
        try? Canvas.setTop(orbit, c - r)
        let accent = BoostWheel.accent(hue: hue, strength: strength, darkHue: darkHue)
        let tint = BoostWheel.tint(hue: hue, strength: strength)
        small.fill = Self.brush(accent)
        big.fill = Self.brush(tint)
        place(small, at: h.small, radius: Double(BoostWheel.smallHandleRadius))
        place(big, at: h.big, radius: Double(BoostWheel.bigHandleRadius))
        // The arc from the big handle clockwise to the small one.
        let sweep = BoostWheel.connectorSweep(big: h.big, small: h.small)
        let start = atan2(Double(h.big.y), Double(h.big.x))
        let steps = max(2, Int(sweep / (2 * .pi) * 64))
        let points = (0...steps).map { i -> WindowsFoundation.Point in
            let a = start + sweep * Double(i) / Double(steps)
            return WindowsFoundation.Point(x: Float(c + cos(a) * r), y: Float(c + sin(a) * r))
        }
        connector.data = Self.line(points)
        connector.stroke = Self.brush(accent)
        connector.visibility = sweep > 0 ? .visible : .collapsed
    }

    private func place(_ e: WinUI.Ellipse, at p: CGPoint, radius: Double) {
        try? Canvas.setLeft(e, c + Double(p.x) - radius)
        try? Canvas.setTop(e, c + Double(p.y) - radius)
    }

    /// The frame round the square, 7 DIPs wide, 3.5 in: every hue once tinted, else Arc's brushed grey.
    private func drawRing() {
        ringLayer.children.clear()
        let half = c - 7, segments = 96
        let greys = [0.55, 0.25, 0.45, 0.85, 0.95, 0.7, 0.55]
        for i in 0..<segments {
            let a0 = Double(i) / Double(segments), a1 = Double(i + 1) / Double(segments)
            let piece = WinUI.Path()
            piece.data = Self.line([Self.squarePoint(turns: a0, half: half, c: c), Self.squarePoint(turns: a1, half: half, c: c)])
            piece.strokeThickness = 7
            piece.isHitTestVisible = false
            let mid = (a0 + a1) / 2
            if strength > 0 {
                let rgb = Self.ringColor(at: mid)
                piece.stroke = UI.brush(UI.byte(rgb.0), UI.byte(rgb.1), UI.byte(rgb.2))
            } else {
                // From 9 o'clock round, as the Mac's gradient starts at 180°.
                let t = (mid + 0.5).truncatingRemainder(dividingBy: 1) * Double(greys.count - 1)
                let lo = Int(t), f = t - Double(lo)
                let v = greys[lo] + (greys[min(lo + 1, greys.count - 1)] - greys[lo]) * f
                piece.stroke = UI.brush(UI.byte(v), UI.byte(v), UI.byte(v))
            }
            ringLayer.children.append(piece)
        }
    }

    /// The point `turns` clockwise from 3 o'clock on a square `half` from the middle.
    private static func squarePoint(turns: Double, half: Double, c: Double) -> WindowsFoundation.Point {
        let a = turns * 2 * .pi
        let dx = cos(a), dy = sin(a), k = half / max(abs(dx), abs(dy))
        return WindowsFoundation.Point(x: Float(c + dx * k), y: Float(c + dy * k))
    }

    private static func ringColor(at t: Double) -> (Double, Double, Double) {
        let stops = BoostWheel.ringGradient
        for i in 1..<stops.count where t <= stops[i].0 {
            let a = stops[i - 1], b = stops[i]
            let f = (t - a.0) / max(b.0 - a.0, 0.0001)
            return (a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f, a.3 + (b.3 - a.3) * f)
        }
        let last = stops[stops.count - 1]
        return (last.1, last.2, last.3)
    }

    private static func line(_ points: [WindowsFoundation.Point]) -> PathGeometry {
        let figure = PathFigure()
        figure.startPoint = points[0]
        figure.isFilled = false
        let segments = PathSegmentCollection()
        for p in points.dropFirst() {
            let s = LineSegment()
            s.point = p
            segments.append(s)
        }
        figure.segments = segments
        let figures = PathFigureCollection()
        figures.append(figure)
        let g = PathGeometry()
        g.figures = figures
        return g
    }

    /// HSB (0…1) as a brush.
    static func brush(_ c: BoostWheel.HSB) -> SolidColorBrush {
        let h = (c.hue - floor(c.hue)) * 6, s = c.saturation, v = c.brightness
        let i = Int(h) % 6, f = h - floor(h)
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        let (r, g, b): (Double, Double, Double) = switch i {
        case 0: (v, t, p)
        case 1: (q, v, p)
        case 2: (p, v, t)
        case 3: (p, q, v)
        case 4: (t, p, v)
        default: (v, p, q)
        }
        return UI.brush(UI.byte(r), UI.byte(g), UI.byte(b))
    }
}
