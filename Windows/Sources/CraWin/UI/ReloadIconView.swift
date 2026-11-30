import CraCore
import Foundation
import UWP
import WindowsFoundation
import WinUI

/// The native clockwise glyph with Arc's second arrowhead for a site that ignores the cache.
@MainActor
final class ReloadIconView {
    let root = Grid()
    private let glyph = FontIcon()
    private let head = WinUI.Path()

    init(size: Double) {
        root.width = size
        root.height = size
        root.isHitTestVisible = false
        glyph.fontSize = size
        glyph.glyph = WinGlyph.code("arrow.clockwise")
        glyph.horizontalAlignment = .center
        glyph.verticalAlignment = .center
        let points = IgnoreCacheReloadGlyph.extraHead(size: CGSize(width: size, height: size), flipped: true)
        let figure = PathFigure()
        figure.startPoint = WindowsFoundation.Point(x: Float(points[0].x), y: Float(points[0].y))
        figure.isFilled = false
        let segments = PathSegmentCollection()
        for point in points.dropFirst() {
            let line = LineSegment()
            line.point = WindowsFoundation.Point(x: Float(point.x), y: Float(point.y))
            segments.append(line)
        }
        figure.segments = segments
        let figures = PathFigureCollection()
        figures.append(figure)
        let geometry = PathGeometry()
        geometry.figures = figures
        head.data = geometry
        head.strokeThickness = IgnoreCacheReloadGlyph.strokeWidth(width: size)
        head.strokeStartLineCap = .round
        head.strokeEndLineCap = .round
        head.strokeLineJoin = .round
        root.children.append(glyph)
        root.children.append(head)
        show(ReloadControl(isLoading: false, ignoresCache: false), ink: UI.brush(255, 255, 255))
    }

    func show(_ state: ReloadControl, ink: Brush) {
        glyph.glyph = WinGlyph.code(state.isLoading ? "xmark" : "arrow.clockwise")
        glyph.foreground = ink
        head.stroke = ink
        head.visibility = !state.isLoading && state.ignoresCache ? .visible : .collapsed
    }
}
