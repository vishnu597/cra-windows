import CraCore
import Foundation
import UWP
import WinAppSDK
import WinSDK
import WindowsFoundation
import WinUI

/// What a press in the sidebar can start dragging: a row or favorite tile, or a space's icon.
enum SidebarDragSource: Equatable {
    case item(UUID)
    case space(UUID)
}

/// Where letting go would put it now (the Mac's SidebarListDrop, favorites slot and dock cell).
enum SidebarDragTarget: Equatable {
    case list(SidebarDropPlan.Drop)
    /// Among the favorite tiles, in this slot (counted with the dragged one in it).
    case favorites(slot: Int)
    /// Onto another space's icon: the item moves to that space.
    case space(UUID)
    /// A dragged space's icon lets go in this cell of the dock.
    case spaceCell(Int)
    /// Over the page, where the window offers a split (BrowserWindow.splitDragMoved).
    case page
}

/// One item's row in the list as drawn: what SidebarDropPlan needs besides its frame.
struct SidebarRowMeta {
    let element: FrameworkElement
    let itemID: UUID
    let parent: UUID
    let index: Int
    let depth: Int
}

/// A drag in progress, and the overlay's parts (held here: WinRT wrappers made in Swift go away
/// once Swift lets go of them).
@MainActor
final class SidebarDragState {
    var windowPress: ScheduledWork?
    var source: SidebarDragSource?
    /// Where the press was, in screen pixels.
    var start = POINT()
    /// Past Windows' drag distance: the press is a drag now, not a click.
    var dragging = false
    var target: SidebarDragTarget?
    /// What the press does once let go, or takes back once it is a drag; nil before a press and once it is a drag.
    var press: SidebarPress?
    /// Whose the next Escape is: the drag's it cancels, or the picks'.
    var escape = DragEscape()
    var timer: WinAppSDK.DispatcherQueueTimer?
    var lastTick = Date()
    /// The space icon the drag rests on, and since when (it comes forward after a while).
    var spaceHover: (id: UUID, since: Date)?
    /// The tab open before the press (the press opens the one it is on): a drop on the page
    /// splits with it.
    var tabBeforePress: UUID?
    /// A link dragged in from a page or another app (#419): the tab it would open, once read
    /// from the drag's data, and a drop that waits for that read.
    var link: SidebarLinkDrop.Tab?
    var linkPending: SidebarDropPlan.Drop?
    var linkRead = false
    var linkDrag = 0
    var spring = SidebarSpring()
    var springTimer: WinAppSDK.DispatcherQueueTimer?
    var springStart: TimeInterval = 0

    let line = Border()
    let ring = WinUI.Ellipse()  // not GDI's Ellipse
    let outline = Border()
    let half = WinUI.Rectangle()  // not GDI's Rectangle
    let ghost = Border()
    let ghostText = TextBlock()

    var draggedItem: UUID? {
        guard dragging, case .item(let id)? = source else { return nil }
        return id
    }

    var draggedSpace: UUID? {
        guard dragging, case .space(let id)? = source else { return nil }
        return id
    }
}

/// Drag and drop in the sidebar, as on the Mac (SpaceListView, SpaceColumnView's favorites,
/// SpaceDockCell, the dock's reorder): a row moves before or after another, into a folder, makes
/// a split with a tab, joins the favorites or another space; a space's icon moves along the dock.
///
/// Rows are buttons that act on press (UI.button), so the drag is followed from Win32 rather than
/// XAML's pointer events, which the button keeps: a press on a row notes where it was, a timer
/// watches the mouse until it moves past Windows' drag distance (a drag) or is let go (a click,
/// already handled), and from then on the window holds the mouse, so no page sees it, until the
/// release lands the drop. Escape cancels it.
extension SidebarView {
    // Win32 numbers WinSDK leaves as macros.
    private static let leftButton: Int32 = 0x01, rightButton: Int32 = 0x02, escapeKey: Int32 = 0x1B
    private static let swapButtons: Int32 = 23, dragWidth: Int32 = 68, dragHeight: Int32 = 69  // SM_SWAPBUTTON, SM_CXDRAG, SM_CYDRAG
    /// The list scrolls while a drag is this close to its top or bottom, up to this fast (DIPs/s).
    private static let scrollBand = 48.0, scrollSpeed = 900.0
    /// The gap between favorite tiles (buildFavorites).
    private static let tileGap = Double(FavoritesLayout.gap)
    /// The insertion line's ring and stroke (SidebarListMetrics: 8 and 2, 92 % of the text colour).
    private static let ringSize = 8.0, lineWidth = 2.0

    func makeDragChrome() {
        let d = drag
        overlay.isHitTestVisible = false
        root.children.append(overlay)
        try? Grid.setRowSpan(overlay, 4)
        try? Canvas.setZIndex(overlay, 100)
        d.line.cornerRadius = CornerRadius(topLeft: 1, topRight: 1, bottomRight: 1, bottomLeft: 1)
        d.ring.width = Self.ringSize
        d.ring.height = Self.ringSize
        d.ring.strokeThickness = Self.lineWidth
        d.outline.borderThickness = Thickness(left: 1.5, top: 1.5, right: 1.5, bottom: 1.5)
        d.outline.cornerRadius = CornerRadius(topLeft: 6, topRight: 6, bottomRight: 6, bottomLeft: 6)
        d.half.strokeThickness = 1.25
        d.half.radiusX = 5
        d.half.radiusY = 5
        let dashes = DoubleCollection()
        dashes.append(4 / 1.25)
        dashes.append(3 / 1.25)
        d.half.strokeDashArray = dashes
        d.ghost.cornerRadius = CornerRadius(topLeft: 6, topRight: 6, bottomRight: 6, bottomLeft: 6)
        d.ghost.padding = Thickness(left: 10, top: 5, right: 10, bottom: 5)
        d.ghost.maxWidth = 220
        d.ghost.opacity = 0.92
        d.ghostText.fontSize = 13
        d.ghostText.textTrimming = .characterEllipsis
        d.ghost.child = d.ghostText
        let parts: [UIElement] = [d.half, d.outline, d.line, d.ring, d.ghost]
        for part in parts {
            part.visibility = .collapsed
            overlay.children.append(part)
        }
        favoritesCard.visibility = .collapsed
        favoritesCard.height = 36
        favoritesCard.margin = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        favoritesCard.cornerRadius = CornerRadius(topLeft: 8, topRight: 8, bottomRight: 8, bottomLeft: 8)
        favoritesCard.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        // A drag affordance must not take a new auto-sized row: 36 + 8 DIPs here used
        // to push every list row down as the drag began, moving the intended drop target.
        overlay.children.append(favoritesCard)
        try? Canvas.setZIndex(favoritesCard, -1)
    }

    /// Arc's "Drag to add Favorites" card stands in for an empty grid while a tab or split is
    /// dragged in a space that keeps favorites.
    func showFavoritesCard() {
        let space = store.focusedSpaceID(window: windowID)
        let shows = drag.draggedItem.map { id in
            favoriteTiles.isEmpty && !store.children(of: store.focusedSpace(window: windowID).favoritesContainerID).contains { $0.isTab || $0.isSplit }
                && SidebarDropPlan.favoritesAccept(id, space: space, store: store)
        } ?? false
        favoritesCard.visibility = shows ? .visible : .collapsed
        guard shows else { return }
        place(favoritesCard, x: 0, y: 0, width: root.actualWidth, height: 36)
        favoritesCard.borderBrush = palette.secondaryText
        favoritesCard.background = drag.target == .favorites(slot: 0) ? palette.selected : palette.tile
        let label = UI.text(L10n.tr("Add to Favorites"), size: 12, color: palette.secondaryText)
        label.horizontalAlignment = .center
        label.verticalAlignment = .center
        favoritesCard.child = label
    }

    /// Notes the row `item` just drew (at `index` in the list's children) for drops.
    func noteRow(_ item: SidebarItem, depth: Int, at index: Int) {
        guard index >= 0, index < rowsHost.children.count, let element = rowsHost.children[index] as? FrameworkElement,
              let parent = item.parentID else { return }
        let position = store.item(parent)?.children.firstIndex(of: item.id) ?? 0
        rowMeta.append(SidebarRowMeta(element: element, itemID: item.id, parent: parent, index: position, depth: depth))
        keyRingRows.append(.item(item.id))
        if draggedGroup.contains(item.id) { element.opacity = 0.4 }
    }

    /// The rows the drag moves: the one pressed, with the other picks when it is one of them.
    var draggedGroup: [UUID] { drag.draggedItem.map(picks.group(for:)) ?? [] }

    // MARK: Following the mouse

    private static func buttonDown() -> Bool {
        GetAsyncKeyState(GetSystemMetrics(swapButtons) != 0 ? rightButton : leftButton) < 0
    }

    /// A mouse press below the last row can move the window. Ignore rows, the scrollbar,
    /// the edge resize strip and scrolling by touch. Like row drags, wait for the system
    /// threshold before releasing the press to Windows.
    func watchEmptySidebarPress() {
        scroll.pointerPressed.addHandler { [weak self] _, args in
            guard let self, let args, !args.handled, args.pointer?.pointerDeviceType == .mouse,
                  Self.buttonDown(), self.drag.source == nil, self.drag.windowPress == nil,
                  SidebarWindowDrag.movesWindow(in: .emptySpace, disableEmptySpaceDrag: self.store.settings.disableSidebarEmptyWindowDrag),
                  let point = try? args.getCurrentPoint(self.scroll),
                  Double(point.position.x) > 8, Double(point.position.x) < self.scroll.actualWidth - 16,
                  Double(point.position.y) > self.list.actualHeight - self.scroll.verticalOffset else { return }
            var start = POINT()
            guard GetCursorPos(&start) else { return }
            self.drag.windowPress = self.store.clock.every(1.0 / 60) { [weak self, weak drag = self.drag] in
                var current = POINT()
                guard let self, self.drag.source == nil, Self.buttonDown(), GetCursorPos(&current) else {
                    drag?.windowPress?.cancel()
                    drag?.windowPress = nil
                    return
                }
                guard abs(current.x - start.x) >= GetSystemMetrics(Self.dragWidth) ||
                      abs(current.y - start.y) >= GetSystemMetrics(Self.dragHeight) else { return }
                self.drag.windowPress?.cancel()
                self.drag.windowPress = nil
                self.actions?.dragFromEmptySidebar()
            }
        }
        scroll.pointerReleased.addHandler { [weak self] _, _ in
            self?.drag.windowPress?.cancel()
            self?.drag.windowPress = nil
        }
        scroll.pointerCanceled.addHandler { [weak self] _, _ in
            self?.drag.windowPress?.cancel()
            self?.drag.windowPress = nil
        }
    }

    /// A row, tile or space icon was pressed: a drag starts if the mouse moves on before it is let
    /// go. `press` is told which it was; none for a press that acts at once with nothing to take back.
    func dragPressed(_ source: SidebarDragSource, _ press: SidebarPress? = nil) {
        // Keys (Space, Return) press buttons too; only the mouse drags.
        var p = POINT()
        guard Self.buttonDown(), drag.source == nil, GetCursorPos(&p) else {
            press?.released()
            return
        }
        drag.source = source
        drag.start = p
        drag.dragging = false
        drag.target = nil
        drag.press = press
        drag.tabBeforePress = store.selectedTabID(window: windowID)
        drag.lastTick = Date()
        guard let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil, let timer = try? queue.createTimer() else {
            drag.source = nil
            drag.press = nil
            press?.released()
            return
        }
        timer.interval = TimeSpan(duration: 16 * 10_000)
        timer.isRepeating = true
        timer.tick.addHandler { [weak self] _, _ in self?.dragTick() }
        try? timer.start()
        drag.timer = timer
    }

    private func dragTick() {
        guard drag.source != nil else { return endDrag() }
        let now = Date()
        let dt = min(now.timeIntervalSince(drag.lastTick), 0.05)
        drag.lastTick = now
        if !drag.dragging {
            // Let go before moving far: it was a click, which the button already took, but for one that waited.
            guard Self.buttonDown() else {
                let press = drag.press
                endDrag()
                press?.released()
                return
            }
            var p = POINT()
            guard GetCursorPos(&p) else { return }
            guard abs(p.x - drag.start.x) > GetSystemMetrics(Self.dragWidth) / 2 || abs(p.y - drag.start.y) > GetSystemMetrics(Self.dragHeight) / 2
            else { return }
            beginDrag()
        }
        // Down now, or tapped since the last look (the low bit).
        if GetAsyncKeyState(Self.escapeKey) != 0 {
            drag.escape.dragSawKey(at: ProcessInfo.processInfo.systemUptime)
            return endDrag()
        }
        guard Self.buttonDown() else {
            // The release can be past the last timer sample; resolve the actual final point.
            updateTarget(dt: 0)
            let target = drag.target
            let source = drag.source
            let group = draggedGroup
            endDrag(landing: true)
            if let source, let target {
                land(source, on: target, group: group)
            } else if case .item(let id)? = source {
                tearOff(id)
            }
            return
        }
        updateTarget(dt: dt)
    }

    private func beginDrag() {
        clickTracker.cancel()
        // Forgets an Escape tapped before the drag.
        _ = GetAsyncKeyState(Self.escapeKey)
        drag.dragging = true
        drag.press?.becameDrag()
        drag.press = nil
        captureMouse()
        let text: String
        switch drag.source {
        case .item(let id)?:
            let count = draggedGroup.count
            text = count > 1 ? "\(count) Items" : store.item(id).map(dragTitle) ?? ""
        case .space(let id)?: text = store.space(id).map { $0.emoji.isEmpty ? $0.title : "\($0.emoji)  \($0.title)" } ?? ""
        case nil: text = ""
        }
        drag.ghostText.text = text
        showFavoritesCard()
    }

    private func dragTitle(_ item: SidebarItem) -> String {
        if item.isSplit { return store.children(of: item.id).map(\.displayTitle).joined(separator: " | ") }
        return item.displayTitle.isEmpty ? "New Tab" : item.displayTitle
    }

    /// Stops following the mouse and takes the drag's marks away; unless `landing`, a split the
    /// page offered goes away too.
    func endDrag(landing: Bool = false) {
        if !landing, drag.target == .page, let id = drag.draggedItem { actions?.splitDragEnded(tab: id, drop: false) }
        try? drag.timer?.stop()
        drag.timer = nil
        let wasDragging = drag.dragging
        if wasDragging { endSpring(landing: landing) }
        drag.source = nil
        drag.dragging = false
        drag.target = nil
        drag.press = nil
        drag.spaceHover = nil
        let parts: [UIElement] = [drag.line, drag.ring, drag.outline, drag.half, drag.ghost]
        for part in parts { part.visibility = .collapsed }
        guard wasDragging else { return }
        _ = ReleaseCapture()
        for row in rowMeta { row.element.opacity = 1 }
        for tile in favoriteTiles { tile.element.opacity = 1 }
        for cell in spaceCells { cell.element.opacity = 1 }
        showFavoritesCard()
        // Cancelled over another space: the picks end there as they would without a drag.
        if !landing { picks.sync(dragging: false) }
    }

    /// An Escape key press: `true` when it cancels the drag under way, or is the one that just did (DragEscape).
    func takeDragEscape(_ key: KeyPress) -> Bool {
        guard key.keyCode == Self.escapeKey,
              drag.escape.takes(isRepeat: key.isRepeat, dragging: drag.dragging, at: ProcessInfo.processInfo.systemUptime) else { return false }
        if drag.dragging { endDrag() }
        return true
    }

    /// The pointer is on `element` as it is drawn in the list now.
    func isPointer(onListRow element: FrameworkElement) -> Bool {
        guard let p = pointerInOverlay(), let row = frame(of: element), let list = frame(of: scroll) else { return false }
        return row.contains(p) && list.contains(p)
    }

    // MARK: Where it would land

    private struct Frame {
        var x: Double, y: Double, width: Double, height: Double
        var maxX: Double { x + width }
        var maxY: Double { y + height }
        func contains(_ p: (x: Double, y: Double), slop: Double = 0) -> Bool {
            p.x >= x - slop && p.x < maxX + slop && p.y >= y - slop && p.y < maxY + slop
        }
    }

    /// An element's frame in the overlay's coordinates; nil while it isn't shown.
    private func frame(of element: FrameworkElement) -> Frame? {
        guard element.visibility == .visible, let t = try? element.transformToVisual(overlay),
              let o = try? t.transformPoint(WindowsFoundation.Point(x: 0, y: 0)) else { return nil }
        return Frame(x: Double(o.x), y: Double(o.y), width: element.actualWidth, height: element.actualHeight)
    }

    /// The pointer in the overlay's coordinates.
    private func pointerInOverlay() -> (x: Double, y: Double)? {
        guard let p = pointer(), let t = try? overlay.transformToVisual(nil),
              let o = try? t.transformPoint(WindowsFoundation.Point(x: 0, y: 0)) else { return nil }
        return (p.x - Double(o.x), p.y - Double(o.y))
    }

    private func updateTarget(dt: Double) {
        guard let p = pointerInOverlay() else { return }
        autoscroll(p, dt: dt)
        let target = target(at: p)
        if target != drag.target {
            if drag.target == .page, let id = drag.draggedItem { actions?.splitDragEnded(tab: id, drop: false) }
            drag.target = target
            if case .favorites? = target { showFavoritesCard() } else if favoritesCard.visibility == .visible { showFavoritesCard() }
        }
        hoverSpace(target)
        if drag.draggedItem != nil { springOver(p, sidebarItem: true) }
        drawPreview(p)
    }

    private func target(at p: (x: Double, y: Double)) -> SidebarDragTarget? {
        let space = store.focusedSpaceID(window: windowID)
        if let id = drag.draggedSpace {
            // The dock: the cell under the pointer, by its column alone.
            let cells = spaceCells.compactMap { cell in frame(of: cell.element).map { (cell.id, $0) } }
            guard let bar = frame(of: spacesBar), p.y >= bar.y - 24, p.y < bar.maxY + 24,
                  let i = cells.firstIndex(where: { p.x < $0.1.maxX + 1 }) ?? (cells.isEmpty ? nil : cells.count - 1)
            else { return nil }
            return cells[i].0 == id ? nil : .spaceCell(i)
        }
        guard let id = drag.draggedItem, store.item(id) != nil else { return nil }
        // Off the sidebar: the page may offer a split.
        if let bounds = frame(of: root), !bounds.contains(p) {
            // Of several picks the pressed tab alone makes the split, as on the Mac.
            guard let tab = picks.pageTab(dragging: id), actions?.splitDragMoved(tab: tab, before: drag.tabBeforePress) == true else { return nil }
            return .page
        }
        // Another space's icon.
        for cell in spaceCells where cell.id != store.spaceID(ofItem: id) {
            if let f = frame(of: cell.element), f.contains(p) {
                return store.isIncognito(item: id) == store.isIncognito(space: cell.id) ? .space(cell.id) : nil
            }
        }
        // The favorites, or the card standing in for them.
        if let card = frame(of: favoritesCard), card.contains(p) { return .favorites(slot: 0) }
        if let grid = frame(of: favorites), grid.contains(p, slop: 4), SidebarDropPlan.favoritesAccept(id, space: space, store: store) {
            // The grid with the dragged tile's slot among its tiles (FavoritesLayout.slot, #176).
            let resting = favoriteTiles.filter { $0.id != id }.count
            let layout = FavoritesLayout(count: resting + 1, width: CGFloat(grid.width))
            return .favorites(slot: min(resting, layout.slot(at: CGPoint(x: p.x - grid.x, y: p.y - grid.y))))
        }
        return listDrop(id, at: p).map(SidebarDragTarget.list)
    }

    /// Where `id` (or SidebarDropPlan.link) lands in the list at `p`; nil off the list.
    private func listDrop(_ id: UUID, at p: (x: Double, y: Double)) -> SidebarDropPlan.Drop? {
        let space = store.focusedSpaceID(window: windowID)
        guard let viewport = frame(of: scroll), viewport.contains(p) else { return nil }
        let rows = rowMeta.compactMap { meta -> SidebarDropPlan.Row? in
            guard let f = frame(of: meta.element) else { return nil }
            return SidebarDropPlan.Row(itemID: meta.itemID, parent: meta.parent, index: meta.index, depth: meta.depth,
                                       minY: f.y, maxY: f.maxY, minX: f.x, maxX: f.maxX)
        }.sorted { $0.minY < $1.minY }
        let top = frame(of: list)?.y ?? viewport.y
        // The divider is 1 DIP with 6 above and below it (addDivider).
        let line = divider.flatMap(frame(of:))
        let layout = SidebarDropPlan.Layout(rows: rows, pinnedMinY: top, pinnedMaxY: line.map { $0.y - 6 } ?? top,
                                            todayMinY: line.map { $0.maxY + 6 } ?? top, rowSpacing: Double(list.spacing))
        return SidebarDropPlan.resolve(dragged: id, group: id == drag.draggedItem ? draggedGroup : nil, at: p, layout: layout, space: space, store: store, window: windowID)
    }

    /// Wait for the pointer to rest on the same row. The native double-click interval supplies the
    /// user's timing, and CraCore decides which part of a row opens and what to close again.
    private func springOver(_ p: (x: Double, y: Double), sidebarItem: Bool) {
        var candidate: UUID?
        if let viewport = frame(of: scroll), viewport.contains(p) {
            for row in rowMeta {
                guard let box = frame(of: row.element), box.contains(p), let item = store.item(row.itemID) else { continue }
                let kind: SidebarSpring.Row
                if item.isFolder {
                    var takes = false
                    if case .list(let drop)? = drag.target { takes = drop.target == .into(item.id) }
                    kind = .folder(open: store.isExpanded(item.id, window: windowID), takes: takes)
                } else {
                    let shown = store.openTabID(window: windowID)
                    kind = .page(shown: shown.map { $0 == item.id || item.children.contains($0) } == true)
                }
                if SidebarSpring.opens(kind, fraction: (p.y - box.y) / max(1, box.height), sidebarItem: sidebarItem) {
                    candidate = item.id
                }
                break
            }
        }
        guard drag.spring.over(candidate) else { return }
        stopSpringTimer()
        guard let rest = drag.spring.rest, let timer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer() else { return }
        drag.springStart = ProcessInfo.processInfo.systemUptime
        timer.interval = TimeSpan(duration: 30 * 10_000)
        timer.isRepeating = true
        timer.tick.addHandler { [weak self] _, _ in self?.springTick(rest) }
        drag.springTimer = timer
        try? timer.start()
    }

    private func springTick(_ rest: UUID) {
        guard let id = drag.spring.rowToOpen(after: rest) else { return }
        guard let item = store.item(id), store.prefs.windows.contains(where: { $0.id == windowID }),
              let p = pointerInOverlay(), let row = rowMeta.first(where: { $0.itemID == id }),
              let box = frame(of: row.element), box.contains(p),
              (0.25..<0.75).contains((p.y - box.y) / max(1, box.height)) else {
            _ = drag.spring.over(nil)
            return stopSpringTimer()
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - drag.springStart >= Double(GetDoubleClickTime()) / 1000 else { return }
        _ = drag.spring.blinks(at: now, reduceMotion: WinAppearance.reduceMotion)
        let left = drag.spring.opensIn(at: now)
        if left > 0 {
            let levels = SidebarSpring.blinkLevels
            let step = min(levels.count - 1, max(0, Int(Double(levels.count) * (1 - left / SidebarSpring.blink))))
            drag.outline.opacity = levels[step]
            return
        }
        stopSpringTimer()
        _ = drag.spring.over(nil)
        if item.isFolder {
            guard !store.isExpanded(id, window: windowID) else { return }
            let inSight = store.peekedTabs(in: id, window: windowID).map(\.id)
            drag.spring.didOpen(id, inSight: inSight)
            store.setExpanded(id, true, window: windowID)
        } else if let tab = item.isSplit ? store.focusedPane(of: item) : id {
            store.selectTab(tab, window: windowID)
        }
    }

    private func stopSpringTimer() {
        try? drag.springTimer?.stop()
        drag.springTimer = nil
        drag.outline.opacity = 1
    }

    private func endSpring(landing: Bool) {
        stopSpringTimer()
        if landing, case .list(let drop)? = drag.target { drag.spring.dropped(in: drop.springFolders(in: store)) }
        for opened in drag.spring.ended() { store.closeAgain(opened, window: windowID) }
    }

    /// Resting on another space's icon brings that space forward, so the drop can go anywhere in it.
    private func hoverSpace(_ target: SidebarDragTarget?) {
        guard case .space(let id)? = target, id != store.focusedSpaceID(window: windowID) else {
            drag.spaceHover = nil
            return
        }
        guard let hover = drag.spaceHover, hover.id == id else {
            drag.spaceHover = (id, Date())
            return
        }
        if Date().timeIntervalSince(hover.since) >= SidebarDropPlan.spaceHoverDelay {
            store.focusSpace(id, window: windowID)
        }
    }

    /// Scrolls the list while the drag is near its top or bottom (the Mac's DragAutoscroller).
    private func autoscroll(_ p: (x: Double, y: Double), dt: Double) {
        guard drag.draggedItem != nil, let f = frame(of: scroll), p.x >= f.x, p.x < f.maxX else { return }
        let fromTop = p.y - f.y, fromBottom = f.maxY - p.y
        var speed = 0.0
        if fromTop >= 0, fromTop < Self.scrollBand { speed = -Self.scrollSpeed * (1 - fromTop / Self.scrollBand) }
        if fromBottom >= 0, fromBottom < Self.scrollBand { speed = Self.scrollSpeed * (1 - fromBottom / Self.scrollBand) }
        guard speed != 0 else { return }
        let offset = min(max(0, scroll.verticalOffset + speed * dt), scroll.scrollableHeight)
        if offset != scroll.verticalOffset { _ = try? scroll.changeView(nil, offset, nil, true) }
    }

    // MARK: Drawing it

    private func place(_ element: FrameworkElement, x: Double, y: Double, width: Double? = nil, height: Double? = nil) {
        try? Canvas.setLeft(element, x)
        try? Canvas.setTop(element, y)
        if let width { element.width = max(0, width) }
        if let height { element.height = max(0, height) }
        element.visibility = .visible
    }

    private func drawPreview(_ p: (x: Double, y: Double)) {
        let d = drag
        let ink = palette.isDark ? UI.brush(239, 239, 236) : UI.brush(20, 20, 24, alpha: 235)
        d.line.background = ink
        d.ring.stroke = ink
        d.outline.borderBrush = palette.isDark ? UI.brush(255, 255, 255, alpha: 90) : UI.brush(0, 0, 0, alpha: 90)
        d.half.stroke = palette.isDark ? UI.brush(255, 255, 255, alpha: 115) : UI.brush(0, 0, 0, alpha: 115)
        d.half.fill = palette.selected
        var line: (x: Double, y: Double, width: Double, height: Double)?
        var ring: (x: Double, y: Double)?
        var outline: Frame?
        var half: Frame?

        switch d.target {
        case .list(let drop)?:
            if let y = drop.lineY, let listFrame = frame(of: list) {
                // Arc: the ring's outer edge 2 DIPs before the favicon (8 into a row, 16 a level),
                // the line's end 3 DIPs inside the row.
                let x = listFrame.x + Double(drop.lineDepth) * 16 + 8 - 2
                ring = (x, y - Self.ringSize / 2)
                line = (x + Self.ringSize - 1, y - Self.lineWidth / 2, listFrame.maxX - 3 - (x + Self.ringSize - 1), Self.lineWidth)
            } else if case .insert(let parent, _)? = drop.target, parent == store.focusedSpace(window: windowID).pinnedContainerID,
                      let divider, let f = frame(of: divider) {
                // An empty pinned section: the line sits on the divider.
                line = (f.x, f.y - Self.lineWidth / 2, f.width, Self.lineWidth)
            }
            if let id = drop.combineRow, let row = rowMeta.first(where: { $0.itemID == id }), let f = frame(of: row.element) {
                outline = f
                if case .split(_, let leading)? = drop.target {
                    half = Frame(x: leading ? f.x + 3 : f.x + f.width / 2, y: f.y + 3, width: f.width / 2 - 3, height: f.height - 6)
                }
            }
        case .favorites(let slot)?:
            if let card = frame(of: favoritesCard) {
                outline = card
            } else {
                let resting = favoriteTiles.filter { $0.id != d.draggedItem }.compactMap { frame(of: $0.element) }
                if slot < resting.count {
                    let f = resting[slot]
                    line = (f.x - Self.tileGap / 2 - Self.lineWidth / 2, f.y, Self.lineWidth, f.height)
                } else if let f = resting.last {
                    line = (f.maxX + Self.tileGap / 2 - Self.lineWidth / 2, f.y, Self.lineWidth, f.height)
                } else if let grid = frame(of: favorites) {
                    outline = grid
                }
            }
        case .space(let id)?:
            outline = spaceCells.first { $0.id == id }.flatMap { frame(of: $0.element) }
        case .page?:
            break
        case .spaceCell(let i)?:
            let cells = spaceCells.compactMap { frame(of: $0.element) }
            let from = spaceCells.firstIndex { $0.id == d.draggedSpace } ?? 0
            if cells.indices.contains(i) {
                // The line goes on the side the icon will land: after the cell when moving right.
                let f = cells[i]
                let x = i > from ? f.maxX + 1 : f.x - 1 - Self.lineWidth
                line = (x, f.y + 2, Self.lineWidth, f.height - 4)
            }
        case nil:
            break
        }

        if let line { place(d.line, x: line.x, y: line.y, width: line.width, height: line.height) } else { d.line.visibility = .collapsed }
        if let ring { place(d.ring, x: ring.x, y: ring.y) } else { d.ring.visibility = .collapsed }
        if let o = outline { place(d.outline, x: o.x, y: o.y, width: o.width, height: o.height) } else { d.outline.visibility = .collapsed }
        if let h = half { place(d.half, x: h.x, y: h.y, width: h.width, height: h.height) } else { d.half.visibility = .collapsed }

        // The dragged row, tile or icon fades where it was; its stand-in follows the pointer
        // while the pointer is over the sidebar.
        let group = draggedGroup
        for row in rowMeta { row.element.opacity = group.contains(row.itemID) ? 0.4 : 1 }
        for tile in favoriteTiles { tile.element.opacity = tile.id == d.draggedItem ? 0.4 : 1 }
        for cell in spaceCells { cell.element.opacity = cell.id == d.draggedSpace ? 0.4 : 1 }
        if let bounds = frame(of: root), bounds.contains(p), !d.ghostText.text.isEmpty {
            d.ghost.background = palette.isDark ? UI.brush(46, 46, 46, alpha: 235) : UI.brush(255, 255, 255, alpha: 235)
            d.ghostText.foreground = palette.text
            place(d.ghost, x: p.x + 14, y: p.y + 10)
        } else {
            d.ghost.visibility = .collapsed
        }
    }

    // MARK: Letting go

    /// A tab let go where nothing took it and over no Cra window (#219): it opens alone in a new
    /// Blank Window centred on the pointer (TabTearOff). Of several picks the pressed one goes, as on the Mac.
    private func tearOff(_ id: UUID) {
        var p = POINT()
        guard GetCursorPos(&p), let item = store.item(id) else { return }
        guard TabTearOff.tearsOff(isTab: item.isTab, incognito: store.isIncognito(item: id), dropAccepted: false,
                                  overAppWindow: Self.isAppWindow(under: p)) else { return }
        actions?.tearOffTab(id, atScreenX: Int(p.x), y: Int(p.y))
    }

    /// One of Cra's own windows is under `p` (screen pixels): a browser window, a Little Window, a Peek.
    private static func isAppWindow(under p: POINT) -> Bool {
        guard let under = WindowFromPoint(p), let top = GetAncestor(under, UINT(GA_ROOT)) else { return false }
        var process: DWORD = 0
        _ = GetWindowThreadProcessId(top, &process)
        return process == GetCurrentProcessId()
    }

    private func land(_ source: SidebarDragSource, on target: SidebarDragTarget, group: [UUID]) {
        switch (source, target) {
        case (.item, .list(let drop)):
            guard drop.target != nil else { return }
            let space = store.focusedSpaceID(window: windowID)
            actions?.confirmMove(group, toSpace: space) { [weak self] in
                guard let self, self.store.focusedSpaceID(window: self.windowID) == space else { return }
                let ends = SidebarDropPlan.endsPicks(drop, store: self.store)
                self.store.withPinningWindow(self.windowID) {
                    _ = SidebarDropPlan.apply(drop, group: group, store: self.store, window: self.windowID)
                }
                if ends { self.picks.clear() }
            }
        case (.item(let id), .favorites(let slot)):
            let space = store.focusedSpaceID(window: windowID)
            actions?.confirmMove([id], toSpace: space) { [weak self] in
                guard let self else { return }
                SidebarDropPlan.dropOnFavorites(id, slot: slot, space: space, store: self.store)
            }
        case (.item(let id), .space(let space)):
            actions?.confirmMove(group, toSpace: space) { [weak self] in
                guard let self else { return }
                SidebarDropPlan.dropOnSpace(id, group: group, space: space, store: self.store)
                if self.store.focusedSpaceID(window: self.windowID) != space { self.picks.clear() }
            }
        case (.item(let id), .page):
            actions?.splitDragEnded(tab: id, drop: true)
        case (.space(let id), .spaceCell(let cell)):
            if let index = SidebarDropPlan.spaceOrderIndex(moving: id, toCell: cell, shown: spaceCells.map(\.id), store: store) {
                store.moveSpace(id, to: index)
            }
        default:
            break
        }
    }
}

// MARK: - Links dragged in

/// A link dragged onto the list from a page or another app opens there as a new tab, behind the
/// page you're on (Arc 1.172.1, #419; the Mac's SpaceListView.dragUpdated and dropLink). That drag
/// is an OLE one, so XAML's drop events bring it; its data is read once per drag, asynchronously.
extension SidebarView {
    func makeLinkDropTarget() {
        root.allowDrop = true
        let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil
        root.dragEnter.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            self.readLink(args, queue: queue)
            self.linkDragOver(args)
        }
        root.dragOver.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            self.linkDragOver(args)
        }
        root.dragLeave.addHandler { [weak self] _, _ in self?.clearLinkDrag() }
        root.drop.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            self.linkDropped(args)
        }
    }

    /// Reads the drag's address: a web link, Chromium's and Edge's URL format, or plain text.
    private func readLink(_ args: DragEventArgs, queue: WinAppSDK.DispatcherQueue?) {
        drag.linkDrag += 1
        drag.link = nil
        drag.linkRead = false
        drag.linkPending = nil
        let mark = drag.linkDrag
        guard let view = args.dataView else { return }
        let deliver: (String?, Bool) -> Void = { [weak self] text, isURL in
            _ = try? queue?.tryEnqueue {
                MainActor.assumeIsolated {
                    guard let self, self.drag.linkDrag == mark else { return }
                    self.drag.linkRead = true
                    guard let text else { return }
                    let item = isURL ? SidebarLinkDrop.Item(url: text) : SidebarLinkDrop.Item(text: text)
                    self.drag.link = SidebarLinkDrop.tab(from: [item])
                    if let drop = self.drag.linkPending, let link = self.drag.link {
                        self.drag.linkPending = nil
                        SidebarDropPlan.dropLink(link, drop: drop, space: self.store.focusedSpaceID(window: self.windowID), store: self.store,
                                                 window: self.windowID)
                    }
                }
            }
        }
        if (try? view.contains("WebLink")) == true, let op = try? view.getWebLinkAsync() {
            op.completed = { op, _ in
                let uri: WindowsFoundation.Uri? = (try? op?.getResults()) ?? nil
                deliver(uri?.absoluteUri, true)
            }
        } else if (try? view.contains("UniformResourceLocatorW")) == true, let op = try? view.getTextAsync("UniformResourceLocatorW") {
            op.completed = { op, _ in
                let text: String? = (try? op?.getResults()) ?? nil
                deliver(text, true)
            }
        } else if (try? view.contains("Text")) == true, let op = try? view.getTextAsync() {
            op.completed = { op, _ in
                let text: String? = (try? op?.getResults()) ?? nil
                deliver(text, false)
            }
        }
    }

    /// Something that may be a link is over the sidebar: where it would land, shown as a row drag's
    /// line is. A sidebar row's own drag never comes this way (it isn't an OLE drag).
    private func linkDragOver(_ args: DragEventArgs) {
        guard drag.source == nil, let view = args.dataView, let point = try? args.getPosition(overlay) else {
            args.acceptedOperation = .none
            return
        }
        let p = (x: Double(point.x), y: Double(point.y))
        // A file may be on its way to a page inside a folder. Let it open the row without reading
        // a file or claiming a link drop.
        let link = ["WebLink", "UniformResourceLocatorW", "Text"].contains { (try? view.contains($0)) == true }
        if link || (try? view.contains("StorageItems")) == true { springOver(p, sidebarItem: false) }
        guard link else {
            drag.target = nil
            args.acceptedOperation = .none
            return
        }
        // Text that turns out not to be an address takes nothing.
        let drop = drag.linkRead && drag.link == nil ? nil : listDrop(SidebarDropPlan.link, at: p)
        let target = drop.flatMap { $0.target == nil ? nil : SidebarDragTarget.list($0) }
        drag.target = target
        args.acceptedOperation = target == nil ? .none : .copy
        args.handled = true
        drawPreview(p)
    }

    private func linkDropped(_ args: DragEventArgs) {
        defer { clearLinkDrag(landing: true) }
        guard drag.source == nil, case .list(let drop)? = drag.target else { return }
        args.acceptedOperation = .copy
        args.handled = true
        if let link = drag.link {
            SidebarDropPlan.dropLink(link, drop: drop, space: store.focusedSpaceID(window: windowID), store: store, window: windowID)
        } else {
            // Still reading: it opens when the address arrives.
            drag.linkPending = drop
        }
    }

    private func clearLinkDrag(landing: Bool = false) {
        guard drag.source == nil else { return }
        endSpring(landing: landing)
        drag.target = nil
        drawPreview((x: -1, y: -1))
    }
}

