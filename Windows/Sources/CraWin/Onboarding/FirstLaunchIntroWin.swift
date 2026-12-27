import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinUI

/// The first launch's intro over the onboarding's cover (FirstLaunchIntroView on the Mac, #1877): Cra's four colours come
/// in one at a time, circle the middle and curl into Cra's mark, which lands on the cover. FirstLaunchIntro (CraCore)
/// holds every position and fade; this draws them. XAML can't multiply one stroke's colour over another's, so once the
/// strokes have curled into the mark its picture takes over from them (FirstLaunchIntro.picture).
@MainActor
final class FirstLaunchIntroWin {
    /// Over the whole card; it takes no clicks.
    let root = Canvas()
    /// How far the cover's parts are in, each frame.
    var onFrame: (FirstLaunchIntro.Cover) -> Void = { _ in }
    var onEnd: () -> Void = {}

    private static let card = FirstLaunchIntro.Place.windowsCard
    /// The mark's yellow, green, red and blue (brand/cra-segments.svg).
    private static let colours = ["#f6c34a", "#4fbe7e", "#f0574f", "#3f6df5"]

    private var ripples: [WinUI.Ellipse] = []
    private var dots: [WinUI.Ellipse] = []
    private var outlines: [WinUI.Path] = []
    private var strokes: [WinUI.Path] = []
    private let mark: WinUI.Image?
    private let markTurn = CompositeTransform()
    private var timer: WinAppSDK.DispatcherQueueTimer?
    private var started: Date?
    private var skippedAt: Double?
    private var ended = false

    /// `mark`: Cra's mark as one picture; without it the strokes stay to the end.
    init(mark: WinUI.Image?) {
        self.mark = mark
        root.isHitTestVisible = false
        try? AutomationProperties.setName(root, L10n.tr("Welcome to Cra"))
        for colour in Self.colours {
            let ripple = WinUI.Ellipse()  // not GDI's Ellipse
            ripple.stroke = UI.brush(colour)
            ripple.strokeThickness = 1.5
            ripples.append(ripple)
            let dot = WinUI.Ellipse()
            dot.fill = UI.brush(colour)
            dots.append(dot)
            outlines.append(Self.path(UI.brush(255, 255, 255)))
            strokes.append(Self.path(UI.brush(colour)))
        }
        for shape in ripples { root.children.append(shape) }
        for shape in dots { root.children.append(shape) }
        // Every white outline first, then the colours, as the mark is drawn.
        for path in outlines { root.children.append(path) }
        for path in strokes { root.children.append(path) }
        if let mark {
            mark.renderTransform = markTurn
            root.children.append(mark)
        }
        draw(at: 0)
    }

    private static func path(_ brush: Brush) -> WinUI.Path {
        let path = WinUI.Path()
        path.stroke = brush
        path.strokeStartLineCap = .round
        path.strokeEndLineCap = .round
        path.strokeLineJoin = .round
        return path
    }

    /// The card is on screen: the show's clock starts, at about 60 frames a second.
    func begin() {
        guard started == nil, !ended else { return }
        guard let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil, let timer = try? queue.createTimer() else { return end() }
        print("Cra: first launch intro: on screen")
        started = Date()
        timer.interval = TimeSpan(duration: 16 * 10_000)
        timer.isRepeating = true
        timer.tick.addHandler { [weak self] _, _ in self?.tick() }
        try? timer.start()
        self.timer = timer
    }

    private var elapsed: Double { started.map { max(0, Date().timeIntervalSince($0)) } ?? 0 }

    /// Escape: the show fades and the cover comes in whole.
    func skip() {
        let t = elapsed
        guard skippedAt == nil, !ended, t < FirstLaunchIntro.length else { return }
        print("Cra: first launch intro: skipped at \(String(format: "%.1f", t)) s")
        guard started != nil else { return end() }
        skippedAt = t
    }

    private func tick() {
        guard !ended else { return }
        if draw(at: elapsed) { end() }
    }

    private func end() {
        guard !ended else { return }
        ended = true
        try? timer?.stop()
        timer = nil
        onEnd()
    }

    /// Draws the show at `t`; true once it is over.
    @discardableResult
    private func draw(at t: Double) -> Bool {
        let frame = FirstLaunchIntro.frame(at: t, skippedAt: skippedAt, in: Self.card)
        guard !frame.ended else { return true }
        root.opacity = frame.show
        for k in dots.indices {
            guard let d = frame.dots.first(where: { $0.colour == k }) else {
                dots[k].opacity = 0
                ripples[k].opacity = 0
                continue
            }
            Self.place(dots[k], center: d.center, size: d.size, opacity: d.opacity)
            Self.place(ripples[k], center: d.center, size: 2 * d.ripple, opacity: d.rippleOpacity)
        }
        // A skipped show holds still as it fades.
        let picture = mark == nil ? nil : FirstLaunchIntro.picture(at: skippedAt ?? t, in: Self.card)
        if let mark {
            mark.opacity = picture?.opacity ?? 0
            if let picture {
                mark.width = picture.size
                mark.height = picture.size
                try? Canvas.setLeft(mark, Double(picture.center.x) - picture.size / 2)
                try? Canvas.setTop(mark, Double(picture.center.y) - picture.size / 2)
                markTurn.centerX = picture.size / 2
                markTurn.centerY = picture.size / 2
                markTurn.rotation = picture.turn
            }
        }
        let drawn = picture?.opacity == 1 ? [] : frame.mark?.strokes ?? []
        for k in strokes.indices {
            guard let s = drawn.first(where: { $0.colour == k }) else {
                outlines[k].opacity = 0
                strokes[k].opacity = 0
                continue
            }
            outlines[k].data = HomeMarkGlyph.geometry(s.points)
            outlines[k].strokeThickness = max(0, s.outline)
            outlines[k].opacity = s.outlineOpacity
            strokes[k].data = HomeMarkGlyph.geometry(s.points)
            strokes[k].strokeThickness = s.width
            strokes[k].opacity = 0.92 + 0.08 * (1 - s.outlineOpacity)
        }
        onFrame(frame.cover)
        return false
    }

    private static func place(_ shape: WinUI.Ellipse, center: CGPoint, size: Double, opacity: Double) {
        shape.width = max(0, size)
        shape.height = max(0, size)
        shape.opacity = opacity
        try? Canvas.setLeft(shape, Double(center.x) - size / 2)
        try? Canvas.setTop(shape, Double(center.y) - size / 2)
    }
}
