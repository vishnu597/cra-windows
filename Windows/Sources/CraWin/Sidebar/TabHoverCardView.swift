import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinSDK
import WinUI

/// Dia's card beside a resting sidebar tab (Settings ▸ Tabs ▸ "Tab card on hover", Cra's own, off
/// by default; the Mac's TabHoverCardController, CraCore's TabHoverCard). It shows 0.25 s after
/// the pointer rests on a tab row, beside the sidebar and centred on the row, with the tab's full
/// name and its site over Pin, Add to Favorites and Split View. It goes 0.15 s after the pointer
/// has left both the row and the card; a click on a button or a press on the row takes it away at
/// once. It floats in a window of its own over the page, shown without taking the keys, as the
/// folder preview's does.
@MainActor
final class TabHoverCardView {
    private unowned let sidebar: SidebarView
    /// The browser window the card floats over (BrowserWindow sets it).
    var host: () -> HostWindow? = { nil }
    private var window: FloatingWindow?
    private let root = Grid()
    private var kept: [AnyObject] = []
    private var timer: WinAppSDK.DispatcherQueueTimer?
    /// The tab row under the pointer, and its element.
    private var hovered: (id: UUID, row: FrameworkElement)?
    /// A row waiting out the rest, since when.
    private var pending: (id: UUID, since: Double)?
    /// The tab whose card is up.
    private(set) var tabID: UUID?
    /// Since when the pointer has been off both the row and the card.
    private var outsideSince: Double?
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    init(sidebar: SidebarView) {
        self.sidebar = sidebar
    }

    var isShown: Bool { tabID != nil && window?.isVisible == true }

    // MARK: Pointer

    /// The pointer came onto a tab row.
    func entered(_ id: UUID, row: FrameworkElement) {
        hovered = (id, row)
        if id == tabID, isShown {
            outsideSince = nil
            return
        }
        // A card up for another row goes through the grace (the pointer may be crossing this row on
        // its way to the card's buttons); this row's card waits the full rest.
        guard opens(id) else { return }
        pending = (id, now)
        startTicking()
    }

    /// The pointer left a tab row.
    func exited(_ id: UUID) {
        if hovered?.id == id { hovered = nil }
        if pending?.id == id { pending = nil }
    }

    /// A press on a row, its menu, a scroll or the sidebar drawn without the row: the card goes at once.
    func dismiss() {
        pending = nil
        close()
    }

    /// TabHoverCard.opens with what the sidebar is doing: no rename, drag or press on the row.
    private func opens(_ id: UUID) -> Bool {
        let store = sidebar.store
        guard store.item(id)?.isTab == true, !store.isFavorite(id) else { return false }
        let row = TabHoverCard.Row(renaming: sidebar.renaming.itemID == id, dragging: sidebar.drag.source != nil,
                                   buttonDown: GetKeyState(0x01) < 0 || GetKeyState(0x02) < 0)
        return TabHoverCard.opens(setting: store.settings.tabHoverCard, row: row)
    }

    /// What the card's buttons read for the tab now (the tab menu's choices).
    private func tab(_ id: UUID) -> TabHoverCard.Tab {
        let store = sidebar.store, window = sidebar.windowID
        let space = store.spaceID(ofItem: id)
        let open = store.isSelected(id, window: window)
        let canSplit = !open && store.selectedTabID(window: window) != nil && space == store.focusedSpaceID(window: window)
        return TabHoverCard.Tab(pinned: store.isPinned(id), open: open, canSplit: canSplit,
                                blank: store.isBlank(space: space))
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
        if let p = pending, now - p.since >= TabHoverCardMotion.showDelay {
            pending = nil
            // Asked again as the rest ends: a rename or a drag may have begun under a pointer that stayed.
            if let h = hovered, h.id == p.id, opens(p.id) { show(p.id, row: h.row) }
        }
        if isShown, let tabID {
            if hovered?.id == tabID || window?.hasPointer == true {
                outsideSince = nil
            } else if let since = outsideSince {
                if now - since >= TabHoverCardMotion.closeDelay { close() }
            } else {
                outsideSince = now
            }
        }
        if pending == nil, !isShown { try? timer?.stop() }
    }

    // MARK: Card

    private func show(_ id: UUID, row: FrameworkElement) {
        close()
        guard let host = host(), let item = sidebar.store.item(id) else { return }
        if window == nil {
            do {
                window = try FloatingWindow(owner: host, content: root)
            } catch {
                print("Cra: the tab card's window could not be made: \(error)")
                return
            }
        }
        let height = build(title: item.displayTitle, url: item.tab?.url ?? "", slots: TabHoverCard.buttons(for: tab(id)), on: id)
        guard let frame = frame(for: row, height: height, host: host) else { return }
        tabID = id
        outsideSince = nil
        window?.place(origin: frame.origin, size: frame.size)
        window?.showInactive()
        startTicking()
    }

    func close() {
        guard tabID != nil else { return }
        tabID = nil
        outsideSince = nil
        window?.hide()
    }

    /// The card's parts, in the tones for Windows' app mode; returns its height in DIPs. The name
    /// in semibold 13, two lines at most, 14 DIPs in from the sides and 15 down; the site under it;
    /// the buttons' centres 18.5 DIPs above the bottom, each in an equal share of the width.
    private func build(title: String, url: String, slots: [TabHoverCard.Slot], on id: UUID) -> Double {
        root.children.clear()
        kept = []
        let tones = TabHoverCardTones(dark: WinAppearance.isDark)
        func brush(_ ink: TabHoverCardTones.Ink) -> SolidColorBrush {
            UI.brush(ink.rgb, alpha: UInt8((min(max(ink.alpha, 0), 1) * 255).rounded()))
        }
        let width = Double(TabHoverCardMetrics.maxWidth), inset = Double(TabHoverCardMetrics.titleInset)
        root.requestedTheme = WinAppearance.isDark ? .dark : .light
        root.background = brush(tones.fill)
        root.borderBrush = brush(tones.ring)
        root.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        root.width = width

        let lineHeight = 17.0
        let name = UI.text(title, size: Double(TabHoverCardMetrics.titleSize), color: brush(tones.title), trimmed: false)
        name.fontWeight = UWP.FontWeight(weight: 600)
        name.textWrapping = .wrap
        name.maxLines = Int32(TabHoverCardMetrics.titleLines)
        name.textTrimming = .characterEllipsis
        name.lineHeight = lineHeight
        name.lineStackingStrategy = .blockLineHeight
        name.verticalAlignment = .top
        name.margin = Thickness(left: inset, top: Double(TabHoverCardMetrics.titleTop) - 3, right: inset, bottom: 0)
        root.children.append(name)
        try? name.measure(WindowsFoundation.Size(width: Float(width - 2 * inset), height: .infinity))
        let lines = Double(name.desiredSize.height) > lineHeight * 1.5 ? 2 : 1

        let site = TabHoverCard.site(url: url)
        if let site {
            let label = UI.text(site, size: Double(TabHoverCardMetrics.siteSize), color: brush(tones.site))
            label.verticalAlignment = .top
            label.margin = Thickness(left: inset, top: Double(TabHoverCard.siteTop(titleLines: lines, lineHeight: CGFloat(lineHeight))) - 3,
                                     right: inset, bottom: 0)
            root.children.append(label)
        }
        let height = Double(TabHoverCard.cardHeight(titleLines: lines, showsSite: site != nil, lineHeight: CGFloat(lineHeight)))
        root.height = height

        let side = Double(TabHoverCardMetrics.buttonSize)
        for (slot, centre) in zip(slots, TabHoverCard.slotCenters(count: slots.count, width: CGFloat(width))) {
            let glyph = FontIcon()
            glyph.glyph = WinGlyph.code(slot.symbol)
            glyph.fontSize = Double(TabHoverCardMetrics.glyphSize)
            glyph.foreground = brush(slot.enabled ? tones.glyph : tones.glyphOff)
            let kind = slot.kind
            let button = UI.button(glyph, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
                self?.press(kind, on: id)
            }
            button.width = side
            button.height = side
            button.isEnabled = slot.enabled
            _ = button.resources.insert("ButtonBackgroundPointerOver", brush(tones.buttonHover))
            _ = button.resources.insert("ButtonBackgroundPressed", brush(tones.buttonHover))
            _ = button.resources.insert("ButtonBackgroundDisabled", UI.clear)
            button.horizontalAlignment = .left
            button.verticalAlignment = .bottom
            button.margin = Thickness(left: Double(centre) - side / 2, top: 0, right: 0,
                                      bottom: Double(TabHoverCardMetrics.buttonCenterY) - side / 2)
            ArcTip.set(button, slot.help)
            try? AutomationProperties.setName(button, slot.help)
            root.children.append(button)
            kept += [glyph, button]
        }
        return height
    }

    /// Beside the sidebar (left of it when it is on the right), centred on the row and kept 18 DIPs
    /// inside the window, in physical pixels on screen.
    private func frame(for row: FrameworkElement, height: Double, host: HostWindow) -> (origin: PointInt32, size: SizeInt32)? {
        guard let hwnd = HWND(bitPattern: host.hwnd),
              let rowTransform = try? row.transformToVisual(nil),
              let rowAt = try? rowTransform.transformPoint(WindowsFoundation.Point(x: 0, y: 0)),
              let sideTransform = try? sidebar.root.transformToVisual(nil),
              let sideAt = try? sideTransform.transformPoint(WindowsFoundation.Point(x: 0, y: 0)) else { return nil }
        let scale = host.scale
        var client = POINT(x: 0, y: 0)
        _ = ClientToScreen(hwnd, &client)
        let column = host.columnOrigin
        let originX = Double(client.x + column.x) / scale, originY = Double(client.y + column.y) / scale
        let rowMid = originY + Double(rowAt.y) + row.actualHeight / 2
        let sideLeft = originX + Double(sideAt.x), sideRight = sideLeft + sidebar.root.actualWidth
        let width = Double(TabHoverCardMetrics.maxWidth)
        let gap = Double(FolderPreviewList.gapFromSidebar)
        let x = host.sidebarSide == .right ? sideLeft - gap - width : sideRight + gap
        let windowTop = Double(client.y) / scale
        let windowBottom = windowTop + Double(host.appWindow.clientSize.height) / scale
        let y = Double(FolderPreviewList.top(rowMidY: CGFloat(rowMid), height: CGFloat(height),
                                             windowTop: CGFloat(windowTop), windowBottom: CGFloat(windowBottom)))
        return (PointInt32(x: Int32((x * scale).rounded()), y: Int32((y * scale).rounded())),
                SizeInt32(width: Int32((width * scale).rounded()), height: Int32((height * scale).rounded())))
    }

    /// A button: the card goes, then it acts. Pin is Ctrl+D's (Unpin Tab moves a pinned tab to
    /// Today), Split the tab menu's, read as it is pressed.
    private func press(_ kind: TabHoverCard.Slot.Kind, on id: UUID) {
        let store = sidebar.store
        let open = store.isSelected(id, window: sidebar.windowID)
        dismiss()
        switch kind {
        case .pin: store.togglePinned(id)
        case .favorite: store.addToFavorites(id)
        case .split: if open { sidebar.actions?.addSplitView() } else { sidebar.actions?.openInSplitView(id) }
        case .ask: break
        }
        if let host = host(), let hwnd = HWND(bitPattern: host.hwnd) { _ = SetForegroundWindow(hwnd) }
    }
}
