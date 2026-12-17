import CraCore
import Foundation
import UWP
import WindowsFoundation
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

    /// `side`: the glyph's box in DIPs (Arc's is 18 on the address field's buttons).
    init(side: Double) {
        root.width = side
        root.height = side
        root.isHitTestVisible = false
        let s = side / SiteControlsGlyph.box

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

    /// One figure per run of points, not filled.
    private static func geometry(_ runs: [[WindowsFoundation.Point]], closed: Bool) -> PathGeometry {
        let figures = PathFigureCollection()
        for run in runs {
            guard let first = run.first else { continue }
            let figure = PathFigure()
            figure.startPoint = first
            figure.isFilled = false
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
