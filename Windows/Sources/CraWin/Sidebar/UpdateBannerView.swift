import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinUI

/// Arc's software-update sidebar banners above the space dock (the Mac's UpdateBannerView, Arc's
/// SidebarBanner `updateAvailable` and `updateSummary`), from WinUpdater's state:
///
/// - Ready: "An update is ready!" / "Click to restart" (`UpdateNotice`), a 56 DIP card with the
///   title 13 semibold and the subtitle 11 at 10 in, a heart with a download arrow 10 from the
///   right edge, an ✕ on hover. A click restarts into the update.
/// - Updated: "Cra updated!" (14 medium) with an ✕, then rows 31.7 apart (`UpdatedCardRow`: What's
///   new, Sponsor Cra, Star on GitHub until it's clicked), each an icon on a faint 21 DIP tile, its
///   title in 13 and a chevron. A row opens its page in a new tab.
///
/// The card fades from white 94 % at its top left to 58 % (a faint white over a dark space); the
/// heart, icons and text take the space's colour (CraCore `UpdateBannerTones`, the Mac's
/// BannerPalette). The heart is Arc's: a download arrow knocked out of it lifts, dips and springs
/// back while a heart-shaped ripple grows and fades (`UpdateHeart`), when the card appears and
/// over and over while it's hovered.
@MainActor
final class UpdateBannerView {
    let root = Border()
    var onOpen: (String) -> Void = { _ in }
    private var palette = SidebarPalette(SpaceTheme.presets[0])
    private var tones = UpdateBannerTones(themeHex: nil, dark: false)
    private var heart: UpdateHeartView?
    private var cardBorder: Border?
    private var entrance: UpdatedCardMotion?
    private var shown: String?

    init() {
        root.margin = Thickness(left: 8, top: 8, right: 8, bottom: 0)
        root.visibility = .collapsed
        WinUpdater.shared.observe(self) { [weak self] in self?.refresh() }
        refresh()
    }

    func stop() {
        WinUpdater.shared.stopObserving(self)
        heart?.stop()
        entrance?.stop()
    }

    /// `themeHex`: the space's accent, or its first colour, as the app shows the theme now.
    func apply(palette: SidebarPalette, themeHex: String?) {
        self.palette = palette
        tones = UpdateBannerTones(themeHex: themeHex, dark: palette.isDark)
        shown = nil
        refresh()
    }

    private enum Kind {
        case ready(UpdateNotice)
        case updated(version: String, rows: [UpdatedCardRow])

        var key: String {
            switch self {
            case .ready(let notice): "ready \(notice.version)"
            case let .updated(version, rows): "updated \(version) \(rows.map(\.rawValue))"
            }
        }
    }

    private var kind: Kind? {
        let updater = WinUpdater.shared
        if let notice = updater.notice { return .ready(notice) }
        if let version = updater.updatedTo { return .updated(version: version, rows: updater.updatedRows) }
        return nil
    }

    private func refresh() {
        let kind = self.kind
        guard kind?.key != shown else { return }
        shown = kind?.key
        guard let kind else {
            root.child = nil
            root.visibility = .collapsed
            return
        }
        root.visibility = .visible
        heart?.stop()
        heart = nil
        entrance?.stop()
        entrance = nil
        switch kind {
        case .ready(let notice): root.child = readyCard(notice)
        case .updated(_, let rows): root.child = updatedCard(rows)
        }
    }

    // MARK: Cards

    private static func brush(_ tone: UpdateBannerTones.Tone) -> SolidColorBrush {
        UI.brush(tone.color, alpha: UInt8(max(0, min(255, (tone.alpha * 255).rounded()))))
    }

    /// Text in the space's dark tint over a light space, the sidebar's own over a dark one.
    private var titleBrush: Brush {
        if let tone = tones.title { return Self.brush(tone) }
        return palette.text
    }
    private var secondaryBrush: Brush {
        if let tone = tones.secondary { return Self.brush(tone) }
        return palette.secondaryText
    }
    private var tertiaryBrush: Brush {
        if let tone = tones.tertiary { return Self.brush(tone) }
        return UI.brush(255, 255, 255, alpha: 92)
    }

    /// The card's white fill, falling from its top left toward its bottom right.
    private func fill(height: Double, hovered: Bool) -> Brush {
        let (start, end) = hovered ? tones.hoverFill : tones.fill
        let brush = LinearGradientBrush()
        let to = UpdateBannerTones.fillEnd(width: 224, height: height)
        brush.startPoint = WindowsFoundation.Point(x: 0, y: 0)
        brush.endPoint = WindowsFoundation.Point(x: Float(to.x), y: Float(to.y))
        for (alpha, offset) in [(start, 0.0), (end, 1.0)] {
            let stop = GradientStop()
            stop.color = UI.color(.white, alpha: UI.byte(alpha))
            stop.offset = offset
            brush.gradientStops.append(stop)
        }
        return brush
    }

    /// The card's rounded fill, and the grid its parts go in; hovering brightens the fill.
    private func card(height: Double) -> (Border, Grid) {
        let border = Border()
        border.height = height
        border.cornerRadius = CornerRadius(topLeft: 11, topRight: 11, bottomRight: 11, bottomLeft: 11)
        let rest = fill(height: height, hovered: false), hover = fill(height: height, hovered: true)
        border.background = rest
        let grid = Grid()
        grid.background = UI.clear
        border.child = grid
        // Held here: a Border made from Swift is a wrapper that a weak capture would lose.
        cardBorder = border
        border.pointerEntered.addHandler { [weak self] _, _ in self?.cardBorder?.background = hover }
        border.pointerExited.addHandler { [weak self] _, _ in self?.cardBorder?.background = rest }
        return (border, grid)
    }

    /// The row's icon (the Mac's SF Symbols in Segoe Fluent Icons: Heart, GiftboxOpen, FavoriteStar).
    private static func glyph(for row: UpdatedCardRow) -> String {
        switch row {
        case .whatsNew: "\u{EB51}"
        case .sponsor: "\u{F133}"
        case .star: "\u{E734}"
        }
    }

    private func glyph(_ code: String, size: Double, color: Brush) -> FontIcon {
        let icon = FontIcon()
        icon.glyph = code
        icon.fontSize = size
        icon.foreground = color
        return icon
    }

    private func closeButton() -> Button {
        let close = UI.button(glyph("\u{E711}", size: 9, color: tertiaryBrush), padding: Thickness(left: 6, top: 6, right: 6, bottom: 6)) {
            WinUpdater.shared.dismissBanner()
        }
        close.horizontalAlignment = .right
        close.verticalAlignment = .top
        close.margin = Thickness(left: 0, top: 4, right: 4, bottom: 0)
        try? AutomationProperties.setName(close, L10n.tr("Close"))
        return close
    }

    private func readyCard(_ notice: UpdateNotice) -> UIElement {
        let (body, card) = self.card(height: 56)
        let words = StackPanel()
        words.orientation = .vertical
        words.verticalAlignment = .center
        words.margin = Thickness(left: 10, top: 0, right: 56, bottom: 0)
        let title = UI.text(notice.title, size: 13, color: titleBrush)
        title.fontWeight = UWP.FontWeight(weight: 600)
        words.children.append(title)
        words.children.append(UI.text(notice.subtitle, size: 11, color: secondaryBrush))
        card.children.append(words)
        // Arc's heart with the arrow knocked out of it, 40 × 37 and 10 from the right edge.
        let heart = UpdateHeartView(color: Self.brush(tones.heart))
        heart.root.horizontalAlignment = .right
        heart.root.verticalAlignment = .center
        heart.root.margin = Thickness(left: 0, top: 0, right: 10, bottom: 0)
        card.children.append(heart.root)
        self.heart = heart
        heart.play(after: 0.25)
        let close = closeButton()
        close.visibility = .collapsed
        card.children.append(close)
        card.pointerEntered.addHandler { [weak heart] _, _ in
            close.visibility = .visible
            heart?.loops = true
        }
        card.pointerExited.addHandler { [weak heart] _, _ in
            close.visibility = .collapsed
            heart?.loops = false
        }
        let button = UI.button(body, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) {
            WinUpdater.shared.act(on: notice)
        }
        button.horizontalAlignment = .stretch
        button.horizontalContentAlignment = .stretch
        button.cornerRadius = CornerRadius(topLeft: 10, topRight: 10, bottomRight: 10, bottomLeft: 10)
        try? AutomationProperties.setName(button, "\(notice.title) \(notice.subtitle)")
        return button
    }

    private func updatedCard(_ rows: [UpdatedCardRow]) -> UIElement {
        let (body, card) = self.card(height: UpdatedCardRow.cardHeight(rows: rows.count))
        let stack = StackPanel()
        stack.orientation = .vertical
        stack.margin = Thickness(left: 10, top: 9, right: 10, bottom: 8)
        let title = UI.text(L10n.tr("Cra updated!"), size: 14, color: titleBrush)
        title.fontWeight = UWP.FontWeight(weight: 500)
        // 12 in, as on the Mac, with its sparkles just past it.
        title.margin = Thickness(left: 2, top: 0, right: 0, bottom: 6)
        stack.children.append(title)
        for row in rows {
            let line = Grid()
            line.height = 31.7
            line.columnDefinitions.append(UI.column(UI.auto))
            line.columnDefinitions.append(UI.column(UI.star))
            line.columnDefinitions.append(UI.column(UI.auto))
            let tile = Border()
            tile.width = 21
            tile.height = 21
            tile.cornerRadius = CornerRadius(topLeft: 5, topRight: 5, bottomRight: 5, bottomLeft: 5)
            tile.background = Self.brush(tones.tile)
            let icon = glyph(Self.glyph(for: row), size: 11, color: Self.brush(tones.icon))
            tile.child = icon
            tile.verticalAlignment = .center
            line.children.append(tile)
            let name = UI.text(row.title, size: 13, color: titleBrush)
            name.verticalAlignment = .center
            name.margin = Thickness(left: 8, top: 0, right: 0, bottom: 0)
            line.children.append(name)
            try? Grid.setColumn(name, 1)
            let chevron = glyph("\u{E76C}", size: 9, color: Self.brush(tones.icon))
            chevron.verticalAlignment = .center
            line.children.append(chevron)
            try? Grid.setColumn(chevron, 2)
            let button = UI.button(line, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
                WinUpdater.shared.open(row) { url in self?.onOpen(url) }
            }
            button.horizontalAlignment = .stretch
            button.horizontalContentAlignment = .stretch
            try? AutomationProperties.setName(button, row.title)
            stack.children.append(button)
        }
        card.children.append(stack)
        try? title.measure(WindowsFoundation.Size(width: .infinity, height: .infinity))
        let titleWidth = Double(title.desiredSize.width) - 2
        let motion = UpdatedCardMotion(card: body, height: UpdatedCardRow.cardHeight(rows: rows.count),
                                       titleWidth: titleWidth > 0 ? titleWidth : 80, color: Self.brush(tones.accent))
        card.children.append(motion.sparkles)
        card.children.append(closeButton())
        entrance = motion
        motion.start()
        return body
    }
}

/// The ready card's heart (the Mac's UpdateHeartView): Arc's heart with a download arrow knocked
/// out of it, and a heart-shaped ripple behind, drawn from CraCore `UpdateHeart` in a 40 × 37 box.
/// One 2 s cycle plays when the card appears; while `loops` is set it starts the next when one ends.
@MainActor
final class UpdateHeartView {
    let root = Grid()
    private let heart = WinUI.Path()
    private let ripple = WinUI.Path()
    private let rippleScale = CompositeTransform()
    private var timer: WinAppSDK.DispatcherQueueTimer?
    private var begun = Date()
    private var delay = 0.0
    var loops = false {
        didSet { if loops, timer == nil { play(after: 0) } }
    }

    private static let size = (width: 40.0, height: 37.0)
    /// Arc's 247 × 229 box fitted into the view, centred.
    private static let scale = min(size.width / UpdateHeart.box.width, size.height / UpdateHeart.box.height)
    private static let origin = (x: (size.width - UpdateHeart.box.width * scale) / 2,
                                 y: (size.height - UpdateHeart.box.height * scale) / 2)

    init(color: Brush) {
        root.width = Self.size.width
        root.height = Self.size.height
        root.isHitTestVisible = false
        heart.fill = color
        ripple.fill = color
        ripple.opacity = 0
        // Two figures each, filled even-odd (PathGeometry's default): the arrow is a hole in the
        // heart, and the ripple is the band between the heart and a 75 % heart.
        ripple.data = Self.geometry([UpdateHeart.heart(), UpdateHeart.heart(scaledBy: 0.75)])
        rippleScale.centerX = Self.origin.x + UpdateHeart.centre.x * Self.scale
        rippleScale.centerY = Self.origin.y + UpdateHeart.centre.y * Self.scale
        ripple.renderTransform = rippleScale
        drawArrow(0)
        root.children.append(ripple)
        root.children.append(heart)
    }

    private func drawArrow(_ dy: Double) {
        heart.data = Self.geometry([UpdateHeart.heart(), UpdateHeart.arrow(dy: dy)])
    }

    private static func geometry(_ shapes: [[CGPoint]]) -> PathGeometry {
        let figures = PathFigureCollection()
        for points in shapes {
            guard let first = points.first else { continue }
            let figure = PathFigure()
            figure.startPoint = point(first)
            figure.isClosed = true
            figure.isFilled = true
            let segments = PathSegmentCollection()
            for p in points.dropFirst() {
                let line = LineSegment()
                line.point = point(p)
                segments.append(line)
            }
            figure.segments = segments
            figures.append(figure)
        }
        let geometry = PathGeometry()
        geometry.figures = figures
        return geometry
    }

    private static func point(_ p: CGPoint) -> WindowsFoundation.Point {
        WindowsFoundation.Point(x: Float(origin.x + Double(p.x) * scale), y: Float(origin.y + Double(p.y) * scale))
    }

    /// Starts a cycle `delay` seconds from now, at about 60 frames a second.
    func play(after delay: Double) {
        self.delay = delay
        begun = Date()
        guard timer == nil else { return }
        guard let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil,
              let timer = try? queue.createTimer() else { return }
        timer.interval = TimeSpan(duration: 16 * 10_000)
        timer.isRepeating = true
        timer.tick.addHandler { [weak self] _, _ in self?.tick() }
        try? timer.start()
        self.timer = timer
    }

    func stop() {
        try? timer?.stop()
        timer = nil
        drawArrow(0)
        ripple.opacity = 0
    }

    private func tick() {
        let t = Date().timeIntervalSince(begun) - delay
        guard t >= 0 else { return }
        guard t < UpdateHeart.cycle else {
            if loops {
                play(after: 0)
            } else {
                stop()
            }
            return
        }
        drawArrow(UpdateHeart.arrowOffset(at: t))
        let r = UpdateHeart.ripple(at: t)
        rippleScale.scaleX = r.scale
        rippleScale.scaleY = r.scale
        ripple.opacity = r.opacity
    }
}

/// The "Cra updated!" card's motion (the Mac's UpdatedCard.appear and SparklesView): it pops in
/// from 90 % and a slight tilt on a spring while fading in (CraCore `UpdatedCardEntrance`), and
/// the sparkles past its title twinkle in turn for as long as it shows (`UpdateSparkles`).
@MainActor
final class UpdatedCardMotion {
    let sparkles = Canvas()
    private let card: Border
    private let turn = CompositeTransform()
    private var stars: [(path: WinUI.Path, scale: CompositeTransform, star: UpdateSparkles.Star)] = []
    private var timer: WinAppSDK.DispatcherQueueTimer?
    private let begun = Date()

    init(card: Border, height: Double, titleWidth: Double, color: Brush) {
        self.card = card
        let width = 224.0
        turn.centerX = width / 2
        turn.centerY = height / 2
        card.renderTransform = turn
        let box = UpdateSparkles.box(titleWidth: titleWidth, cardWidth: width)
        sparkles.isHitTestVisible = false
        sparkles.horizontalAlignment = .left
        sparkles.verticalAlignment = .top
        sparkles.width = box.width
        sparkles.height = box.height
        sparkles.margin = Thickness(left: box.x, top: box.y, right: 0, bottom: 0)
        for star in UpdateSparkles.stars {
            let path = WinUI.Path()
            path.fill = color
            let outline = UpdateSparkles.outline(size: star.size)
            let figure = PathFigure()
            figure.startPoint = Self.point(outline[0])
            figure.isClosed = true
            figure.isFilled = true
            let segments = PathSegmentCollection()
            for p in outline.dropFirst() {
                let line = LineSegment()
                line.point = Self.point(p)
                segments.append(line)
            }
            figure.segments = segments
            let figures = PathFigureCollection()
            figures.append(figure)
            let geometry = PathGeometry()
            geometry.figures = figures
            path.data = geometry
            let centre = UpdateSparkles.centre(star, width: box.width, height: box.height)
            try? Canvas.setLeft(path, Double(centre.x))
            try? Canvas.setTop(path, Double(centre.y))
            let scale = CompositeTransform()
            path.renderTransform = scale
            sparkles.children.append(path)
            stars.append((path, scale, star))
        }
        draw(0)
    }

    private static func point(_ p: CGPoint) -> WindowsFoundation.Point {
        WindowsFoundation.Point(x: Float(p.x), y: Float(p.y))
    }

    func start() {
        guard timer == nil, let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil,
              let timer = try? queue.createTimer() else {
            draw(UpdatedCardEntrance.settlingDuration)
            return
        }
        timer.interval = TimeSpan(duration: 16 * 10_000)
        timer.isRepeating = true
        timer.tick.addHandler { [weak self] _, _ in
            guard let self else { return }
            self.draw(Date().timeIntervalSince(self.begun))
        }
        try? timer.start()
        self.timer = timer
    }

    func stop() {
        try? timer?.stop()
        timer = nil
    }

    private func draw(_ seconds: Double) {
        let pop = UpdatedCardEntrance.state(at: seconds)
        turn.scaleX = pop.scale
        turn.scaleY = pop.scale
        turn.rotation = pop.rotation
        card.opacity = pop.opacity
        for s in stars {
            let t = UpdateSparkles.twinkle(s.star, at: seconds)
            s.scale.scaleX = t.scale
            s.scale.scaleY = t.scale
            s.path.opacity = t.opacity
        }
    }
}
