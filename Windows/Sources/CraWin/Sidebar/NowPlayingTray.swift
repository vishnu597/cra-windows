import CraCore
import Foundation
import UWP
import WinUI

/// Arc's "now playing" player over the bottom of the tab list (issue #33, the Mac's
/// NowPlayingTray): a card for each tab that played sound and isn't on screen (NowPlayingList).
/// At rest only the newest card shows, 33 DIPs tall: the favicon (Back to Tab), previous,
/// play/pause and next. The pointer over it opens every card, oldest on top, 5 apart, each with
/// the tab's title, Picture in Picture for a video and ✕. They open and fold over 0.2 s on Arc's
/// curve (PlayerCardMotion, #1818), the title row riding the card's top edge out from behind the
/// controls as it fades in. Cards are 6 DIP rounded, in Arc's
/// `backgroundExtra` (a deep shade on dark spaces, near-white on light ones); glyphs are white
/// 66 % or black 50 %, a third of that when unavailable. Stock CEF reports no media session, so
/// previous and next are always unavailable, as on the Mac for a page without track handlers.
/// Left: Arc's volume drawer.
@MainActor
final class NowPlayingTray {
    struct Card: Equatable {
        let id: UUID
        let title: String
        let iconKey: String?
        let playing: Bool
        let hasVideo: Bool
    }

    /// Over the bottom of the tab list.
    let root = StackPanel()
    var onShowTab: (UUID) -> Void = { _ in }
    var onTogglePlayback: (UUID) -> Void = { _ in }
    var onPictureInPicture: (UUID) -> Void = { _ in }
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
    private var expanded = false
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

    /// Draws `cards` (oldest first) in the space's colours, `themeColor` its first; nothing changes, nothing is redrawn.
    func show(_ cards: [Card], themeColor: String?, dark: Bool) {
        let tone = NowPlayingTint.arcFill(themeColor: themeColor, dark: dark)
        guard cards != self.cards || dark != self.dark || tone != self.tone else { return }
        self.tone = tone
        self.cards = cards
        self.dark = dark
        root.children.clear()
        titleRows = []
        cardViews = []
        kept = []
        for card in cards {
            let view = makeCard(card)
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
        let full = Self.controlsHeight + Self.titleHeight
        for (i, card) in cardViews.enumerated() {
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

    private func makeCard(_ card: Card) -> FrameworkElement {
        let id = card.id
        let border = Border()
        border.background = fill
        border.cornerRadius = CornerRadius(topLeft: 6, topRight: 6, bottomRight: 6, bottomLeft: 6)
        // The title row at the top, the controls at the bottom and in front: closed, they overlap.
        let stack = Grid()
        border.child = stack

        // The title row: the page's own title (a click goes back to the tab), PiP for a video, ✕.
        let title = Grid()
        title.height = Self.titleHeight
        title.verticalAlignment = .top
        title.columnDefinitions.append(UI.column(UI.star))
        title.columnDefinitions.append(UI.column(UI.auto))
        title.columnDefinitions.append(UI.column(UI.auto))
        let name = UI.text(card.title, size: 13, color: dark ? UI.brush(255, 255, 255, alpha: 235) : UI.brush(0, 0, 0, alpha: 217))
        name.verticalAlignment = .center
        let nameButton = UI.button(name, padding: Thickness(left: 6, top: 2, right: 6, bottom: 2)) { [weak self] in self?.onShowTab(id) }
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
        titleRows.append(title)
        stack.children.append(title)

        // The controls, spread evenly as Arc's HStack.
        let controls = Grid()
        controls.height = Self.controlsHeight
        controls.verticalAlignment = .bottom
        controls.padding = Thickness(left: 6, top: 0, right: 6, bottom: 0)
        for _ in 0..<4 { controls.columnDefinitions.append(UI.column(UI.star)) }
        let icon = UI.button(favicon(card.iconKey), padding: Thickness(left: 4, top: 4, right: 4, bottom: 4)) { [weak self] in self?.onShowTab(id) }
        try? ToolTipService.setToolTip(icon, "Back to Tab")
        let previous = glyphButton("\u{E892}", size: 13, help: nil, enabled: false) {}
        let play = glyphButton(card.playing ? "\u{E769}" : "\u{E768}", size: 13, help: card.playing ? "Pause" : "Play") { [weak self] in
            self?.onTogglePlayback(id)
        }
        let next = glyphButton("\u{E893}", size: 13, help: nil, enabled: false) {}
        for (i, part) in ([icon, previous, play, next] as [FrameworkElement]).enumerated() {
            part.horizontalAlignment = .center
            part.verticalAlignment = .center
            controls.children.append(part)
            try? Grid.setColumn(part, Int32(i))
        }
        stack.children.append(controls)
        kept.append(contentsOf: [border, stack, title, name, nameButton, close, controls, icon, previous, play, next] as [AnyObject])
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
        if let help { try? ToolTipService.setToolTip(button, help) }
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
