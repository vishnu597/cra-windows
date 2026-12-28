import CraCore
import Foundation
import UWP
import WinAppSDK
import WinUI

/// Arc's Air Traffic Control sheet (AirTrafficControlView on the Mac), over the Settings window:
/// the title and New Route over a hairline, one two-line route per entry ("🔗 URL [Contains ⌄]
/// [text] ⊖" / "↳ Open in [Space ⌄]"), then Default below a second hairline, on a 508×440 DIP
/// card. Escape, the ✕ or a click beside the card closes it. Routes are saved as they are edited.
@MainActor
final class AirTrafficControlSheet {
    /// Covers the whole window, dimming it; collapsed while the sheet is closed.
    let root = Grid()
    private let store: SidebarStore
    private let palette: SettingsPalette
    private let card = Border()
    private let routes = StackPanel()
    private let emptyNote: TextBlock
    private let scroll = ScrollViewer()
    private let defaultRow = StackPanel()
    private var newRoute: Button!
    /// The rows' controls, which their handlers capture weakly: a WinRT control made from Swift is
    /// only a wrapper, gone once nothing in Swift holds it (see SettingsPanes.profiles).
    private var kept: [AnyObject] = []
    /// Each route's URL field, so New Route can hand the new one the keyboard.
    private var fields: [UUID: TextBox] = [:]
    private enum DestinationPickerID: Hashable { case route(UUID), defaultDestination }
    /// Stable identities let a structural change restore the replacement picker, not the pane behind.
    private var destinationButtons: [DestinationPickerID: Button] = [:]
    private var pendingDestinationRebuild: DestinationPickerID?
    /// The URL and destination stay put until the pointer is released. The rows on either
    /// side of the insertion point make room as the grip crosses their centres.
    private var routeRows: [(id: UUID, row: Grid, shift: TranslateTransform)] = []
    private var dragging: (id: UUID, handle: Border, index: Int, y: Double, heights: [CGFloat], to: Int)?

    var isShown: Bool { root.visibility == .visible }

    init(store: SidebarStore, palette: SettingsPalette) {
        self.store = store
        self.palette = palette
        emptyNote = UI.text(AirTrafficControl.emptyNote, size: 12, color: palette.secondaryText, trimmed: false)
        root.visibility = .collapsed
        root.background = UI.brush(0, 0, 0, alpha: palette.isDark ? 110 : 60)
        // A click beside the card closes it, as Escape does (the window behind is dimmed and
        // can't be used while the sheet is up).
        root.tapped.addHandler { [weak self] _, args in
            guard let self, let args, !args.handled else { return }
            self.hide()
        }

        card.width = 508
        card.height = 440
        card.horizontalAlignment = .center
        card.verticalAlignment = .center
        card.cornerRadius = CornerRadius(topLeft: 10, topRight: 10, bottomRight: 10, bottomLeft: 10)
        card.background = palette.window
        card.borderBrush = palette.hairline
        card.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        card.padding = Thickness(left: 24, top: 0, right: 24, bottom: 0)
        // Tab stays on the card while it is up, not on the pane behind it.
        card.tabFocusNavigation = .cycle
        card.tapped.addHandler { _, args in
            args?.handled = true
        }
        root.children.append(card)

        let layout = Grid()
        layout.rowDefinitions.append(UI.row(UI.pixels(84)))
        layout.rowDefinitions.append(UI.row(UI.pixels(1)))
        layout.rowDefinitions.append(UI.row(UI.star))
        layout.rowDefinitions.append(UI.row(UI.pixels(1)))
        layout.rowDefinitions.append(UI.row(UI.pixels(90)))
        card.child = layout

        let header = makeHeader()
        layout.children.append(header)
        for row in [Int32(1), 3] {
            let line = Border()
            line.background = palette.hairline
            layout.children.append(line)
            try? Grid.setRow(line, row)
        }

        let middle = Grid()
        routes.orientation = .vertical
        routes.spacing = 24
        routes.padding = Thickness(left: 4, top: 24, right: 0, bottom: 16)
        scroll.content = routes
        scroll.horizontalScrollBarVisibility = .disabled
        scroll.verticalScrollBarVisibility = .auto
        middle.children.append(scroll)
        emptyNote.textWrapping = .wrap
        emptyNote.textAlignment = .center
        emptyNote.maxWidth = 300
        emptyNote.horizontalAlignment = .center
        emptyNote.verticalAlignment = .center
        middle.children.append(emptyNote)
        layout.children.append(middle)
        try? Grid.setRow(middle, 2)

        defaultRow.orientation = .horizontal
        defaultRow.verticalAlignment = .center
        defaultRow.padding = Thickness(left: 36, top: 0, right: 0, bottom: 0)
        layout.children.append(defaultRow)
        try? Grid.setRow(defaultRow, 4)
    }

    /// The button that opened the sheet, which has the keyboard again once it closes.
    private weak var opener: Button?

    /// Arc opens the sheet with nothing chosen; the keyboard starts on New Route.
    func show(from opener: Button?) {
        self.opener = opener
        pendingDestinationRebuild = nil
        rebuild()
        root.visibility = .visible
        _ = try? newRoute.focus(.programmatic)
    }

    func hide() {
        guard isShown else { return }
        root.visibility = .collapsed
        _ = cancelDrag()
        routeRows.removeAll()
        routes.children.clear()
        defaultRow.children.clear()
        kept.removeAll()
        fields.removeAll()
        destinationButtons.removeAll()
        pendingDestinationRebuild = nil
        _ = try? opener?.focus(.programmatic)
    }

    // MARK: Layout

    private func makeHeader() -> Grid {
        let header = Grid()
        header.padding = Thickness(left: 0, top: 8, right: 0, bottom: 0)
        header.columnDefinitions.append(UI.column(UI.star))
        header.columnDefinitions.append(UI.column(UI.auto))
        header.columnDefinitions.append(UI.column(UI.auto))
        let title = UI.text(AirTrafficControl.title, color: palette.text)
        title.fontWeight = UWP.FontWeight(weight: 700)
        title.verticalAlignment = .center
        header.children.append(title)

        let add = Button()
        add.content = UI.text(L10n.tr("New Route"), trimmed: false)
        add.width = 94
        add.horizontalContentAlignment = .center
        add.verticalAlignment = .center
        add.click.addHandler { [weak self] _, _ in self?.addRoute() }
        newRoute = add
        header.children.append(add)
        try? Grid.setColumn(add, 1)

        let glyph = FontIcon()
        glyph.glyph = "\u{E711}"  // Cancel
        glyph.fontSize = 13
        glyph.foreground = palette.secondaryText
        let close = UI.button(glyph, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in self?.hide() }
        close.width = 32
        close.height = 32
        close.margin = Thickness(left: 24, top: 0, right: 0, bottom: 0)
        close.verticalAlignment = .center
        try? ToolTipService.setToolTip(close, "Close")
        try? AutomationProperties.setName(close, L10n.tr("Close"))
        header.children.append(close)
        try? Grid.setColumn(close, 2)
        return header
    }

    /// The routes and the Default row, from the settings as they are now.
    private func rebuild() {
        _ = cancelDrag()
        routeRows.removeAll()
        routes.children.clear()
        defaultRow.children.clear()
        kept.removeAll()
        fields.removeAll()
        destinationButtons.removeAll()
        for route in store.settings.linkRoutes { routes.children.append(routeRow(route)) }
        emptyNote.visibility = store.settings.linkRoutes.isEmpty ? .visible : .collapsed

        let label = UI.text(L10n.tr("Default"), color: palette.text)
        label.width = 104
        label.verticalAlignment = .center
        defaultRow.children.append(label)
        defaultRow.children.append(destinationPicker(store.settings.defaultLinkDestination, id: .defaultDestination, name: "Default destination") { [store] destination in
            store.settings.defaultLinkDestination = destination
        })
    }

    private func routeRow(_ route: LinkRoute) -> UIElement {
        let id = route.id
        let row = StackPanel()
        row.orientation = .vertical
        row.spacing = 4

        let first = StackPanel()
        first.orientation = .horizontal
        first.spacing = 8
        let url = label("URL", glyph: "\u{E71B}")  // Link
        url.width = 49
        first.children.append(url)

        let styles = LinkMatchStyle.allCases
        let match = ComboBox()
        match.width = 110
        match.verticalAlignment = .center
        for style in styles { match.items.append(style.label) }
        match.selectedIndex = Int32(styles.firstIndex(of: route.match) ?? 0)
        match.selectionChanged.addHandler { [weak self, weak match] _, _ in
            guard let match, styles.indices.contains(Int(match.selectedIndex)) else { return }
            self?.update(id) { $0.match = styles[Int(match.selectedIndex)] }
        }
        try? AutomationProperties.setName(match, L10n.tr("Match"))
        first.children.append(match)

        let field = TextBox()
        field.width = 210
        field.verticalAlignment = .center
        field.text = route.text
        field.placeholderText = AirTrafficControl.placeholder
        field.textChanged.addHandler { [weak self, weak field] _, _ in
            guard let field else { return }
            let text = field.text
            self?.update(id) { $0.text = text }
        }
        try? AutomationProperties.setName(field, L10n.tr("Link URL"))
        first.children.append(field)

        let minus = FontIcon()
        minus.glyph = "\u{ECC9}"  // RemoveFrom: a minus in a circle
        minus.fontSize = 14
        minus.foreground = palette.secondaryText
        let remove = UI.button(minus, padding: Thickness(left: 4, top: 4, right: 4, bottom: 4)) { [weak self] in self?.removeRoute(id) }
        remove.verticalAlignment = .center
        try? AutomationProperties.setName(remove, L10n.tr("Remove"))
        try? ToolTipService.setToolTip(remove, "Remove")
        first.children.append(remove)
        row.children.append(first)

        let second = StackPanel()
        second.orientation = .horizontal
        second.spacing = 8
        second.padding = Thickness(left: 74, top: 0, right: 0, bottom: 0)
        let openIn = label("Open in", glyph: "\u{E7A6}")  // Redo: an arrow turning right
        openIn.width = 70
        second.children.append(openIn)
        second.children.append(destinationPicker(route.destination, id: .route(id), name: "Open in") { [weak self] destination in
            self?.update(id) { $0.destination = destination }
        })
        row.children.append(second)
        kept += [match, field]
        fields[id] = field
        let box = Grid()
        box.columnDefinitions.append(UI.column(UI.pixels(27)))
        box.columnDefinitions.append(UI.column(UI.star))
        box.children.append(grip(id))
        box.children.append(row)
        try? Grid.setColumn(row, 1)
        let shift = TranslateTransform()
        box.renderTransform = shift
        routeRows.append((id, box, shift))
        return box
    }

    // MARK: First matching route wins

    private func grip(_ id: UUID) -> Border {
        let handle = Border()
        let icon = FontIcon()
        icon.glyph = "\u{E700}"
        icon.fontSize = 13
        icon.foreground = palette.secondaryText
        handle.child = icon
        handle.width = 26
        handle.background = UI.clear
        try? AutomationProperties.setName(handle, "Move route")
        try? ToolTipService.setToolTip(handle, "Drag to reorder routes. The first match wins.")
        let menu = MenuFlyout()
        for (step, name) in [(-1, "Move up"), (1, "Move down")] {
            let action = UI.menuItem(name) { [weak self] in
                guard let self, let from = self.routeRows.firstIndex(where: { $0.id == id }) else { return }
                self.move(id, to: from + step)
            }
            action.isEnabled = store.settings.linkRoutes.indices.contains(routeRows.count + step)
            menu.items.append(action)
        }
        handle.contextFlyout = menu
        handle.pointerPressed.addHandler { [weak self, weak handle] _, args in
            guard let self, let handle, self.dragging == nil, self.routeRows.count > 1, let args,
                  let from = self.routeRows.firstIndex(where: { $0.id == id }),
                  let point = try? args.getCurrentPoint(self.routes),
                  args.pointer?.pointerDeviceType != .mouse || point.properties?.isLeftButtonPressed == true,
                  (try? handle.capturePointer(args.pointer)) == true else { return }
            args.handled = true
            let heights = self.routeRows.map { CGFloat($0.row.actualHeight + self.routes.spacing) }
            self.dragging = (id, handle, from, Double(point.position.y), heights, from)
            try? Canvas.setZIndex(self.routeRows[from].row, 1)
        }
        handle.pointerMoved.addHandler { [weak self] _, args in
            guard let self, self.dragging?.id == id, let args, let point = try? args.getCurrentPoint(self.routes) else { return }
            args.handled = true
            self.preview(y: Double(point.position.y))
        }
        handle.pointerReleased.addHandler { [weak self] _, args in
            guard let self, self.dragging?.id == id else { return }
            args?.handled = true
            defer { _ = self.cancelDrag() }
            guard let args, let local = try? args.getCurrentPoint(self.scroll),
                  (0...self.scroll.actualWidth).contains(Double(local.position.x)),
                  (0...self.scroll.actualHeight).contains(Double(local.position.y)),
                  let point = try? args.getCurrentPoint(self.routes) else { return }
            self.preview(y: Double(point.position.y))
            if let drag = self.dragging, drag.to != drag.index {
                _ = self.cancelDrag()
                self.move(id, to: drag.to)
            }
        }
        handle.pointerCaptureLost.addHandler { [weak self] _, _ in
            if self?.dragging?.id == id { _ = self?.cancelDrag() }
        }
        handle.pointerCanceled.addHandler { [weak self] _, _ in
            if self?.dragging?.id == id { _ = self?.cancelDrag() }
        }
        kept.append(handle)
        return handle
    }

    private func preview(y: Double) {
        guard let drag = dragging else { return }
        let dy = CGFloat(y - drag.y)
        let to = LinkRouteList.dropIndex(from: drag.index, translation: dy, heights: drag.heights)
        dragging?.to = to
        for (index, entry) in routeRows.enumerated() {
            entry.shift.y = Double(index == drag.index ? dy :
                LinkRouteList.shift(of: index, from: drag.index, to: to, heights: drag.heights))
        }
    }

    func cancelDrag() -> Bool {
        guard let drag = dragging else { return false }
        dragging = nil
        _ = try? drag.handle.releasePointerCaptures()
        for entry in routeRows { entry.shift.y = 0 }
        try? Canvas.setZIndex(routeRows[drag.index].row, 0)
        return true
    }

    private func move(_ id: UUID, to index: Int) {
        let current = store.settings.linkRoutes
        guard current.map(\.id) == routeRows.map({ $0.id }) else { return rebuild() }
        store.settings.linkRoutes = LinkRouteList.moved(current, id: id, to: index)
        rebuild()
        _ = try? fields[id]?.focus(.programmatic)
    }

    /// A Little Window can keep a particular space's profile and "Open in" destination (#258).
    /// CraCore supplies both menus and preserves that space when Little Window is reselected.
    private func destinationPicker(_ current: LinkDestination, id: DestinationPickerID, name: String,
                                   _ choose: @escaping @MainActor (LinkDestination) -> Void) -> StackPanel {
        let spaces = store.orderedSpaces
        let selection = DestinationSelection(current)
        let picker = StackPanel()
        picker.orientation = .vertical
        picker.spacing = 4
        let primary = destinationButton(name: name, heading: AirTrafficControl.openInSpaceTitle, choices: AirTrafficControl.choices(spaces: spaces),
                                        shown: AirTrafficControl.shown(current, spaces: spaces), closed: { [weak self] in
            self?.finishDestinationChange(id)
        }) { [weak self] destination in
            let next = AirTrafficControl.selecting(destination, current: selection.value)
            let changesLayout = next.isLittleWindow != selection.value.isLittleWindow
            selection.value = next
            choose(next)
            // Ordinary choices already update their button in place. Only adding or removing
            // the secondary space picker needs a rebuild, after this menu has closed.
            if changesLayout { self?.pendingDestinationRebuild = id }
        }
        destinationButtons[id] = primary
        picker.children.append(primary)
        if current.isLittleWindow {
            let shown = LinkDestination.littleWindow(space: AirTrafficControl.littleWindowSpace(current, spaces: spaces))
            picker.children.append(destinationButton(name: "Little Window space", heading: AirTrafficControl.littleWindowInTitle, choices: AirTrafficControl.littleWindowChoices(spaces: spaces),
                                                    shown: shown) { destination in
                selection.value = destination
                choose(destination)
            })
        }
        return picker
    }

    private func finishDestinationChange(_ id: DestinationPickerID) {
        guard pendingDestinationRebuild == id else { return }
        pendingDestinationRebuild = nil
        // Closed means the flyout is hidden. Leave its focus-restoration callback before
        // replacing controls, then give the corresponding new button the keyboard.
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [weak self] in
            guard let self, self.isShown else { return }
            self.rebuild()
            if let button = self.destinationButtons[id] {
                _ = try? button.focus(.programmatic)
            } else {
                _ = try? self.newRoute.focus(.programmatic)
            }
        }
    }

    /// Both apps read their menu labels, destinations and deleted-space fallbacks from CraCore.
    private func destinationButton(name: String, heading: String, choices: [AirTrafficControl.Choice], shown: LinkDestination,
                                   closed: (@MainActor () -> Void)? = nil,
                                   _ choose: @escaping @MainActor (LinkDestination) -> Void) -> Button {

        let title = UI.text(choices.first { $0.destination == shown }?.title ?? "", color: palette.text)
        title.verticalAlignment = .center
        let chevron = FontIcon()
        chevron.glyph = "\u{E70D}"  // ChevronDown
        chevron.fontSize = 10
        chevron.foreground = palette.secondaryText
        chevron.verticalAlignment = .center
        let content = Grid()
        content.columnDefinitions.append(UI.column(UI.star))
        content.columnDefinitions.append(UI.column(UI.auto))
        content.children.append(title)
        content.children.append(chevron)
        try? Grid.setColumn(chevron, 1)

        let button = Button()
        button.content = content
        button.width = 165
        button.horizontalContentAlignment = .stretch
        button.verticalAlignment = .center
        try? AutomationProperties.setName(button, name)

        let menu = MenuFlyout()
        menu.closed.addHandler { _, _ in closed?() }
        let checks = MenuChecks()
        let titleItem = MenuFlyoutItem()
        titleItem.text = heading
        titleItem.isEnabled = false
        menu.items.append(titleItem)
        for choice in choices {
            if choice.afterSeparator { menu.items.append(MenuFlyoutSeparator()) }
            let item = ToggleMenuFlyoutItem()
            item.text = choice.title
            item.isChecked = choice.destination == shown
            let destination = choice.destination
            item.click.addHandler { [weak title, weak checks] _, _ in
                title?.text = choice.title
                choose(destination)
                // The checks follow the choice for the next time the menu opens.
                checks?.check(destination)
            }
            checks.items.append((destination, item))
            menu.items.append(item)
        }
        button.flyout = menu
        kept += [title, menu, checks]
        return button
    }

    /// Secondary 13 DIP text with its glyph in front ("🔗 URL", "↳ Open in").
    private func label(_ text: String, glyph: String) -> StackPanel {
        let panel = StackPanel()
        panel.orientation = .horizontal
        panel.spacing = 6
        panel.verticalAlignment = .center
        let icon = FontIcon()
        icon.glyph = glyph
        icon.fontSize = 12
        icon.foreground = palette.secondaryText
        icon.verticalAlignment = .center
        panel.children.append(icon)
        let t = UI.text(text, color: palette.secondaryText, trimmed: false)
        t.verticalAlignment = .center
        panel.children.append(t)
        return panel
    }

    // MARK: Editing

    private func update(_ id: UUID, _ change: (inout LinkRoute) -> Void) {
        guard let i = store.settings.linkRoutes.firstIndex(where: { $0.id == id }) else { return }
        var route = store.settings.linkRoutes[i]
        change(&route)
        guard route != store.settings.linkRoutes[i] else { return }
        store.settings.linkRoutes[i] = route
    }

    /// A new empty route at the bottom, its URL field taking the keyboard (and scrolled to).
    private func addRoute() {
        let route = LinkRoute()
        store.settings.linkRoutes.append(route)
        rebuild()
        _ = try? fields[route.id]?.focus(.programmatic)
    }

    private func removeRoute(_ id: UUID) {
        store.settings.linkRoutes.removeAll { $0.id == id }
        rebuild()
        _ = try? newRoute.focus(.programmatic)
    }
}

/// Both menus share the live selection without retaining any WinUI control in a handler cycle.
private final class DestinationSelection {
    var value: LinkDestination
    init(_ value: LinkDestination) { self.value = value }
}

/// A destination menu's items, checked to follow the choice.
@MainActor
private final class MenuChecks {
    var items: [(LinkDestination, ToggleMenuFlyoutItem)] = []

    func check(_ destination: LinkDestination) {
        for (d, item) in items { item.isChecked = d == destination }
    }
}
