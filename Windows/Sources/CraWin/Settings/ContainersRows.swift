import CraCore
import Foundation
import UWP
import WinUI

/// Settings ▸ Tabs ▸ Containers (#1535, the Mac's ContainersPage): each tab container's colour and name, Clear Data…,
/// Remove, and Add Container. Not Arc's: Firefox's and Ardia's tab containers, on from the start with Firefox's four,
/// one list for every space on Default. Clear Data… opens Chrome's Delete browsing data in a tab in that container,
/// which empties its cookies and site data and keeps it; Remove puts its tabs back in their space's profile and
/// deletes its folder at the next launch (DeletedProfiles).
@MainActor
final class ContainersRows {
    let element = StackPanel()
    private let store: SidebarStore
    private let palette: SettingsPalette
    private let clearData: @MainActor (UUID) -> Void
    /// The list as last drawn: ids and colours. A name typed in a field doesn't redraw, so the field keeps the keys.
    private var drawn: [String] = []
    /// WinRT wrappers the handlers reach, kept for as long as the rows are shown.
    private var kept: [AnyObject] = []

    static let blurb = "A tab in a container keeps its own cookies and site data, so you can be signed in to two accounts of one site side by side. Right-click a tab and choose Move to Container; links and pop-ups it opens stay in its container. To open a space’s new tabs in one, right-click the space and choose Default Container. Containers work in spaces on the Default profile; a space on another profile keeps that profile’s sign-ins and has none."

    init(store: SidebarStore, palette: SettingsPalette, clearData: @escaping @MainActor (UUID) -> Void) {
        self.store = store
        self.palette = palette
        self.clearData = clearData
        element.orientation = .vertical
        draw()
    }

    private var shape: [String] { store.tabContainers.map { "\($0.id.uuidString) \($0.color.rawValue)" } }

    /// Draws the rows again when a container came, went or changed colour (Settings' refresh).
    func refresh() {
        if shape != drawn { draw() }
    }

    private func draw() {
        element.children.clear()
        kept = []
        drawn = shape
        var rows: [UIElement] = store.tabContainers.map(row)
        let add = UI.button(L10n.tr("Add Container")) { [weak self] in
            guard let self else { return }
            let used = Set(self.store.tabContainers.map(\.color))
            self.store.addContainer(name: "Container \(self.store.tabContainers.count + 1)",
                                    color: TabContainer.Color.allCases.first { !used.contains($0) } ?? .blue)
            self.refresh()
        }
        kept.append(add)
        rows.append(SettingsPanes.cardRow("Tab Containers", trailing: add, palette: palette))
        element.children.append(SettingsPanes.card(rows, palette: palette))
    }

    private func row(_ c: TabContainer) -> UIElement {
        let id = c.id
        let grid = Grid()
        grid.minHeight = Double(DiaSettingsMetrics.cardRowHeight)
        grid.padding = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 4, right: Double(DiaSettingsMetrics.cardRowInset), bottom: 4)
        grid.columnSpacing = 8
        grid.columnDefinitions.append(UI.column(UI.auto))
        grid.columnDefinitions.append(UI.column(UI.star))
        grid.columnDefinitions.append(UI.column(UI.auto))

        // The colour: its dot, a menu of Firefox's eight.
        let colour = Button()
        let dot = FontIcon()
        dot.glyph = "\u{E91F}"  // Segoe Fluent Icons' filled circle
        dot.fontSize = 14
        dot.foreground = UI.brush(c.color.hex)
        colour.content = dot
        colour.verticalAlignment = .center
        try? AutomationProperties.setName(colour, L10n.tr("Colour"))
        let menu = MenuFlyout()
        for choice in TabContainer.Color.allCases {
            let item = ToggleMenuFlyoutItem()
            item.text = choice.title
            item.isChecked = choice == c.color
            let icon = FontIcon()
            icon.glyph = "\u{E91F}"
            icon.foreground = UI.brush(choice.hex)
            item.icon = icon
            item.click.addHandler { [weak self] _, _ in
                guard let self, var e = self.store.container(id) else { return }
                e.color = choice
                self.store.updateContainer(e)
                self.refresh()
            }
            menu.items.append(item)
        }
        colour.flyout = menu
        grid.children.append(colour)

        let name = TextBox()
        name.text = c.name
        name.placeholderText = L10n.tr("Name")
        name.verticalAlignment = .center
        try? AutomationProperties.setName(name, "Container name")
        name.textChanged.addHandler { [weak self] _, _ in
            guard let self, var e = self.store.container(id), e.name != name.text else { return }
            e.name = name.text
            self.store.updateContainer(e)
        }
        grid.children.append(name)
        try? Grid.setColumn(name, 1)

        let buttons = StackPanel()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.verticalAlignment = .center
        let clear = UI.button(L10n.tr("Clear Data…")) { [weak self] in self?.clearData(id) }
        try? ToolTipService.setToolTip(clear, "Choose what to delete from this container, such as its cookies and cached files. The container and its tabs stay.")
        let remove = UI.button(L10n.tr("Remove")) { [weak self] in
            self?.store.removeContainer(id)
            self?.refresh()
        }
        try? ToolTipService.setToolTip(remove, "Its tabs go back to their space’s profile; its cookies and site data are deleted.")
        buttons.children.append(clear)
        buttons.children.append(remove)
        grid.children.append(buttons)
        try? Grid.setColumn(buttons, 2)
        kept += [colour, dot, menu, name, clear, remove]
        return grid
    }
}
