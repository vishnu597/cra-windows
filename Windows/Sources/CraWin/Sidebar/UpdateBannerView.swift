import CraCore
import Foundation
import UWP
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
/// The card is white at 82 % over a light space and a faint white over a dark one, as on the Mac;
/// its text and icons take the sidebar's ink.
@MainActor
final class UpdateBannerView {
    let root = Border()
    var onOpen: (String) -> Void = { _ in }
    private var palette = SidebarPalette(SpaceTheme.presets[0])
    private var shown: String?

    init() {
        root.margin = Thickness(left: 8, top: 8, right: 8, bottom: 0)
        root.visibility = .collapsed
        WinUpdater.shared.observe(self) { [weak self] in self?.refresh() }
        refresh()
    }

    func stop() { WinUpdater.shared.stopObserving(self) }

    func apply(palette: SidebarPalette) {
        self.palette = palette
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
        switch kind {
        case .ready(let notice): root.child = readyCard(notice)
        case .updated(_, let rows): root.child = updatedCard(rows)
        }
    }

    // MARK: Cards

    private var ink: (r: UInt8, g: UInt8, b: UInt8) { palette.isDark ? (255, 255, 255) : (20, 20, 24) }

    /// The card's rounded fill, and the grid its parts go in.
    private func card(height: Double?) -> (Border, Grid) {
        let border = Border()
        if let height { border.height = height }
        border.cornerRadius = CornerRadius(topLeft: 10, topRight: 10, bottomRight: 10, bottomLeft: 10)
        border.background = palette.isDark ? UI.brush(255, 255, 255, alpha: 26) : UI.brush(255, 255, 255, alpha: 209)
        let grid = Grid()
        grid.background = UI.clear
        border.child = grid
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

    private func glyph(_ code: String, size: Double, alpha: UInt8) -> FontIcon {
        let icon = FontIcon()
        icon.glyph = code
        icon.fontSize = size
        icon.foreground = UI.brush(ink.r, ink.g, ink.b, alpha: alpha)
        return icon
    }

    private func closeButton() -> Button {
        let close = UI.button(glyph("\u{E711}", size: 9, alpha: 92), padding: Thickness(left: 6, top: 6, right: 6, bottom: 6)) {
            WinUpdater.shared.dismissBanner()
        }
        close.horizontalAlignment = .right
        close.verticalAlignment = .top
        close.margin = Thickness(left: 0, top: 4, right: 4, bottom: 0)
        try? AutomationProperties.setName(close, "Close")
        return close
    }

    private func readyCard(_ notice: UpdateNotice) -> UIElement {
        let (body, card) = self.card(height: 56)
        let words = StackPanel()
        words.orientation = .vertical
        words.verticalAlignment = .center
        words.margin = Thickness(left: 10, top: 0, right: 56, bottom: 0)
        let title = UI.text(notice.title, size: 13, color: UI.brush(ink.r, ink.g, ink.b, alpha: 235))
        title.fontWeight = UWP.FontWeight(weight: 600)
        words.children.append(title)
        words.children.append(UI.text(notice.subtitle, size: 11, color: UI.brush(ink.r, ink.g, ink.b, alpha: 179)))
        card.children.append(words)
        // The heart with a download arrow on it (Segoe Fluent's HeartFill and Download).
        let heart = Grid()
        heart.width = 40
        heart.height = 37
        heart.horizontalAlignment = .right
        heart.verticalAlignment = .center
        heart.margin = Thickness(left: 0, top: 0, right: 10, bottom: 0)
        let fill = glyph("\u{EB52}", size: 32, alpha: 150)
        heart.children.append(fill)
        let arrow = glyph("\u{E896}", size: 13, alpha: 255)
        arrow.foreground = palette.isDark ? UI.brush(40, 40, 44) : UI.brush(255, 255, 255)
        arrow.margin = Thickness(left: 0, top: 0, right: 0, bottom: 3)
        heart.children.append(arrow)
        card.children.append(heart)
        let close = closeButton()
        close.visibility = .collapsed
        card.children.append(close)
        card.pointerEntered.addHandler { _, _ in close.visibility = .visible }
        card.pointerExited.addHandler { _, _ in close.visibility = .collapsed }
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
        let title = UI.text("Cra updated!", size: 14, color: UI.brush(ink.r, ink.g, ink.b, alpha: 235))
        title.fontWeight = UWP.FontWeight(weight: 500)
        title.margin = Thickness(left: 0, top: 0, right: 0, bottom: 6)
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
            tile.background = UI.brush(ink.r, ink.g, ink.b, alpha: 15)
            tile.child = glyph(Self.glyph(for: row), size: 11, alpha: 200)
            tile.verticalAlignment = .center
            line.children.append(tile)
            let name = UI.text(row.title, size: 13, color: UI.brush(ink.r, ink.g, ink.b, alpha: 225))
            name.verticalAlignment = .center
            name.margin = Thickness(left: 8, top: 0, right: 0, bottom: 0)
            line.children.append(name)
            try? Grid.setColumn(name, 1)
            let chevron = glyph("\u{E76C}", size: 9, alpha: 120)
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
        card.children.append(closeButton())
        return body
    }
}
