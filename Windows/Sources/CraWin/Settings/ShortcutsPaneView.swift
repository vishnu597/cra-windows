import CraCore
import Foundation
import UWP
import WindowsFoundation
import WinSDK
import WinUI

/// Dia's Shortcuts pane (ShortcutsPane on the Mac): a search field with filter and more
/// buttons, a 272 DIP list card of actions under their menu titles (36 DIP rows, keys at the
/// right), and a detail column with the action's title, description and a black full-width
/// shortcut field. Click the field, then press the new keys; Esc cancels, Backspace or Delete
/// removes the shortcut.
@MainActor
final class ShortcutsPaneView {
    let root = Grid()
    private let bindings: KeyBindingRegistry
    private let palette: SettingsPalette
    private let store: SidebarStore
    private var tabs: [String: PinnedTabShortcut] = [:]
    private let search = TextBox()
    private let customizedItem = ToggleMenuFlyoutItem()
    private let conflictingItem = ToggleMenuFlyoutItem()
    private let rows = StackPanel()

    /// Arc's big keys over the action's name, in the accent colour (#2156), and the pair shown with nothing picked.
    private let bigKeys = StackPanel()
    private let detail = StackPanel()
    private let empty = StackPanel()
    private let titleText = UI.text("", size: 22, trimmed: false)
    private let descriptionText = UI.text("", size: 15, trimmed: false)
    private let recorderText = UI.text("", size: 15, trimmed: false)
    private var recorder: Button!
    private let conflictText = UI.text("", size: 11, trimmed: false)
    private let resetItem = MenuFlyoutItem()
    private let removeItem = MenuFlyoutItem()
    /// Arc 1.172.2's priority pop-up under a rule: who gets the keys when the page wants them too (#374).
    private let priorityPanel = StackPanel()
    private let priorityLabel = UI.text("", size: 13, trimmed: false)
    private let prioritySubtitle = UI.text("", size: 12, trimmed: false)
    private var priorityItems: [(ShortcutPriority, ToggleMenuFlyoutItem)] = []

    private var selectedID: String?
    private var recording = false

    /// Dia's selected shortcut row (sampled 95,144,229 in dark mode; it is not the accent colour).
    private static let selectionFill = UI.brush(95, 144, 229)
    private static let warning = UI.brush(255, 149, 0)
    private static let searchHeight: Double = 32
    private static let gap: Double = 14
    private static let bottom: Double = 20

    init(bindings: KeyBindingRegistry, palette: SettingsPalette, store: SidebarStore) {
        self.store = store
        self.bindings = bindings
        self.palette = palette
        let inset = Double(DiaSettingsMetrics.shortcutsInset)
        root.margin = Thickness(left: inset, top: inset, right: 20.5, bottom: Self.bottom)
        root.rowDefinitions.append(UI.row(UI.auto))
        root.rowDefinitions.append(UI.row(UI.auto))
        let top = makeSearchRow()
        root.children.append(top)
        let body = Grid()
        body.margin = Thickness(left: 0, top: Self.gap, right: 0, bottom: 0)
        body.columnDefinitions.append(UI.column(UI.pixels(Double(DiaSettingsMetrics.shortcutsListWidth))))
        body.columnDefinitions.append(UI.column(UI.pixels(15)))
        body.columnDefinitions.append(UI.column(UI.star))
        let list = makeList()
        body.children.append(list)
        let right = makeDetail()
        body.children.append(right)
        try? Grid.setColumn(right, 2)
        root.children.append(body)
        try? Grid.setRow(body, 1)
        render()
    }

    // MARK: Layout

    private func makeSearchRow() -> UIElement {
        let row = Grid()
        row.columnSpacing = 6
        row.columnDefinitions.append(UI.column(UI.star))
        row.columnDefinitions.append(UI.column(UI.auto))
        row.columnDefinitions.append(UI.column(UI.auto))
        search.placeholderText = "Search by name or keys, like Ctrl T"
        search.height = Self.searchHeight
        search.isSpellCheckEnabled = false
        search.textChanged.addHandler { [weak self] _, _ in self?.render() }
        try? AutomationProperties.setName(search, "Search shortcuts")
        row.children.append(search)

        let filter = MenuFlyout()
        customizedItem.text = "Customized Shortcuts"
        conflictingItem.text = "Conflicting Shortcuts"
        for item in [customizedItem, conflictingItem] {
            item.click.addHandler { [weak self] _, _ in self?.render() }
            filter.items.append(item)
        }
        let more = MenuFlyout()
        more.items.append(UI.menuItem(L10n.tr("Reset All Shortcuts")) { [weak self] in self?.bindings.resetOverrides() })
        for (i, (glyph, menu, name)) in [("\u{E71C}", filter, "Filter"), ("\u{E712}", more, "More")].enumerated() {
            let icon = FontIcon()
            icon.glyph = glyph
            icon.fontSize = 13
            icon.foreground = palette.text
            let button = UI.button(icon, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) {}
            button.clickMode = .release
            button.width = Self.searchHeight
            button.height = Self.searchHeight
            button.flyout = menu
            try? ToolTipService.setToolTip(button, name)
            try? AutomationProperties.setName(button, name)
            row.children.append(button)
            try? Grid.setColumn(button, Int32(i + 1))
        }
        return row
    }

    /// Dia's list card is the window colour with a hairline outline (not the filled card).
    private func makeList() -> UIElement {
        let card = Border()
        let corner = Double(DiaSettingsMetrics.cardCorner)
        card.cornerRadius = CornerRadius(topLeft: corner, topRight: corner, bottomRight: corner, bottomLeft: corner)
        card.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        card.borderBrush = palette.hairline
        // The window doesn't resize: the card reaches the pane's bottom inset.
        card.height = Double(DiaSettingsMetrics.windowSize.height - DiaSettingsMetrics.toolbarHeight - DiaSettingsMetrics.shortcutsInset)
            - Self.searchHeight - Self.gap - Self.bottom
        let scroll = ScrollViewer()
        scroll.horizontalScrollBarVisibility = .disabled
        scroll.verticalScrollBarVisibility = .auto
        rows.orientation = .vertical
        scroll.content = rows
        card.child = scroll
        return card
    }

    private func makeDetail() -> FrameworkElement {
        let column = Grid()
        detail.orientation = .vertical
        detail.spacing = 14
        bigKeys.orientation = .horizontal
        bigKeys.spacing = Self.keyGap
        bigKeys.margin = Thickness(left: 0, top: 0, right: 0, bottom: 8)
        detail.children.append(bigKeys)

        let header = Grid()
        header.columnDefinitions.append(UI.column(UI.star))
        header.columnDefinitions.append(UI.column(UI.auto))
        titleText.fontWeight = UWP.FontWeight(weight: 700)
        titleText.foreground = palette.text
        titleText.textWrapping = .wrap
        header.children.append(titleText)
        let gear = FontIcon()
        gear.glyph = "\u{E713}"
        gear.fontSize = 16
        gear.foreground = palette.secondaryText
        let gearButton = UI.button(gear, padding: Thickness(left: 6, top: 4, right: 6, bottom: 4)) {}
        gearButton.clickMode = .release
        gearButton.verticalAlignment = .top
        let menu = MenuFlyout()
        resetItem.text = "Reset to Default"
        resetItem.click.addHandler { [weak self] _, _ in
            guard let self, let id = self.selectedID else { return }
            self.bindings.resetShortcuts(for: id)
        }
        removeItem.text = "Remove Shortcut"
        removeItem.click.addHandler { [weak self] _, _ in
            guard let self, let id = self.selectedID else { return }
            self.bindings.setShortcuts([], for: id)
        }
        menu.items.append(resetItem)
        menu.items.append(removeItem)
        gearButton.flyout = menu
        try? ToolTipService.setToolTip(gearButton, "Shortcut options")
        try? AutomationProperties.setName(gearButton, "Shortcut options")
        header.children.append(gearButton)
        try? Grid.setColumn(gearButton, 1)
        detail.children.append(header)

        descriptionText.foreground = palette.secondaryText
        descriptionText.textWrapping = .wrap
        detail.children.append(descriptionText)

        recorderText.fontWeight = UWP.FontWeight(weight: 600)
        recorderText.horizontalAlignment = .center
        recorder = UI.button(recorderText, fill: UI.brush(0, 0, 0), padding: Thickness(left: 8, top: 0, right: 8, bottom: 0)) { [weak self] in
            guard let self else { return }
            self.recording ? self.stopRecording() : self.startRecording()
        }
        recorder.height = 29
        // Stays black under the pointer (WinUI's hover fill would hide the white keys).
        _ = recorder.resources.insert("ButtonBackgroundPointerOver", UI.brush(28, 28, 28))
        _ = recorder.resources.insert("ButtonBackgroundPressed", UI.brush(40, 40, 40))
        recorder.horizontalAlignment = .stretch
        recorder.horizontalContentAlignment = .center
        recorder.cornerRadius = CornerRadius(topLeft: 8, topRight: 8, bottomRight: 8, bottomLeft: 8)
        recorder.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        try? ToolTipService.setToolTip(recorder, "Click, then press the new shortcut. Esc cancels, Backspace removes it.")
        try? AutomationProperties.setName(recorder, "Shortcut")
        recorder.previewKeyDown.addHandler { [weak self] _, args in
            guard let self, let args, self.recording else { return }
            args.handled = true
            self.record(Int32(truncatingIfNeeded: args.key.rawValue))
        }
        recorder.lostFocus.addHandler { [weak self] _, _ in self?.stopRecording() }
        detail.children.append(recorder)

        conflictText.foreground = Self.warning
        conflictText.textWrapping = .wrap
        detail.children.append(conflictText)

        priorityPanel.orientation = .vertical
        priorityPanel.spacing = 10
        let rule = Border()
        rule.height = 1
        rule.background = palette.hairline
        rule.margin = Thickness(left: 0, top: 8, right: 0, bottom: 6)
        priorityPanel.children.append(rule)
        let choice = StackPanel()
        choice.orientation = .horizontal
        choice.spacing = 8
        priorityLabel.foreground = palette.text
        choice.children.append(priorityLabel)
        let chevron = FontIcon()
        chevron.glyph = "\u{E70D}"  // ChevronDown
        chevron.fontSize = 10
        chevron.foreground = palette.secondaryText
        chevron.verticalAlignment = .center
        choice.children.append(chevron)
        let pop = UI.button(choice, fill: palette.hairline, padding: Thickness(left: 10, top: 4, right: 10, bottom: 4)) {}
        pop.clickMode = .release
        pop.horizontalAlignment = .left
        let options = MenuFlyout()
        for p in ShortcutPriority.allCases {
            let item = ToggleMenuFlyoutItem()
            item.text = L10n.lookup(p.title)
            item.click.addHandler { [weak self] _, _ in
                guard let self, let id = self.selectedID else { return }
                self.bindings.setPriority(p, for: id)
                self.render()
            }
            options.items.append(item)
            priorityItems.append((p, item))
        }
        pop.flyout = options
        try? AutomationProperties.setName(pop, L10n.tr("Priority"))
        priorityPanel.children.append(pop)
        prioritySubtitle.foreground = palette.secondaryText
        prioritySubtitle.textWrapping = .wrap
        priorityPanel.children.append(prioritySubtitle)
        detail.children.append(priorityPanel)

        empty.orientation = .vertical
        empty.spacing = 14
        let sample = StackPanel()
        sample.orientation = .horizontal
        sample.spacing = Self.keyGap
        sample.margin = Thickness(left: 0, top: 0, right: 0, bottom: 8)
        fill(sample, keys: ["Ctrl", Self.smiley])
        empty.children.append(sample)
        for line in ["Perform common actions in Cra faster and from anywhere.", "Select an action to customize its keyboard shortcut."] {
            let t = UI.text(line, size: 15, color: palette.secondaryText, trimmed: false)
            t.textWrapping = .wrap
            empty.children.append(t)
        }
        column.children.append(detail)
        column.children.append(empty)
        return column
    }

    // MARK: Drawing

    /// The list and the detail for the current bindings, search and selection. Called whenever
    /// the bindings change (SettingsWindow's refresh tracks what this reads).
    func render() {
        var groups = ShortcutsList.groups(in: bindings, query: search.text, customizedOnly: customizedItem.isChecked,
                                          conflictingOnly: conflictingItem.isChecked)
        let targets = bindings.tabTargets(in: store)
        tabs = Dictionary(targets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for kind in PinnedTabShortcut.Kind.allCases {
            let matches = targets.filter { tab in
                tab.kind == kind && tab.matches(search.text)
                    && (!customizedItem.isChecked || bindings.isOverridden(tab.id))
                    && (!conflictingItem.isChecked || !bindings.conflicts(of: tab.action).isEmpty)
            }
            if !matches.isEmpty { groups.append(ShortcutsList.Group(title: kind.title, actions: matches.map(\.action))) }
        }
        rows.children.clear()
        for group in groups {
            let title = UI.text(L10n.lookup(group.title), size: 11, color: palette.secondaryText)
            title.fontWeight = UWP.FontWeight(weight: 600)
            title.verticalAlignment = .bottom
            title.margin = Thickness(left: 10, top: 0, right: 0, bottom: 4)
            let header = Border()
            header.height = Double(DiaSettingsMetrics.shortcutsRowHeight)
            header.child = title
            rows.children.append(header)
            for action in group.actions {
                let line = Border()
                line.height = 1
                line.background = palette.hairline
                rows.children.append(line)
                rows.children.append(row(action))
            }
        }
        renderDetail()
    }

    private func row(_ action: KeyAction) -> Button {
        let selected = action.id == selectedID
        let content = Grid()
        content.columnSpacing = 8
        content.columnDefinitions.append(UI.column(UI.star))
        content.columnDefinitions.append(UI.column(UI.auto))
        let name = UI.text(tabs[action.id]?.title ?? L10n.lookup(action.name), color: selected ? palette.onAccent : palette.text)
        name.verticalAlignment = .center
        content.children.append(name)
        // The key chip, dark in dark mode as Arc's (#2156, CraCore ShortcutChipStyle).
        let style = ShortcutChipStyle.style(dark: palette.isDark)
        let label = UI.text(action.shortcuts.isEmpty ? "---" : action.shortcuts.map(\.windowsDisplay).joined(separator: "  "),
                            size: 12, color: Self.brush(style.keys), trimmed: false)
        label.fontWeight = UWP.FontWeight(weight: 500)
        label.horizontalAlignment = .center
        label.verticalAlignment = .center
        let keys = Border()
        keys.minWidth = 64
        keys.height = 24
        keys.padding = Thickness(left: 7, top: 0, right: 7, bottom: 0)
        keys.cornerRadius = CornerRadius(topLeft: 5.5, topRight: 5.5, bottomRight: 5.5, bottomLeft: 5.5)
        keys.background = Self.brush(style.fill)
        keys.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        keys.borderBrush = Self.brush(style.edge)
        keys.child = label
        keys.verticalAlignment = .center
        content.children.append(keys)
        try? Grid.setColumn(keys, 1)
        let button = UI.button(content, fill: selected ? Self.selectionFill : nil,
                               padding: Thickness(left: 10, top: 0, right: 10, bottom: 0)) { [weak self] in
            guard let self else { return }
            self.stopRecording()
            self.selectedID = action.id
            self.render()
        }
        if selected {
            _ = button.resources.insert("ButtonBackgroundPointerOver", Self.selectionFill)
            _ = button.resources.insert("ButtonBackgroundPressed", Self.selectionFill)
        }
        button.height = Double(DiaSettingsMetrics.shortcutsRowHeight)
        button.horizontalAlignment = .stretch
        button.horizontalContentAlignment = .stretch
        button.cornerRadius = CornerRadius(topLeft: 0, topRight: 0, bottomRight: 0, bottomLeft: 0)
        try? AutomationProperties.setName(button, tabs[action.id]?.title ?? L10n.lookup(action.name))
        return button
    }

    private func renderDetail() {
        guard let action = selectedID.flatMap({ tabs[$0]?.action ?? bindings.action($0) }) else {
            detail.visibility = .collapsed
            empty.visibility = .visible
            return
        }
        detail.visibility = .visible
        empty.visibility = .collapsed
        // Two blank, faint keys for an action with no shortcut, as on the Mac.
        let caps = action.primary?.windowsCaps ?? []
        fill(bigKeys, keys: caps.isEmpty ? ["", ""] : caps)
        bigKeys.opacity = caps.isEmpty ? 0.4 : 1
        titleText.text = tabs[action.id]?.title ?? L10n.lookup(action.name)
        descriptionText.text = tabs[action.id]?.subtitle ?? ShortcutDescriptions.text(for: action)
        recorder.isEnabled = tabs[action.id]?.kind != .unavailable
        if !recorder.isEnabled { recording = false }
        resetItem.isEnabled = bindings.isOverridden(action.id)
        removeItem.isEnabled = !action.shortcuts.isEmpty
        recorderText.text = recording ? "Press keys…" : action.shortcuts.isEmpty ? "None" : action.shortcuts.map(\.windowsDisplay).joined(separator: "  ")
        recorderText.foreground = recording ? palette.accent : palette.onAccent
        recorder.borderBrush = recording ? palette.accent : UI.clear
        let note = ShortcutsList.conflictNote(bindings.conflicts(of: action))
        conflictText.text = note ?? ""
        conflictText.visibility = note == nil ? .collapsed : .visible
        // Only an action with keys has keys to give anyone (Arc shows no pop-up without one).
        let priority = bindings.priority(of: action.id)
        priorityPanel.visibility = action.shortcuts.isEmpty ? .collapsed : .visible
        priorityLabel.text = L10n.lookup(priority.title)
        prioritySubtitle.text = L10n.lookup(priority.subtitle)
        for (p, item) in priorityItems { item.isChecked = p == priority }
    }

    // MARK: Keys

    private static let keyGap: Double = 6
    /// Segoe's smiling face, the Mac's sample key.
    private static let smiley = "\u{E76E}"
    /// The detail column's width in a window that doesn't resize: more than three keys draw smaller to fit it.
    private static let keysWidth: Double = 244

    private static func brush(_ tone: ShortcutChipStyle.Tone) -> SolidColorBrush {
        let v = UI.byte(tone.white)
        return UI.brush(v, v, v, alpha: UI.byte(tone.alpha))
    }

    private func fill(_ panel: StackPanel, keys: [String]) {
        let accent = WinAppearance.accent
        let colors = ShortcutKeyCapColors(accent: RGB(Double(accent.r) / 255, Double(accent.g) / 255, Double(accent.b) / 255))
        let side = min(64, ((Self.keysWidth - Self.keyGap * Double(keys.count - 1)) / Double(max(1, keys.count))).rounded(.down))
        panel.children.clear()
        for key in keys { panel.children.append(Self.bigKey(key, side: side, colors: colors)) }
    }

    /// One of the big keys: a light cap on a darker rim (the Mac's BigKeyCap, 64 square). Windows' keys are words, so
    /// a longer name draws smaller.
    private static func bigKey(_ name: String, side: Double, colors: ShortcutKeyCapColors) -> Border {
        let s = side / 64
        let fill = LinearGradientBrush()
        fill.startPoint = WindowsFoundation.Point(x: 0, y: 0)
        fill.endPoint = WindowsFoundation.Point(x: 0, y: 1)
        for (offset, color) in [(0.0, colors.capTop), (1.0, colors.capBottom)] {
            let stop = GradientStop()
            stop.color = UI.color(color)
            stop.offset = offset
            fill.gradientStops.append(stop)
        }
        let size: Double = switch name.count {
        case ...2: 28
        case ...5: 18
        case 6: 14
        default: 10
        }
        let text = UI.text(name, size: size * s, color: UI.brush(colors.glyph), trimmed: false)
        text.fontWeight = UWP.FontWeight(weight: 700)
        if name == smiley { text.fontFamily = FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets") }
        text.horizontalAlignment = .center
        text.verticalAlignment = .center
        let cap = Border()
        cap.margin = Thickness(left: 4 * s, top: 4 * s, right: 4 * s, bottom: 8 * s)
        cap.cornerRadius = CornerRadius(topLeft: 9 * s, topRight: 9 * s, bottomRight: 9 * s, bottomLeft: 9 * s)
        cap.background = fill
        cap.child = text
        let rim = Border()
        rim.width = side
        rim.height = side
        rim.cornerRadius = CornerRadius(topLeft: 12 * s, topRight: 12 * s, bottomRight: 12 * s, bottomLeft: 12 * s)
        rim.background = UI.brush(colors.rim)
        rim.child = cap
        return rim
    }

    // MARK: Recording

    private func startRecording() {
        recording = true
        _ = try? recorder.focus(.programmatic)
        renderDetail()
    }

    private func stopRecording() {
        guard recording else { return }
        recording = false
        renderDetail()
    }

    private func warn(_ message: String) {
        conflictText.text = message
        conflictText.visibility = .visible
    }

    /// A key while recording: Esc cancels, Backspace or Delete alone or with Shift removes the shortcut, a
    /// modifier on its own waits for the rest, anything else becomes the shortcut.
    private func record(_ vk: Int32) {
        guard let id = selectedID else { return stopRecording() }
        let control = Self.isDown(0x11), shift = Self.isDown(0x10), alt = Self.isDown(0x12)
        let windows = Self.isDown(0x5B) || Self.isDown(0x5C)
        // Esc stops; Backspace or Delete alone or with Shift removes the shortcut, with Ctrl, Alt or Win records it
        // (KeyChord.recordingStep, the Mac's rule, #1360).
        switch KeyChord.recordingStep(windowsVirtualKey: vk, control: control, shift: shift, alt: alt, windows: windows) {
        case .cancel: stopRecording()
        case .clear:
            recording = false
            bindings.setShortcuts([], for: id)
            render()
        case .record:
            guard let chord = KeyChord.recorded(windowsVirtualKey: vk, control: control, shift: shift, alt: alt, windows: windows) else { return }
            if WinKeyboard.typesCharacter(chord) {
                warn("Those keys type a character on this keyboard.")
                return
            }
            if PinnedTabShortcut.tabID(for: id) != nil && !PinnedTabShortcut.accepts(chord) {
                warn("Use Ctrl or the Windows key with another key.")
                return
            }
            if let conflict = bindings.tabConflict(chord, for: id) {
                let name = tabs[conflict.id]?.title ?? L10n.lookup(conflict.name)
                warn("Already assigned to \(name). Choose another shortcut.")
                return
            }
            recording = false
            bindings.setShortcuts([chord], for: id)
            render()
        }
    }

    private static func isDown(_ virtualKey: Int32) -> Bool { GetKeyState(virtualKey) < 0 }
}
