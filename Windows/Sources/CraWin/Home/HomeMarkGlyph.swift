import CraCore
import Foundation
import UWP
import WindowsFoundation
import WinUI

/// The Cra mark drawn in XAML: the home page's (HomeMark, four strokes in the space's tones) and the small one in one
/// colour (the Mac's HomeRowMark) that a New Tab's row wears where a favicon goes, and the Default Browser bar leads with.
@MainActor
enum HomeMarkGlyph {
    /// The ink spans about 8...49 across and 9...54 down on the 64 pt canvas: a 48 pt square around it (HomeRowMark).
    private static let crop = CGRect(x: 4.5, y: 7.5, width: 48, height: 48)

    /// The mark in one colour, `size` DIPs square: each segment at its share of `alpha` (HomePage.rowMarkShades), the top
    /// at the full `alpha`, and the top ones behind, as on the home page.
    static func small(size: Double, ink: RGB, alpha: Double) -> Canvas {
        let canvas = Canvas()
        canvas.width = size
        canvas.height = size
        canvas.isHitTestVisible = false
        let s = CGFloat(size) / crop.width
        for i in HomeMark.segments.indices.reversed() {
            let path = WinUI.Path()
            path.strokeStartLineCap = .round
            path.strokeEndLineCap = .round
            path.strokeThickness = Double(HomeMark.stroke * s)
            let shade = Double(HomePage.rowMarkShades[min(i, HomePage.rowMarkShades.count - 1)])
            path.stroke = UI.brush(ink, alpha: UI.byte(alpha * shade))
            path.data = geometry(HomeMark.polyline(i).map { CGPoint(x: ($0.x - crop.minX) * s, y: ($0.y - crop.minY) * s) })
            canvas.children.append(path)
        }
        try? AutomationProperties.setName(canvas, L10n.tr("New Tab"))
        return canvas
    }

    /// An open polyline as a path's geometry.
    static func geometry(_ points: [CGPoint]) -> PathGeometry {
        let figures = PathFigureCollection()
        if let first = points.first {
            let figure = PathFigure()
            figure.startPoint = WindowsFoundation.Point(x: Float(first.x), y: Float(first.y))
            figure.isClosed = false
            figure.isFilled = false
            let segments = PathSegmentCollection()
            for p in points.dropFirst() {
                let line = LineSegment()
                line.point = WindowsFoundation.Point(x: Float(p.x), y: Float(p.y))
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
