import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinSDK
import WinUI

/// Arc's Previews card on a Gmail or Google Calendar favorite (Settings ▸ Links ▸ Show Previews;
/// the Mac's FavoritePreviewCard, CraCore's GmailPreview and CalendarPreview). Calendar: the Live
/// Calendar's day (LiveCalendarWin) on Arc's timeline, an hour per 42 DIPs from the current hour,
/// the cream now line, events in columns where they overlap with a Join on a call, and the gear
/// (Last fetch, Refresh, Disable Live Calendar) and ＋; signed out, a Sign In card. Gmail: resting
/// on the tile reads the inbox's unread
/// mail from Gmail's Atom feed with the space's own sign-in (WinFetch) and shows it in a card
/// hanging from the tile's bottom right, instead of the name tip: sender and age, the subject and
/// two lines of each mail, a ＋ for a new mail, or "No unread emails, you can exhale! 🍃". A mail
/// opens in the favorite. It comes 0.25 s after the pointer lands, once the feed has answered, and
/// goes 0.15 s after the pointer has left the tile and the card (FavoritePreviewMotion).
@MainActor
final class FavoritePreviewWin {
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
        // The calendar card follows its events and the clock.
        LiveCalendarWin.shared.listen { [weak self] in
            guard let self, let id = self.shownID, self.kind(id) == .calendar, let tile = self.hovered?.tile ?? self.shownTile else { return }
            self.show(id, tile: tile)
        }
    }

    /// The tile the card hangs from.
    private var shownTile: FrameworkElement?
    /// The calendar card's gear.
    private var gearButton: Button?

    /// Whether a favorite at `url` gets this card rather than its name tip.
    func previews(_ url: String) -> Bool {
        let kind = SidebarTabPreview.kind(for: url, settings: sidebar.store.settings)
        return kind == .gmail || kind == .calendar
    }

    private func kind(_ id: UUID) -> SidebarTabPreview? {
        guard let url = sidebar.store.item(id)?.tab?.url else { return nil }
        let kind = SidebarTabPreview.kind(for: url, settings: sidebar.store.settings)
        return kind == .gmail || kind == .calendar ? kind : nil
    }

    private func key(_ id: UUID) -> (feed: String, profile: String?, key: String)? {
        guard let url = sidebar.store.item(id)?.tab?.url, kind(id) == .gmail, let feed = GmailPreview.feedURL(for: url) else { return nil }
        let profile = sidebar.store.profilePath(item: id)
        return (feed, profile, feed + "|" + (profile ?? ""))
    }

    private func calendar(_ id: UUID) -> (favorite: String, profile: String?)? {
        guard let url = sidebar.store.item(id)?.tab?.url, kind(id) == .calendar else { return nil }
        return (url, sidebar.store.profilePath(item: id))
    }

    /// The card has what it shows: Gmail's feed has answered, or the calendar has been read.
    private func ready(_ id: UUID) -> Bool {
        if let k = key(id) { return inbox[k.key] != nil }
        if let c = calendar(id) { return LiveCalendarWin.shared.state(for: c.favorite, profilePath: c.profile)?.fetched != nil }
        return false
    }

    // MARK: Pointer

    func entered(_ id: UUID, tile: FrameworkElement) {
        if shownID == id {
            hovered = (id, tile, now)
            outsideSince = nil
            return
        }
        if let c = calendar(id) {
            hovered = (id, tile, now)
            LiveCalendarWin.shared.refresh(favorite: c.favorite, profilePath: c.profile, ifOlderThan: 60)
            startTicking()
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
           ready(h.id), GetKeyState(0x01) >= 0 {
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
        shownTile = nil
        outsideSince = nil
        window?.hide()
    }

    // MARK: Card

    private func show(_ id: UUID, tile: FrameworkElement) {
        guard let host = host() else { return }
        let size: (width: Double, height: Double)
        if let k = key(id), let mails = inbox[k.key] {
            prepareWindow(host)
            size = build(mails, favorite: id)
        } else if let c = calendar(id), let state = LiveCalendarWin.shared.state(for: c.favorite, profilePath: c.profile) {
            prepareWindow(host)
            size = buildCalendar(state, favorite: c.favorite, profile: c.profile, id: id)
        } else {
            return
        }
        guard window != nil, let frame = frame(for: tile, size: size, host: host) else { return }
        shownID = id
        shownTile = tile
        outsideSince = nil
        window?.place(origin: frame.origin, size: frame.size)
        window?.showInactive()
        startTicking()
    }

    private func prepareWindow(_ host: HostWindow) {
        if window == nil {
            do {
                window = try FloatingWindow(owner: host, content: root)
            } catch {
                print("Cra: the preview's window could not be made: \(error)")
            }
        }
    }

    private func brush(_ ink: FavoritePreviewTones.Ink) -> SolidColorBrush {
        UI.brush(ink.rgb, alpha: UInt8((min(max(ink.alpha, 0), 1) * 255).rounded()))
    }

    /// The card's parts; returns its size in DIPs.
    private func build(_ mails: GmailPreview.Inbox, favorite id: UUID) -> (width: Double, height: Double) {
        let tones = styleRoot()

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

    /// The card's frame, its fill and edge in the tones for Windows' app mode.
    private func styleRoot() -> FavoritePreviewTones {
        root.children.clear()
        root.rowDefinitions.clear()
        kept = []
        let dark = WinAppearance.isDark
        let tones = FavoritePreviewTones(dark: dark)
        root.requestedTheme = dark ? .dark : .light
        root.background = brush(tones.fill)
        root.borderBrush = brush(tones.edge)
        root.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        return tones
    }

    /// Arc's round buttons at the bottom right, right to left.
    @discardableResult
    private func roundButtons(_ buttons: [(glyph: String, label: String, light: Bool, action: @MainActor () -> Void)],
                              tones: FavoritePreviewTones) -> [Button] {
        var made: [Button] = []
        let side = Double(FavoritePreviewMetrics.buttonSize), inset = Double(FavoritePreviewMetrics.buttonInset)
        let row = StackPanel()
        row.orientation = .horizontal
        row.spacing = Double(FavoritePreviewMetrics.buttonGap)
        row.horizontalAlignment = .right
        row.verticalAlignment = .bottom
        row.margin = Thickness(left: 0, top: 0, right: inset, bottom: inset)
        for b in buttons {
            let icon = FontIcon()
            icon.glyph = b.glyph
            icon.fontSize = 13
            icon.foreground = brush(tones.glyph)
            let button = Button()
            button.content = icon
            button.clickMode = .press
            button.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
            button.width = side
            button.height = side
            button.background = brush(b.light ? tones.gear : tones.plus)
            button.cornerRadius = CornerRadius(topLeft: side / 2, topRight: side / 2, bottomRight: side / 2, bottomLeft: side / 2)
            button.borderBrush = brush(b.light ? tones.gearRing : tones.plusRing)
            button.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
            _ = button.resources.insert("ButtonBackgroundPointerOver", brush(b.light ? tones.gearHover : tones.plusHover))
            _ = button.resources.insert("ButtonBackgroundPressed", brush(b.light ? tones.gearHover : tones.plusHover))
            let action = b.action
            button.click.addHandler { _, _ in action() }
            ArcTip.set(button, b.label)
            try? AutomationProperties.setName(button, b.label)
            row.children.append(button)
            kept += [icon, button]
            made.append(button)
        }
        root.children.append(row)
        kept.append(row)
        return made
    }

    /// Arc's Calendar card: 238 × 255, today on a timeline from the current hour 13 DIPs under the
    /// top; or, signed out, a line and Sign In.
    private func buildCalendar(_ state: LiveCalendarWin.State, favorite: String, profile: String?, id: UUID) -> (width: Double, height: Double) {
        let tones = styleRoot()
        let width = Double(FavoritePreviewMetrics.width)
        root.width = width
        if state.signedOut {
            let stack = StackPanel()
            stack.spacing = 8
            stack.margin = Thickness(left: 16, top: 14, right: 16, bottom: 14)
            let line = UI.text("Sign in to Google Calendar to see today's meetings here.", size: 13, color: brush(tones.muted), trimmed: false)
            line.textWrapping = .wrap
            line.textAlignment = .center
            stack.children.append(line)
            let signIn = UI.button("Sign In") { [weak self] in self?.open(favorite, in: id) }
            signIn.horizontalAlignment = .center
            stack.children.append(signIn)
            root.children.append(stack)
            try? stack.measure(WindowsFoundation.Size(width: Float(width), height: .infinity))
            let height = Double(stack.desiredSize.height).rounded(.up)
            root.height = height
            kept += [stack, signIn]
            return (width, height)
        }
        let height = Double(FavoritePreviewMetrics.calendarHeight), hour = Double(FavoritePreviewMetrics.hourHeight)
        root.height = height
        let scroll = ScrollViewer()
        scroll.verticalScrollBarVisibility = .hidden
        scroll.horizontalScrollBarVisibility = .disabled
        let canvas = Canvas()
        canvas.width = width - 2
        canvas.height = 24 * hour
        for h in 0..<24 {
            let line = Border()
            line.width = width - 2
            line.height = 1
            line.background = brush(tones.line)
            canvas.children.append(line)
            try? Canvas.setTop(line, Double(h) * hour)
            let label = UI.text(CalendarPreview.hourLabel(h), size: 11, color: brush(tones.secondary), trimmed: false)
            canvas.children.append(label)
            try? Canvas.setLeft(label, 5)
            try? Canvas.setTop(label, Double(h) * hour + 3)
        }
        let date = Date()
        // The now line under the events, so it never runs through a title.
        let nowY = date.timeIntervalSince(Calendar.current.startOfDay(for: date)) / 3600 * hour
        let left = Double(FavoritePreviewMetrics.eventsLeft), right = Double(FavoritePreviewMetrics.eventsRight)
        let dot = WinUI.Ellipse()  // not GDI's Ellipse
        dot.width = 6
        dot.height = 6
        dot.fill = brush(tones.now)
        canvas.children.append(dot)
        try? Canvas.setLeft(dot, left - 3)
        try? Canvas.setTop(dot, nowY - 3)
        let nowLine = Border()
        nowLine.width = max(0, width - 2 - left - right - 3)
        nowLine.height = 1.5
        nowLine.background = brush(tones.now)
        canvas.children.append(nowLine)
        try? Canvas.setLeft(nowLine, left + 3)
        try? Canvas.setTop(nowLine, nowY - 0.75)
        let span = width - 2 - left - right
        for p in CalendarPreview.layout(state.events, day: date, hourHeight: CGFloat(hour)) {
            let w = span / Double(p.columns)
            let block = eventBlock(p.event, now: date, compact: p.height < 30, tones: tones, favorite: id)
            block.width = max(0, w - 2)
            block.height = max(0, Double(p.height) - 2)
            canvas.children.append(block)
            try? Canvas.setLeft(block, left + Double(p.column) * w)
            try? Canvas.setTop(block, Double(p.top) + 1)
        }
        scroll.content = canvas
        root.children.append(scroll)
        // The current hour's line 13 DIPs under the card's top, as Arc opens it.
        let current = Double(Calendar.current.component(.hour, from: date)) * hour
        _ = try? scroll.changeView(nil, max(0, current - 13), nil, true)
        kept += [scroll, canvas]
        // The gear's menu hangs from the gear, found again by the card (no weak WinRT wrappers).
        gearButton = roundButtons([
            ("\u{E713}", "Calendar Settings", true, { [weak self] in
                guard let self, let gear = self.gearButton else { return }
                self.showGear(from: gear, favorite: favorite, profile: profile)
            }),
            ("\u{E710}", "New Event", false, { [weak self] in
                if let url = CalendarPreview.newEventURL(for: favorite) { self?.open(url, in: id) }
            }),
        ], tones: tones).first
        return (width, height)
    }

    /// An event on the timeline: title and time (on one line under half an hour), a Join on a
    /// call that hasn't ended, dimmed once past; a click opens it in the favorite.
    private func eventBlock(_ e: CalendarPreview.Event, now: Date, compact: Bool, tones: FavoritePreviewTones, favorite id: UUID) -> Grid {
        let block = Grid()
        let fill = Border()
        fill.cornerRadius = CornerRadius(topLeft: 5, topRight: 5, bottomRight: 5, bottomLeft: 5)
        fill.background = brush(tones.event)
        block.children.append(fill)
        let past = e.end <= now
        if past { block.opacity = 0.55 }
        block.columnDefinitions.append(UI.column(UI.star))
        block.columnDefinitions.append(UI.column(UI.auto))
        try? Grid.setColumnSpan(fill, 2)
        let text = StackPanel()
        text.margin = Thickness(left: 5, top: compact ? 0 : 3, right: 5, bottom: 0)
        text.orientation = compact ? .horizontal : .vertical
        text.spacing = compact ? 6 : 1
        text.verticalAlignment = compact ? .center : .top
        let title = UI.text(e.title, size: 11, color: brush(tones.text))
        title.fontWeight = UWP.FontWeight(weight: 600)
        text.children.append(title)
        let time = UI.text(CalendarPreview.timeRange(e), size: 10, color: brush(tones.eventTime))
        if compact { time.verticalAlignment = .center }
        text.children.append(time)
        block.children.append(text)
        if let url = e.meetingURL, !past {
            let join = UI.button(UI.text("Join", size: 10, color: UI.brush(0, 0, 0, alpha: 217), trimmed: false),
                                 fill: brush(tones.now), padding: Thickness(left: 6, top: compact ? 0 : 2, right: 6, bottom: compact ? 0 : 2)) { [weak self] in
                self?.join(url)
            }
            join.cornerRadius = CornerRadius(topLeft: 8, topRight: 8, bottomRight: 8, bottomLeft: 8)
            join.verticalAlignment = compact ? .center : .top
            join.margin = Thickness(left: 0, top: compact ? 0 : 3, right: 5, bottom: 0)
            block.children.append(join)
            try? Grid.setColumn(join, 1)
            kept.append(join)
        }
        let rest = brush(tones.event), hover = brush(tones.eventHover)
        block.pointerEntered.addHandler { [fill] _, _ in fill.background = hover }
        block.pointerExited.addHandler { [fill] _, _ in fill.background = rest }
        if let link = e.link {
            block.pointerReleased.addHandler { [weak self] _, _ in self?.open(link, in: id) }
        }
        kept += [block, text, fill]
        return block
    }

    /// Arc's gear: Last fetch, Refresh, then Disable Live Calendar.
    private func showGear(from button: Button, favorite: String, profile: String?) {
        let menu = MenuFlyout()
        let last = MenuFlyoutItem()
        last.text = CalendarPreview.lastFetch(LiveCalendarWin.shared.state(for: favorite, profilePath: profile)?.fetched, now: Date())
        last.isEnabled = false
        menu.items.append(last)
        menu.items.append(UI.menuItem("Refresh") { LiveCalendarWin.shared.refresh(favorite: favorite, profilePath: profile) })
        menu.items.append(MenuFlyoutSeparator())
        if let kind = SidebarTabPreview.card(for: favorite), let title = kind.turnOffTitle {
            menu.items.append(UI.menuItem(title) { [weak self] in
                self?.dismiss()
                if let store = self?.sidebar.store { kind.turnOff(&store.settings) }
            })
        }
        kept.append(menu)
        try? menu.showAt(button)
    }

    /// A call's Join: the meeting in a new tab, as Arc opens it.
    private func join(_ url: String) {
        dismiss()
        sidebar.actions?.openInNewTab(url)
        if let host = host(), let hwnd = HWND(bitPattern: host.hwnd) { _ = SetForegroundWindow(hwnd) }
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
