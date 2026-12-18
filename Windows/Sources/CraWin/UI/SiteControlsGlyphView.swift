import CraCore
import Foundation
import UWP
import WindowsFoundation
import WinAppSDK
import WinUI

/// Arc's site controls glyph (CraCore SiteControlsGlyph, #1742): a squircle round two sliders whose
/// knobs are rings, drawn with WinUI shapes from CraCore's points, in place of Segoe's sliders. The
/// Mac fills SiteControlsGlyph.outline; Windows strokes the same lines.
@MainActor
final class SiteControlsGlyphView {
    let root = Canvas()
    private let frame = WinUI.Path()
    private let tracks = WinUI.Path()
    private var knobs: [WinUI.Ellipse] = []
    private let side: Double
    /// The boosted glyph (#1769): a bitmap of CraCore's coverage in its colour, and Arc's sparks.
    private let filled = WinUI.Image()
    private var boostedColor: UWP.Color?
    private var filledScale = 0.0
    private var sparks: [(path: WinUI.Path, scale: CompositeTransform)] = []
    private var sparkTimer: WinAppSDK.DispatcherQueueTimer?
    private var sparksBegan = Date()

    /// `side`: the glyph's box in DIPs (Arc's is 18 on the address field's buttons).
    init(side: Double) {
        root.width = side
        root.height = side
        root.isHitTestVisible = false
        self.side = side
        let s = side / SiteControlsGlyph.box
        filled.width = side
        filled.height = side
        filled.stretch = .fill
        filled.visibility = .collapsed
        root.children.append(filled)

        let points = SiteControlsGlyph.framePoints(side: side)
        frame.data = Self.geometry([points.map { WindowsFoundation.Point(x: Float($0.x), y: Float($0.y)) }], closed: true)
        frame.strokeThickness = SiteControlsGlyph.frameStroke * s
        frame.strokeLineJoin = .round
        root.children.append(frame)

        let sliders = SiteControlsGlyph.sliders(side: side)
        let pieces = sliders.flatMap(\.pieces).map {
            [WindowsFoundation.Point(x: Float($0.from.x), y: Float($0.from.y)), WindowsFoundation.Point(x: Float($0.to.x), y: Float($0.to.y))]
        }
        tracks.data = Self.geometry(pieces, closed: false)
        tracks.strokeThickness = SiteControlsGlyph.trackStroke * s
        tracks.strokeStartLineCap = .round
        tracks.strokeEndLineCap = .round
        root.children.append(tracks)

        // A ring's middle line at knobRadius: the ellipse's stroke is inside its bounds, so they
        // reach half a stroke further out.
        let outer = (SiteControlsGlyph.knobRadius + SiteControlsGlyph.knobStroke / 2) * s
        for slider in sliders {
            let ring = WinUI.Ellipse()
            ring.width = outer * 2
            ring.height = outer * 2
            ring.strokeThickness = SiteControlsGlyph.knobStroke * s
            try? Canvas.setLeft(ring, slider.knob.x - outer)
            try? Canvas.setTop(ring, slider.knob.y - outer)
            root.children.append(ring)
            knobs.append(ring)
        }
    }

    /// The glyph's colour.
    var ink: Brush? {
        get { frame.stroke }
        set {
            frame.stroke = newValue
            tracks.stroke = newValue
            for ring in knobs { ring.stroke = newValue }
        }
    }

    /// Arc's boosted glyph while a Boost of the user's own is on for the page (CraCore BoostSparks,
    /// #1769): the squircle filled with its sliders cut out, in `color`, and three sparks that
    /// twinkle round its corners from now and again every 4.08 s (none with animations off in
    /// Windows). nil: the plain glyph. Setting the same colour again changes nothing, so the sparks
    /// keep their beat while the window redraws.
    func showBoosted(_ color: UWP.Color?) {
        let scale = max(1, root.xamlRoot.map { $0.rasterizationScale } ?? 2)
        func key(_ c: UWP.Color?) -> [UInt8]? { c.map { [$0.a, $0.r, $0.g, $0.b] } }
        guard key(color) != key(boostedColor) || (color != nil && scale != filledScale) else { return }
        let wasBoosted = boostedColor != nil
        boostedColor = color
        let plain: Visibility = color == nil ? .visible : .collapsed
        frame.visibility = plain
        tracks.visibility = plain
        for ring in knobs { ring.visibility = plain }
        guard let color else {
            filled.visibility = .collapsed
            filled.source = nil
            stopSparks()
            return
        }
        filledScale = scale
        let (width, coverage) = SiteControlsGlyph.boostedCoverage(side: side, scale: scale)
        var bgra = [UInt8](repeating: 0, count: width * width * 4)
        for (i, c) in coverage.enumerated() where c > 0 {
            let a = Double(color.a) * Double(c) / 255
            bgra[i * 4] = UInt8((Double(color.b) * a / 255).rounded())
            bgra[i * 4 + 1] = UInt8((Double(color.g) * a / 255).rounded())
            bgra[i * 4 + 2] = UInt8((Double(color.r) * a / 255).rounded())
            bgra[i * 4 + 3] = UInt8(a.rounded())
        }
        filled.source = Pixels(width: width, height: width, bgra: bgra).bitmap()
        filled.visibility = .visible
        let fill = SolidColorBrush(color)
        for spark in sparks { spark.path.fill = fill }
        if !wasBoosted { startSparks(fill) }
    }

    /// The sparks' figures in the glyph's box (y down), grown from nothing on a timer.
    private func startSparks(_ fill: Brush) {
        guard !WinAppearance.reduceMotion else { return }
        let s = side / SiteControlsGlyph.box
        if sparks.isEmpty {
            for spark in BoostSparks.sparks {
                let star = BoostSparks.starCurves(radius: spark.radius * s)
                // Each quadratic curve as short lines (a point at t on it).
                var points = [WindowsFoundation.Point(x: Float(star.start.x), y: Float(star.start.y))]
                var from = star.start
                for c in star.curves {
                    for k in 1...6 {
                        let t = Double(k) / 6, u = 1 - t
                        points.append(WindowsFoundation.Point(x: Float(u * u * from.x + 2 * u * t * c.control.x + t * t * c.to.x),
                                                              y: Float(u * u * from.y + 2 * u * t * c.control.y + t * t * c.to.y)))
                    }
                    from = c.to
                }
                let path = WinUI.Path()
                path.data = Self.geometry([points], closed: true, filled: true)
                let scale = CompositeTransform()
                scale.scaleX = 0
                scale.scaleY = 0
                path.renderTransform = scale
                try? Canvas.setLeft(path, spark.x * s)
                try? Canvas.setTop(path, spark.y * s)
                root.children.append(path)
                sparks.append((path, scale))
            }
        }
        for spark in sparks { spark.path.fill = fill }
        guard sparkTimer == nil, let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil,
              let timer = try? queue.createTimer() else { return }
        timer.interval = WindowsFoundation.TimeSpan(duration: 33 * 10_000)
        timer.isRepeating = true
        // Held strongly: a glyph that went away stops its own timer on the next tick.
        timer.tick.addHandler { [weak self] _, _ in
            guard let self else { try? timer.stop(); return }
            self.drawSparks()
        }
        sparksBegan = Date()
        drawSparks()
        try? timer.start()
        sparkTimer = timer
    }

    private func drawSparks() {
        let scales = BoostSparks.scales(at: Date().timeIntervalSince(sparksBegan))
        for (spark, scale) in zip(sparks, scales) {
            spark.scale.scaleX = scale
            spark.scale.scaleY = scale
        }
    }

    private func stopSparks() {
        try? sparkTimer?.stop()
        sparkTimer = nil
        for spark in sparks {
            spark.scale.scaleX = 0
            spark.scale.scaleY = 0
        }
    }

    /// One figure per run of points, not filled.
    private static func geometry(_ runs: [[WindowsFoundation.Point]], closed: Bool, filled: Bool = false) -> PathGeometry {
        let figures = PathFigureCollection()
        for run in runs {
            guard let first = run.first else { continue }
            let figure = PathFigure()
            figure.startPoint = first
            figure.isFilled = filled
            figure.isClosed = closed
            let segments = PathSegmentCollection()
            for point in run.dropFirst() {
                let line = LineSegment()
                line.point = point
                segments.append(line)
            }
            figure.segments = segments
            figures.append(figure)
        }
        let geometry = PathGeometry()
        geometry.figures = figures
        return geometry
    }
}
