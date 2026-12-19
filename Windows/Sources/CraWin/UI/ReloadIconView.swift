import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinUI

/// The refresh button's glyph, as Arc's (#1733, CraCore `RefreshButton`): ↻ turns into ✕ only half a second into a
/// load, never in Developer Mode or with Refresh (Ignore Cache), whose double-headed ↻ (`DoubleArrowGlyph`) spins once
/// clockwise as a load starts and once anticlockwise as it ends. The new glyph grows in from 70 % as it fades in, over
/// 150 ms on an ease-out.
@MainActor
final class ReloadIconView {
    let root = Grid()
    private let glyph = FontIcon()
    private let double = WinUI.Path()
    private let turn = CompositeTransform()
    private let swap = CompositeTransform()
    private let size: Double

    private var tracker = RefreshButton.Tracker()
    private var shownGlyph: RefreshButton.Glyph?
    /// What the last `show` was told: ↻ turning into ✕ on its own shows again with it.
    private var last: (key: String, isLoading: Bool, ignoresCache: Bool, developerMode: Bool, ink: Brush)?
    private var recheck: WinAppSDK.DispatcherQueueTimer?
    private var frames: WinAppSDK.DispatcherQueueTimer?
    private var swapStart: Date?
    private var spin: (RefreshButton.Spin, Date)?

    init(size: Double) {
        self.size = size
        root.width = size
        root.height = size
        root.isHitTestVisible = false
        glyph.fontSize = size
        glyph.horizontalAlignment = .center
        glyph.verticalAlignment = .center
        double.data = Self.doubleArrow(size: size)
        double.strokeThickness = DoubleArrowGlyph.screen(size: size).lineWidth
        double.strokeStartLineCap = .round
        double.strokeEndLineCap = .round
        double.strokeLineJoin = .round
        root.children.append(glyph)
        root.children.append(double)
        turn.centerX = size / 2
        turn.centerY = size / 2
        swap.centerX = size / 2
        swap.centerY = size / 2
        root.renderTransform = turn
        glyph.renderTransform = swap
        double.renderTransform = swap
        apply(.reload, ink: UI.brush(255, 255, 255))
    }

    /// `key` names the page shown (a tab, or a Peek over it): a page the button comes to mid-load shows ✕ at once.
    func show(key: String, isLoading: Bool, ignoresCache: Bool, developerMode: Bool, ink: Brush) {
        last = (key, isLoading, ignoresCache, developerMode, ink)
        let update = tracker.update(key: key, isLoading: isLoading, ignoresCache: ignoresCache,
                                    developerMode: developerMode, now: Date())
        try? recheck?.stop()
        recheck = nil
        if let after = update.recheck {
            recheck = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer()
            recheck?.interval = TimeSpan(duration: Int64(max(0.01, after) * 10_000_000))
            recheck?.isRepeating = false
            recheck?.tick.addHandler { [weak self] _, _ in
                guard let self, let last = self.last else { return }
                self.show(key: last.key, isLoading: last.isLoading, ignoresCache: last.ignoresCache,
                          developerMode: last.developerMode, ink: last.ink)
            }
            try? recheck?.start()
        }
        if let s = update.spin { spin = (s, Date()) }
        apply(update.glyph, ink: ink)
        if spin != nil { runFrames() }
    }

    private func apply(_ g: RefreshButton.Glyph, ink: Brush) {
        glyph.foreground = ink
        double.stroke = ink
        if g != shownGlyph {
            // The first glyph comes as it is; a change grows in.
            if shownGlyph != nil { swapStart = Date() }
            shownGlyph = g
            glyph.glyph = WinGlyph.code(g == .stop ? "xmark" : "arrow.clockwise")
            glyph.visibility = g == .ignoreCacheReload ? .collapsed : .visible
            double.visibility = g == .ignoreCacheReload ? .visible : .collapsed
            if swapStart != nil { runFrames() }
        }
    }

    private func runFrames() {
        guard frames == nil else { return draw() }
        frames = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer()
        frames?.interval = TimeSpan(duration: 160_000)
        frames?.isRepeating = true
        frames?.tick.addHandler { [weak self] _, _ in self?.draw() }
        try? frames?.start()
        draw()
    }

    private func draw() {
        let now = Date()
        if let start = swapStart {
            let t = now.timeIntervalSince(start)
            let incoming = RefreshButton.incoming(at: t)
            swap.scaleX = incoming.scale
            swap.scaleY = incoming.scale
            glyph.opacity = incoming.opacity
            double.opacity = incoming.opacity
            if t >= RefreshButton.swapDuration { swapStart = nil }
        }
        if case let (direction, start)? = spin {
            let t = now.timeIntervalSince(start)
            turn.rotation = RefreshButton.spinDegrees(direction, at: t)
            if t >= RefreshButton.spinDuration {
                spin = nil
                turn.rotation = 0
            }
        }
        if swapStart == nil && spin == nil {
            try? frames?.stop()
            frames = nil
        }
    }

    /// Arc's double-headed ↻ as one path: the open circle, its line on into the back head, the back head's lower arm
    /// and the front head on its own.
    private static func doubleArrow(size: Double) -> PathGeometry {
        let s = DoubleArrowGlyph.screen(size: size)
        func point(_ p: DoubleArrowGlyph.Point) -> WindowsFoundation.Point {
            WindowsFoundation.Point(x: Float(p.x), y: Float(p.y))
        }
        let figures = PathFigureCollection()
        func figure(from start: DoubleArrowGlyph.Point, arc: Bool, lines: [DoubleArrowGlyph.Point]) {
            let f = PathFigure()
            f.startPoint = point(start)
            f.isFilled = false
            let segments = PathSegmentCollection()
            // The pinned WinUI projection has no ArcSegment: the circle comes as short lines.
            for p in (arc ? Array(s.arcPoints().dropFirst()) : []) + lines {
                let line = LineSegment()
                line.point = point(p)
                segments.append(line)
            }
            f.segments = segments
            figures.append(f)
        }
        figure(from: s.arcStart, arc: true, lines: s.strokes[0])
        figure(from: s.strokes[1][0], arc: false, lines: Array(s.strokes[1].dropFirst()))
        figure(from: s.strokes[2][0], arc: false, lines: Array(s.strokes[2].dropFirst()))
        let geometry = PathGeometry()
        geometry.figures = figures
        return geometry
    }
}
