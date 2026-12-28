import CraCore
import Foundation
import UWP
import WindowsFoundation
import WinUI

/// Local URL and JavaScript Quick Actions. Snippets run only in the isolated plugin host.
@MainActor
final class QuickActionsDialog {
    static let width = 508.0

    let root = Grid()
    private let store: SidebarStore
    private let alias = TextBox()
    private let kind = ComboBox()
    private let url = TextBox()
    private let script = TextBox()
    private var usesScript: Bool { kind.selectedIndex == 1 }
    private let add = Button()
    private let cancelEdit = Button()
    private let error: TextBlock
    private let list = StackPanel()
    private let empty: TextBlock
    private var editing: String?
    private var window: FloatingWindow?
    private var onDone: () -> Void = {}

    private static let card = UI.brush("#161C2F")
    private static let secondary = UI.brush("#B8B9C4")
    private static let white = UI.brush(255, 255, 255)

    init(store: SidebarStore) {
        self.store = store
        error = UI.text("", size: 11, color: UI.brush(255, 99, 99), trimmed: false)
        empty = UI.text("Quick Actions stay on this PC.", size: 12, color: Self.secondary, trimmed: false)
        root.background = Self.card
        root.requestedTheme = .dark
        root.padding = Thickness(left: 24, top: 24, right: 24, bottom: 24)
        let content = StackPanel()
        content.orientation = .vertical
        content.spacing = 14
        root.children.append(content)

        // Title, the line under it, and the close button.
        let header = Grid()
        header.columnDefinitions.append(UI.column(UI.star))
        header.columnDefinitions.append(UI.column(UI.auto))
        let titles = StackPanel()
        titles.spacing = 2
        let title = UI.text(L10n.tr("Quick Actions"), size: 13, color: Self.white, trimmed: false)
        title.fontWeight = UWP.FontWeight(weight: 700)
        titles.children.append(title)
        titles.children.append(UI.text("Type an alias in the command bar and press Return to open its URL.", size: 11,
                                       color: Self.secondary, trimmed: false))
        header.children.append(titles)
        let close = UI.button(Self.icon("\u{E711}", size: 15), padding: Thickness(left: 8, top: 8, right: 8, bottom: 8)) { [weak self] in
            self?.close()
        }
        try? AutomationProperties.setName(close, L10n.tr("Close"))
        try? ToolTipService.setToolTip(close, "Close")
        try? Grid.setColumn(close, 1)
        close.verticalAlignment = .top
        header.children.append(close)
        content.children.append(header)

        // Keep the text for each action type separate while switching between the two.
        kind.items.append(QuickAction.Kind.url.rawValue)
        kind.items.append(QuickAction.Kind.javaScript.rawValue)
        kind.selectedIndex = 0
        try? AutomationProperties.setName(kind, "Action type")
        kind.selectionChanged.addHandler { [weak self] _, _ in self?.updateAdd() }
        script.acceptsReturn = true
        script.isSpellCheckEnabled = false
        script.fontFamily = FontFamily("Cascadia Mono, Consolas")
        script.fontSize = 12
        script.placeholderText = QuickActionInvocation.template
        script.height = 96
        try? AutomationProperties.setName(script, "JavaScript function body")
        let editor = Grid()
        editor.height = 96
        url.verticalAlignment = .top
        editor.children.append(url)
        editor.children.append(script)
        let fields = Grid()
        for w in [UI.pixels(100), UI.star, UI.auto, UI.auto] { fields.columnDefinitions.append(UI.column(w)) }
        alias.placeholderText = L10n.tr("Alias")
        try? AutomationProperties.setName(alias, L10n.tr("Alias"))
        url.placeholderText = "https://example.com/team"
        try? AutomationProperties.setName(url, "URL")
        for box in [alias, url, script] { box.textChanged.addHandler { [weak self] _, _ in self?.updateAdd() } }
        try? Grid.setColumn(kind, 1)
        kind.horizontalAlignment = .stretch
        kind.margin = Thickness(left: 8, top: 0, right: 0, bottom: 0)
        cancelEdit.content = UI.text(L10n.tr("Cancel"), trimmed: false)
        cancelEdit.clickMode = .press
        cancelEdit.click.addHandler { [weak self] _, _ in self?.edit(nil) }
        try? Grid.setColumn(cancelEdit, 2)
        cancelEdit.margin = Thickness(left: 8, top: 0, right: 0, bottom: 0)
        add.clickMode = .press
        let accent = WinAppearance.accent
        add.background = UI.brush(accent.r, accent.g, accent.b)
        _ = add.resources.insert("ButtonBackgroundPointerOver", UI.brush(accent.r, accent.g, accent.b, alpha: 230))
        _ = add.resources.insert("ButtonBackgroundPressed", UI.brush(accent.r, accent.g, accent.b, alpha: 205))
        add.minWidth = 64
        add.click.addHandler { [weak self] _, _ in self?.confirm() }
        try? Grid.setColumn(add, 3)
        add.margin = Thickness(left: 8, top: 0, right: 0, bottom: 0)
        for e in [alias, kind, cancelEdit, add] as [UIElement] { fields.children.append(e) }
        content.children.append(fields)
        content.children.append(editor)

        error.textWrapping = .wrap
        error.minHeight = 32
        content.children.append(error)

        let divider = Border()
        divider.height = 1
        divider.background = UI.brush(255, 255, 255, alpha: 30)
        content.children.append(divider)

        // The saved aliases, or the line saying how to add one.
        let listArea = Grid()
        listArea.height = 156
        let scroll = ScrollViewer()
        list.spacing = 12
        list.margin = Thickness(left: 4, top: 0, right: 4, bottom: 0)
        scroll.content = list
        listArea.children.append(scroll)
        empty.horizontalAlignment = .center
        empty.verticalAlignment = .center
        listArea.children.append(empty)
        content.children.append(listArea)

        root.previewKeyDown.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            switch Int32(truncatingIfNeeded: args.key.rawValue) {
            case 0x1B: self.close()  // Escape
            case 0x0D:
                guard !self.usesScript else { return } // Return inserts a line in the editor.
                self.confirm()
            default: return
            }
            args.handled = true
        }
    }

    private static func icon(_ glyph: String, size: Double, color: Brush? = nil) -> FontIcon {
        let icon = FontIcon()
        icon.glyph = glyph
        icon.fontSize = size
        icon.foreground = color ?? secondary
        return icon
    }

    /// Shows the card centred over `owner`, the Alias field taking the keys; `onDone` runs once it goes, for the window
    /// to take the keyboard back.
    func present(over owner: HostWindow, onDone: @escaping () -> Void) {
        self.onDone = onDone
        if window == nil {
            do {
                window = try FloatingWindow(owner: owner, content: root)
                window?.onClose = { [weak self] in self?.close() }
            } catch {
                print("Cra: the Quick Actions window could not be made: \(error)")
                return
            }
        }
        edit(nil)
        reload()
        try? root.measure(WindowsFoundation.Size(width: Float(Self.width), height: .infinity))
        let height = max(320, Double(root.desiredSize.height).rounded(.up))
        let scale = owner.scale
        let position = owner.appWindow.position, size = owner.appWindow.size
        let width = (Self.width * scale).rounded(), h = (height * scale).rounded()
        let left = Double(position.x) + (Double(size.width) - width) / 2
        let top = Double(position.y) + max(0, (Double(size.height) - h) / 2)
        window?.place(origin: PointInt32(x: Int32(left.rounded()), y: Int32(top.rounded())),
                      size: SizeInt32(width: Int32(width), height: Int32(h)))
        window?.show { [weak self] in
            guard let self else { return }
            _ = try? self.alias.focus(.programmatic)
        }
    }

    /// The rows for the store's aliases, in name order.
    private func reload() {
        list.children.clear()
        let actions = store.quickActions
        let destinations = actions.destinations
        for name in actions.entries.keys.sorted() {
            let row = Grid()
            for w in [UI.pixels(100), UI.star, UI.auto, UI.auto] { row.columnDefinitions.append(UI.column(w)) }
            let label = UI.text(name, color: Self.white)
            label.verticalAlignment = .center
            let address = UI.text(destinations[name] ?? QuickAction.Kind.javaScript.rawValue, color: Self.secondary)
            address.verticalAlignment = .center
            try? Grid.setColumn(address, 1)
            address.margin = Thickness(left: 6, top: 0, right: 6, bottom: 0)
            let edit = UI.button(Self.icon("\u{E70F}", size: 12)) { [weak self] in self?.edit(name) }
            try? AutomationProperties.setName(edit, "Edit \(name)")
            try? Grid.setColumn(edit, 2)
            let remove = UI.button(Self.icon("\u{ECC9}", size: 12)) { [weak self] in self?.remove(name) }
            try? AutomationProperties.setName(remove, "Remove \(name)")
            try? Grid.setColumn(remove, 3)
            for e in [label, address, edit, remove] as [UIElement] { row.children.append(e) }
            list.children.append(row)
        }
        empty.visibility = actions.entries.isEmpty ? .visible : .collapsed
    }

    /// Starts editing `name` (its alias and URL in the fields, Save in place of Add), or ends it (nil).
    private func edit(_ name: String?) {
        editing = name
        alias.text = name ?? ""
        url.text = name.flatMap { store.quickActions.destinations[$0] } ?? ""
        let snippet = name.flatMap { store.quickActions.scripts[$0] }
        script.text = snippet ?? ""
        kind.selectedIndex = snippet == nil ? 0 : 1
        error.text = ""
        cancelEdit.visibility = name == nil ? .collapsed : .visible
        add.content = UI.text(name == nil ? "Add" : "Save", color: Self.white, trimmed: false)
        updateAdd()
        _ = try? alias.focus(.programmatic)
    }

    private func updateAdd() {
        script.visibility = usesScript ? .visible : .collapsed
        url.visibility = usesScript ? .collapsed : .visible
        add.isEnabled = !alias.text.isEmpty && !(usesScript ? script.text : url.text).isEmpty
    }

    private func confirm() {
        guard window?.isVisible == true, add.isEnabled else { return }
        let action: QuickAction = usesScript ? .javaScript(script.text) : .url(url.text)
        if let problem = store.saveQuickAction(alias: alias.text, action: action, replacing: editing) {
            error.text = problem
            error.visibility = .visible
            return
        }
        edit(nil)
        reload()
    }

    private func remove(_ name: String) {
        store.removeQuickAction(name)
        if editing == name { edit(nil) }
        reload()
    }

    private func close() {
        guard window?.isVisible == true else { return }
        window?.hide()
        let done = onDone
        onDone = {}
        done()
    }
}
