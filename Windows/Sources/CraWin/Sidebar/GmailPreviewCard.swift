import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinSDK
import WinUI

/// Arc's Previews card on a Gmail favorite (Settings ▸ General ▸ Show Previews ▸ Google Mail; the
/// Mac's FavoritePreviewCard, CraCore's GmailPreview): resting on the tile reads the inbox's unread
/// mail from Gmail's Atom feed with the space's own sign-in (WinFetch) and shows it in a card
/// hanging from the tile's bottom right, instead of the name tip: sender and age, the subject and
/// two lines of each mail, a ＋ for a new mail, or "No unread emails, you can exhale! 🍃". A mail
/// opens in the favorite. It comes 0.25 s after the pointer lands, once the feed has answered, and
/// goes 0.15 s after the pointer has left the tile and the card (FavoritePreviewMotion).
@MainActor
final class GmailPreviewCard {
    private unowned let sidebar: SidebarView
    var host: () -> HostWindow? = { nil }
    private var window: FloatingWindow?
    private let root = Grid()
    private var kept: [AnyObject] = []
    private var timer: WinAppSDK.DispatcherQueueTimer?
    /// The favorite under the pointer, its tile, and since when.
    private var hovered: (id: UUID, tile: FrameworkElement, since: Double)?
    /// The favorite whose card is up.
    private(set) var shownID: UUID?
    private var outsideSince: Double?
    /// The last inbox read for each feed and profile.
    private var inbox: [String: GmailPreview.Inbox] = [:]
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    init(sidebar: SidebarView) {
        self.sidebar = sidebar
    }

    /// Whether a favorite at `url` gets this card rather than its name tip.
    func previews(_ url: String) -> Bool {
        SidebarTabPreview.kind(for: url, settings: sidebar.store.settings) == .gmail
    }

    private func key(_ id: UUID) -> (feed: String, profile: String?, key: String)? {
        guard let url = sidebar.store.item(id)?.tab?.url, previews(url), let feed = GmailPreview.feedURL(for: url) else { return nil }
        let profile = sidebar.store.profilePath(item: id)
        return (feed, profile, feed + "|" + (profile ?? ""))
    }

    // MARK: Pointer

    func entered(_ id: UUID, tile: FrameworkElement) {
        if shownID == id {
            hovered = (id, tile, now)
            outsideSince = nil
            return
        }
        guard let k = key(id) else { return }
        hovered = (id, tile, now)
        WinFetch.get(k.feed, profilePath: k.profile) { [weak self] status, body in
            guard let self else { return }
            // Arc shows its "exhale" card whenever it has nothing unread to list, signed out included.
            let parsed = status == 200 ? GmailPreview.parse(body) : nil
            self.inbox[k.key] = parsed ?? self.inbox[k.key] ?? GmailPreview.Inbox(unread: 0, mails: [])
            if self.shownID == id, let tile = self.hovered?.tile { self.show(id, tile: tile) }
        }
        startTicking()
    }

    func exited(_ id: UUID) {
        if hovered?.id == id { hovered = nil }
    }

    /// A click on the tile, a scroll, the grid drawn again without it: the card goes at once.
    func dismiss() {
        hovered = nil
        close()
    }

    private func startTicking() {
        if timer == nil {
            timer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer()
            timer?.interval = TimeSpan(duration: 30 * 10_000)
            timer?.isRepeating = true
            timer?.tick.addHandler { [weak self] _, _ in self?.tick() }
        }
        try? timer?.start()
    }

    private func tick() {
        if let h = hovered, h.id != shownID, now - h.since >= FavoritePreviewMotion.showDelay,
           let k = key(h.id), inbox[k.key] != nil, GetKeyState(0x01) >= 0 {
            show(h.id, tile: h.tile)
        }
        if let shownID {
            if hovered?.id == shownID || window?.hasPointer == true {
                outsideSince = nil
            } else if let since = outsideSince {
                if now - since >= FavoritePreviewMotion.closeDelay { close() }
            } else {
                outsideSince = now
            }
        }
        if hovered == nil, shownID == nil { try? timer?.stop() }
    }

    private func close() {
        guard shownID != nil else { return }
        shownID = nil
        outsideSince = nil
        window?.hide()
    }

    // MARK: Card

    private func show(_ id: UUID, tile: FrameworkElement) {
        guard let host = host(), let k = key(id), let mails = inbox[k.key] else { return }
        if window == nil {
            do {
                window = try FloatingWindow(owner: host, content: root)
            } catch {
                print("Cra: the Gmail preview's window could not be made: \(error)")
                return
            }
        }
        let size = build(mails, favorite: id)
        guard let frame = frame(for: tile, size: size, host: host) else { return }
        shownID = id
        outsideSince = nil
        window?.place(origin: frame.origin, size: frame.size)
        window?.showInactive()
        startTicking()
    }

    private func brush(_ ink: FavoritePreviewTones.Ink) -> SolidColorBrush {
        UI.brush(ink.rgb, alpha: UInt8((min(max(ink.alpha, 0), 1) * 255).rounded()))
    }

    /// The card's parts; returns its size in DIPs.
    private func build(_ mails: GmailPreview.Inbox, favorite id: UUID) -> (width: Double, height: Double) {
        root.children.clear()
        root.rowDefinitions.clear()
        kept = []
        let dark = WinAppearance.isDark
        let tones = FavoritePreviewTones(dark: dark)
        root.requestedTheme = dark ? .dark : .light
        root.background = brush(tones.fill)
        root.borderBrush = brush(tones.edge)
        root.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)

        guard !mails.mails.isEmpty else {
            // Arc's "exhale" card: 240 wide, the line and a leaf centred.
            let stack = StackPanel()
            stack.horizontalAlignment = .center
            stack.verticalAlignment = .center
            let line = UI.text(GmailPreview.emptyText, size: 13, color: brush(tones.muted), trimmed: false)
            line.textWrapping = .wrap
            line.textAlignment = .center
            stack.children.append(line)
            let leaf = UI.text("🍃", size: 14, trimmed: false)
            leaf.horizontalAlignment = .center
            stack.children.append(leaf)
            stack.margin = Thickness(left: 16, top: 15.5, right: 16, bottom: 15.5)
            root.children.append(stack)
            root.width = 240
            root.height = 62.5
            return (240, 62.5)
        }

        let width = Double(FavoritePreviewMetrics.width), rowHeight = Double(FavoritePreviewMetrics.mailRowHeight)
        let height = min(Double(mails.mails.count) * (rowHeight + 1) - 1, Double(FavoritePreviewMetrics.maxHeight))
        root.width = width
        root.height = height
        let scroll = ScrollViewer()
        scroll.verticalScrollBarVisibility = .hidden
        scroll.horizontalScrollBarVisibility = .disabled
        let list = StackPanel()
        let now = Date(), inset = Double(FavoritePreviewMetrics.inset)
        for (i, mail) in mails.mails.enumerated() {
            if i > 0 {
                let line = Border()
                line.height = 1
                line.background = brush(tones.line)
                list.children.append(line)
            }
            let row = Grid()
            row.height = rowHeight
            row.background = UI.clear
            let fill = Border()
            fill.cornerRadius = CornerRadius(topLeft: 7, topRight: 7, bottomRight: 7, bottomLeft: 7)
            let h = Double(FavoritePreviewMetrics.hoverInset)
            fill.margin = Thickness(left: h, top: h, right: h, bottom: h)
            row.children.append(fill)
            let text = StackPanel()
            text.margin = Thickness(left: inset, top: 8.5, right: inset, bottom: 0)
            let top = Grid()
            top.columnDefinitions.append(UI.column(UI.star))
            top.columnDefinitions.append(UI.column(UI.auto))
            let from = UI.text(mail.from, size: 13, color: brush(tones.text))
            from.fontWeight = UWP.FontWeight(weight: 600)
            top.children.append(from)
            if let r = mail.received {
                let age = UI.text(GmailPreview.age(of: r, now: now), size: 13, color: brush(tones.text), trimmed: false)
                age.margin = Thickness(left: 6, top: 0, right: 0, bottom: 0)
                top.children.append(age)
                try? Grid.setColumn(age, 1)
            }
            text.children.append(top)
            text.children.append(UI.text(mail.subject, size: 13, color: brush(tones.text)))
            let snippet = UI.text(mail.snippet, size: 12, color: brush(tones.secondary), trimmed: false)
            snippet.textWrapping = .wrap
            snippet.maxLines = 2
            snippet.textTrimming = .characterEllipsis
            text.children.append(snippet)
            row.children.append(text)
            let hover = brush(tones.hover)
            row.pointerEntered.addHandler { [fill] _, _ in fill.background = hover }
            row.pointerExited.addHandler { [fill] _, _ in fill.background = UI.clear }
            if let link = mail.link {
                row.pointerReleased.addHandler { [weak self] _, _ in self?.open(link, in: id) }
            }
            list.children.append(row)
            kept += [row, fill]
        }
        scroll.content = list
        root.children.append(scroll)
        // Arc's round ＋ at the bottom right: a new mail in the favorite's account.
        if let url = sidebar.store.item(id)?.tab?.url, let compose = GmailPreview.composeURL(for: url) {
            let side = Double(FavoritePreviewMetrics.buttonSize)
            let plus = FontIcon()
            plus.glyph = "\u{E710}"  // Add
            plus.fontSize = 13
            plus.foreground = brush(tones.glyph)
            let button = UI.button(plus, fill: brush(tones.plus), padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
                self?.open(compose, in: id)
            }
            button.width = side
            button.height = side
            button.cornerRadius = CornerRadius(topLeft: side / 2, topRight: side / 2, bottomRight: side / 2, bottomLeft: side / 2)
            button.borderBrush = brush(tones.plusRing)
            button.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
            _ = button.resources.insert("ButtonBackgroundPointerOver", brush(tones.plusHover))
            _ = button.resources.insert("ButtonBackgroundPressed", brush(tones.plusHover))
            button.horizontalAlignment = .right
            button.verticalAlignment = .bottom
            let b = Double(FavoritePreviewMetrics.buttonInset)
            button.margin = Thickness(left: 0, top: 0, right: b, bottom: b)
            ArcTip.set(button, "New Email")
            try? AutomationProperties.setName(button, "New Email")
            root.children.append(button)
            kept += [plus, button]
        }
        kept += [scroll, list]
        return (width, height)
    }

    /// Hanging from the tile: its top 3.5 DIPs above the tile's bottom, its left 4 DIPs inside the
    /// tile's right edge (its right 4 inside the tile's left with the sidebar on the right).
    private func frame(for tile: FrameworkElement, size: (width: Double, height: Double),
                       host: HostWindow) -> (origin: PointInt32, size: SizeInt32)? {
        guard let hwnd = HWND(bitPattern: host.hwnd),
              let transform = try? tile.transformToVisual(nil),
              let at = try? transform.transformPoint(WindowsFoundation.Point(x: 0, y: 0)) else { return nil }
        let scale = host.scale
        var client = POINT(x: 0, y: 0)
        _ = ClientToScreen(hwnd, &client)
        let column = host.columnOrigin
        let originX = Double(client.x + column.x) / scale, originY = Double(client.y + column.y) / scale
        let left = originX + Double(at.x), right = left + tile.actualWidth
        let bottom = originY + Double(at.y) + tile.actualHeight
        let x = host.sidebarSide == .right ? left + 4 - size.width : right - 4
        let y = bottom - 3.5
        return (PointInt32(x: Int32((x * scale).rounded()), y: Int32((y * scale).rounded())),
                SizeInt32(width: Int32((size.width * scale).rounded()), height: Int32((size.height * scale).rounded())))
    }

    /// A mail or the ＋: the card goes and the favorite opens on it.
    private func open(_ url: String, in id: UUID) {
        dismiss()
        sidebar.actions?.open(url, inTab: id)
        if let host = host(), let hwnd = HWND(bitPattern: host.hwnd) { _ = SetForegroundWindow(hwnd) }
    }
}
