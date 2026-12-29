import CraCore
import Foundation
import UWP
import WinUI
import WindowsFoundation

/// Sidebar playback for background pages. The controls use the same five slot
/// centres as the Mac, with 15 second skips for seekable players on stock CEF.
/// Keep the controls stable while the clock advances and the pointer opens
/// the title, volume drawer and optional artwork.
@MainActor
final class NowPlayingTray {
    struct Card: Equatable {
        let id: UUID
        let title: String
        let artist: String
        let iconKey: String?
        let playing: Bool
        let hasVideo: Bool
        let canSeek: Bool
        let canAdjust: Bool
        let muted: Bool
        let coverID: UUID?
    }

    /// Over the bottom of the tab list.
    let root = StackPanel()
    var onShowTab: (UUID) -> Void = { _ in }
    var onTogglePlayback: (UUID) -> Void = { _ in }
    var onPictureInPicture: (UUID) -> Void = { _ in }
    var onExpand: () -> Void = {}
    var onAdjust: (UUID, SidebarMediaProbe.Action) -> Void = { _, _ in }
    var onDismiss: (UUID) -> Void = { _ in }
    /// The room the resting player takes from the bottom of the tab list (0 with no card).
    var onRestingHeight: (Double) -> Void = { _ in }

    static let controlsHeight = 33.0
    static let titleHeight = 32.5
    static let gap = 5.0

    private let favicons: Favicons
    private var cards: [Card] = []
    private var dark = false
    /// The cards' colour, opaque: open, they cover the list's last rows.
    private var tone = RGB.black
    private(set) var expanded = false
    /// Each card's title row, and the cards, oldest first: only the last one shows while the player rests.
    private var titleRows: [FrameworkElement] = []
    private var cardViews: [FrameworkElement] = []
    /// How far open the player is, 0 to 1.
    private var openness: Tween!
    /// A WinRT control made in Swift is only a wrapper, freed once Swift lets go of it.
    private var kept: [AnyObject] = []

    init(favicons: Favicons = .shared) {
        self.favicons = favicons
        root.orientation = .vertical
        root.verticalAlignment = .bottom
        root.margin = Thickness(left: 0, top: 0, right: 0, bottom: 6)
        root.visibility = .collapsed
        // A clear fill, so the gaps between open cards keep the pointer over the player.
        root.background = UI.clear
        root.pointerEntered.addHandler { [weak self] _, _ in self?.setExpanded(true) }
        root.pointerExited.addHandler { [weak self] _, _ in self?.setExpanded(false) }
        openness = Tween(0) { [weak self] progress in self?.place(progress) }
    }

    private var island = false
    private var gradient = false
    private var volumeID: UUID?
    private var scales: [UUID: PlayerScale] = [:]
    private var scrubbers: [UUID: PlayerScale] = [:]
    private var drawers: [UUID: FrameworkElement] = [:]
    private var backgrounds: [UUID: (Border, Brush)] = [:]

    /// Updating time and volume must not rebuild the tree under a drag.
    func show(_ cards: [Card], themeColor: String?, dark: Bool, settings: AppSettings, pages: [UUID: WinPlayerPage]) {
        var tone = NowPlayingTint.arcFill(themeColor: themeColor, dark: dark)
        if settings.nowPlayingTint == .theme, let ground = HexColor.components(themeColor ?? "") {
            let base = dark ? SpaceTheme.shadedDark(themeColor) : RGB(ground.r, ground.g, ground.b)
            let c = NowPlayingTint.themeFill(ground: (base.r, base.g, base.b), dark: dark)
            tone = RGB(c.r, c.g, c.b)
        }
        let island = settings.nowPlayingStyle == .island
        let gradient = settings.nowPlayingArtworkGradient
        defer {
            for card in cards {
                guard let s = pages[card.id]?.sample else { continue }
                if let v = s.volume { scales[card.id]?.display(v, label: "\(Int((v * 100).rounded()))%") }
                if let t = s.media.position, let d = s.media.duration, d > 0, d.isFinite, t.isFinite, t < 1e9 {
                    scrubbers[card.id]?.display(t / d, label: NowPlayingIsland.timeLabel(t))
                }
            }
        }
        guard cards != self.cards || dark != self.dark || tone != self.tone || self.island != island
                || self.gradient != gradient else { return }
        self.island = island
        self.gradient = gradient
        scales = [:]
        scrubbers = [:]
        drawers = [:]
        backgrounds = [:]
        if !cards.contains(where: { $0.id == volumeID && $0.canAdjust }) { volumeID = nil }
        self.tone = tone
        self.cards = cards
        self.dark = dark
        root.children.clear()
        titleRows = []
        cardViews = []
        kept = []
        for card in cards {
            let view = makeCard(card, cover: pages[card.id]?.cover)
            cardViews.append(view)
            root.children.append(view)
        }
        root.visibility = cards.isEmpty ? .collapsed : .visible
        if cards.isEmpty {
            expanded = false
            openness.set(0)
        } else {
            // Drawn again as open as it was; a motion under way goes on.
            place(openness.value)
        }
        onRestingHeight(cards.isEmpty ? 0 : Self.controlsHeight + root.margin.bottom + Self.gap)
    }

    private func setExpanded(_ open: Bool) {
        guard open != expanded, !cards.isEmpty || !open else { return }
        expanded = open
        if open { onExpand() } else { volumeID = nil }
        let c = PlayerCardMotion.curve
        openness.go(to: open ? 1 : 0, duration: PlayerCardMotion.duration, curve: TimingCurve(c.x1, c.y1, c.x2, c.y2))
    }

    /// Lays the cards out `progress` of the way open. The front card grows up from its controls; the title row sits at
    /// the card's top, so it rides that edge (PlayerCardMotion.titleDrop). The cards behind grow from nothing above it.
    private func place(_ progress: Double) {
        let shown: Visibility = progress > 0 ? .visible : .collapsed
        for row in titleRows {
            row.visibility = shown
            row.opacity = progress
            // Folding, or behind the controls still, it takes no clicks.
            row.isHitTestVisible = expanded
        }
        for (i, card) in cardViews.enumerated() {
            let entry = cards[i], id = entry.id
            let volume = volumeID == id
            drawers[id]?.visibility = volume ? .visible : .collapsed
            if let (border, paint) = backgrounds[id] { border.background = progress > 0 ? paint : fill }
            let header = island ? 48.0 : Self.titleHeight
            let full = Self.controlsHeight + header + (volume ? 32.0 : 0) + (island && entry.canSeek ? 32.0 : 0)
            guard i < cardViews.count - 1 else {
                card.height = full - PlayerCardMotion.titleDrop(openHeight: full, restingHeight: Self.controlsHeight, progress: progress)
                continue
            }
            card.visibility = shown
            card.opacity = progress
            card.height = full * progress
            card.margin = Thickness(left: 0, top: 0, right: 0, bottom: Self.gap * progress)
        }
    }

    // MARK: A card

    private var fill: Brush { UI.brush(tone) }
    private var ink: Brush { dark ? UI.brush(255, 255, 255, alpha: 168) : UI.brush(0, 0, 0, alpha: 128) }
    private var faintInk: Brush { dark ? UI.brush(255, 255, 255, alpha: 56) : UI.brush(0, 0, 0, alpha: 43) }

    private func makeCard(_ card: Card, cover: WinPlayerPage.Cover?) -> FrameworkElement {
        let id = card.id
        let border = Border()
        border.background = fill
        if gradient, let cover {
            let brush = LinearGradientBrush()
            brush.startPoint = WindowsFoundation.Point(x: 0, y: 0)
            brush.endPoint = WindowsFoundation.Point(x: 1, y: 1)
            for (index, colour) in cover.colours.enumerated() {
                let stop = GradientStop()
                stop.offset = Double(index) / 3
                stop.color = UI.color(tone.mixed(with: colour, dark ? 0.32 : 0.28))
                brush.gradientStops.append(stop)
            }
            backgrounds[id] = (border, brush)
        }
        border.cornerRadius = CornerRadius(topLeft: 6, topRight: 6, bottomRight: 6, bottomLeft: 6)
        // The title row at the top, the controls at the bottom and in front: closed, they overlap.
        let stack = Grid()
        border.child = stack

        // The title row: the page's own title (a click goes back to the tab), PiP for a video, ✕.
        let upper = StackPanel()
        upper.verticalAlignment = .top
        upper.orientation = .vertical
        let title = Grid()
        title.height = island ? 48 : Self.titleHeight
        title.verticalAlignment = .top
        title.columnDefinitions.append(UI.column(UI.star))
        title.columnDefinitions.append(UI.column(UI.auto))
        title.columnDefinitions.append(UI.column(UI.auto))
        let name = UI.text(card.title, size: 13, color: dark ? UI.brush(255, 255, 255, alpha: 235) : UI.brush(0, 0, 0, alpha: 217))
        name.verticalAlignment = .center
        let label = Grid()
        label.columnDefinitions.append(UI.column(UI.auto))
        label.columnDefinitions.append(UI.column(UI.star))
        if island {
            let picture: FrameworkElement
            if let bitmap = cover?.pixels.bitmap() { picture = UI.image(bitmap, size: 32) }
            else { picture = favicon(card.iconKey) }
            picture.margin = Thickness(left: 0, top: 0, right: 7, bottom: 0)
            label.children.append(picture)
            kept.append(picture)
        }
        let words = StackPanel()
        words.verticalAlignment = .center
        words.children.append(name)
        if island, !card.artist.isEmpty { words.children.append(UI.text(card.artist, size: 11, color: ink)) }
        label.children.append(words)
        try? Grid.setColumn(words, 1)
        let nameButton = UI.button(label, padding: Thickness(left: 6, top: 2, right: 6, bottom: 2)) { [weak self] in self?.onShowTab(id) }
        nameButton.horizontalAlignment = .stretch
        nameButton.horizontalContentAlignment = .left
        nameButton.margin = Thickness(left: 8, top: 4, right: 0, bottom: 0)
        title.children.append(nameButton)
        if card.hasVideo {
            let pip = glyphButton("\u{E8A7}", size: 12, help: "Open Picture in Picture") { [weak self] in self?.onPictureInPicture(id) }
            title.children.append(pip)
            try? Grid.setColumn(pip, 1)
        }
        let close = glyphButton("\u{E711}", size: 12, help: "Close Mini Player") { [weak self] in self?.onDismiss(id) }
        close.margin = Thickness(left: 0, top: 4, right: 6, bottom: 0)
        title.children.append(close)
        try? Grid.setColumn(close, 2)
        upper.children.append(title)

        if island, card.canSeek {
            let seek = PlayerScale(help: "Playback position") { [weak self] in self?.onAdjust(id, .seek($0)) }
            scrubbers[id] = seek
            upper.children.append(seek.root)
        }
        if card.canAdjust {
            let volume = PlayerScale(help: "Volume") { [weak self] in self?.onAdjust(id, .volume($0)) }
            scales[id] = volume
            let row = Grid()
            row.columnDefinitions.append(UI.column(UI.auto))
            row.columnDefinitions.append(UI.column(UI.star))
            let mute = glyphButton(card.muted ? "\u{E74F}" : "\u{E767}", size: 12, help: card.muted ? "Unmute" : "Mute") { [weak self] in
                self?.onAdjust(id, .mute)
            }
            row.children.append(mute)
            row.children.append(volume.root)
            try? Grid.setColumn(volume.root, 1)
            drawers[id] = row
            upper.children.append(row)
            kept.append(mute)
        }
        titleRows.append(upper)
        stack.children.append(upper)

        let controls = Canvas()
        controls.height = Self.controlsHeight
        controls.verticalAlignment = .bottom
        let icon = UI.button(favicon(card.iconKey), padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in self?.onShowTab(id) }
        try? ToolTipService.setToolTip(icon, "Back to Tab")
        try? AutomationProperties.setName(icon, "Back to Tab")
        let previous = glyphButton("\u{E892}", size: 13, help: "Back 15 seconds", enabled: card.canSeek) { [weak self] in
            self?.onAdjust(id, .back)
        }
        let play = glyphButton(card.playing ? "\u{E769}" : "\u{E768}", size: 13, help: card.playing ? "Pause" : "Play") { [weak self] in
            self?.onTogglePlayback(id)
        }
        let next = glyphButton("\u{E893}", size: 13, help: "Forward 15 seconds", enabled: card.canSeek) { [weak self] in
            self?.onAdjust(id, .ahead)
        }
        let volume = glyphButton(card.muted ? "\u{E74F}" : "\u{E767}", size: 14, help: "Volume", enabled: card.canAdjust) { [weak self] in
            guard let self else { return }
            self.volumeID = self.volumeID == id ? nil : id
            self.setExpanded(true)
            self.place(self.openness.value)
        }
        let parts = [icon, previous, play, next, volume]
        for part in parts {
            part.minWidth = 0
            part.height = Self.controlsHeight
            part.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
            controls.children.append(part)
        }
        controls.sizeChanged.addHandler { [weak controls] _, _ in
            guard let controls, controls.actualWidth > 0 else { return }
            let width = controls.actualWidth
            let centres = PlayerControlsRow.centres(width: width)
            let hit = max(16, min(32, centres[2] - centres[1]))
            for (part, centre) in zip(parts, centres) {
                part.width = hit
                try? Canvas.setLeft(part, centre - hit / 2)
                try? Canvas.setTop(part, 0)
            }
        }
        stack.children.append(controls)
        kept.append(contentsOf: [border, stack, title, name, nameButton, close, controls, icon, previous, play, next, volume] as [AnyObject])
        return border
    }

    private func glyphButton(_ glyph: String, size: Double, help: String?, enabled: Bool = true,
                             _ action: @escaping @MainActor () -> Void) -> Button {
        let icon = FontIcon()
        icon.glyph = glyph
        icon.fontSize = size
        icon.foreground = enabled ? ink : faintInk
        let button = UI.button(icon, padding: Thickness(left: 6, top: 5, right: 6, bottom: 5), action)
        button.verticalAlignment = .center
        // Unavailable: no hover, no tooltip (Arc's dimmed track buttons).
        button.isEnabled = enabled
        if let help {
            try? ToolTipService.setToolTip(button, L10n.lookup(help))
            try? AutomationProperties.setName(button, L10n.lookup(help))
        }
        kept.append(icon)
        return button
    }

    private func favicon(_ key: String?) -> FrameworkElement {
        if let bitmap = favicons.bitmap(forKey: key, onDark: dark) { return UI.image(bitmap, size: 16) }
        let globe = FontIcon()
        globe.glyph = WinGlyph.code("globe")
        globe.fontSize = 13
        globe.width = 16
        globe.foreground = ink
        return globe
    }
}

/// Share the Boost editor's drag control and expose two keyboard buttons.
@MainActor
private final class PlayerScale {
    let root = Grid()
    private let slider: FractionSlider
    private let value = UI.text("", size: 11)
    private let changed: (Double) -> Void
    private var fraction = 0.0
    private var ignoreUntil = Date.distantPast

    init(help: String, changed: @escaping (Double) -> Void) {
        self.changed = changed
        slider = FractionSlider(value: 0, stretches: true, changed: changed)
        root.height = 32
        root.margin = Thickness(left: 4, top: 0, right: 7, bottom: 0)
        for column in [UI.auto, UI.star, UI.auto, UI.auto] { root.columnDefinitions.append(UI.column(column)) }
        value.verticalAlignment = .center
        value.margin = Thickness(left: 3, top: 0, right: 0, bottom: 0)
        slider.root.verticalAlignment = .center
        let less = step("−", help: help, by: -0.05)
        let more = step("+", help: help, by: 0.05)
        for (i, part) in ([less, slider.root, more, value] as [FrameworkElement]).enumerated() {
            root.children.append(part)
            try? Grid.setColumn(part, Int32(i))
        }
    }

    private func step(_ text: String, help: String, by delta: Double) -> Button {
        let b = UI.button(UI.text(text, size: 14), padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
            guard let self else { return }
            self.fraction = min(1, max(0, self.fraction + delta))
            self.slider.display(self.fraction)
            self.ignoreUntil = Date().addingTimeInterval(0.25)
            self.changed(self.fraction)
        }
        b.minWidth = 0
        b.width = 22
        try? AutomationProperties.setName(b, L10n.lookup(help) + " " + text + " 5%")
        return b
    }

    func display(_ fraction: Double, label: String) {
        value.text = label
        guard Date() >= ignoreUntil else { return }
        self.fraction = min(1, max(0, fraction))
        slider.display(self.fraction)
    }
}
