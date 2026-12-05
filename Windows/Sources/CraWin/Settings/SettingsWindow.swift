import CraCore
import Foundation
import Observation
import UWP
import WinAppSDK
import WinSDK
import WindowsFoundation
import WinUI

/// Dia's Settings window (SettingsWindowController on the Mac): 778×509 DIPs, not resizable, a
/// 204 DIP sidebar listing the panes, and over the content a 52 DIP toolbar with the
/// back/forward pill and the pane's title. Ctrl+, opens it; closing hides it, keeping its pane
/// and history for the next time.
///
/// All XAML (no pages in it), so its island covers the whole window.
@MainActor
final class SettingsWindow {
    private let appWindow: AppWindow
    private let xaml = DesktopWindowXamlSource()
    private let store: SidebarStore
    private let nav = DiaSettingsNavigation()
    private let palette = SettingsPalette()
    private let sidebarRows = StackPanel()
    private let titleText = UI.text("", size: 15, trimmed: false)
    private let backArrow = FontIcon()
    private let forwardArrow = FontIcon()
    private var backButton: Button!
    private var forwardButton: Button!
    private let scroll = ScrollViewer()
    private let searchField = TextBox()
    private let searchGlyph = FontIcon()
    private var searchButton: Button!
    private var paneToolbar: UIElement?
    private var searching = false
    private var searchSelection = 0
    private var searchResults: [WindowsSettingsSearch.Result] = []
    private var searchRows: [Button] = []
    private var unavailableSearchTargets: Set<WindowsSettingsSearch.Destination> = []
    private var shownPane: DiaSettingsPane?
    /// Puts the shown pane's controls in step with the settings (changed elsewhere, or by them).
    private var syncPane: () -> Void = {}
    private var refreshQueued = false
    /// Settings ▸ Tabs ▸ Air Traffic Control…, over the whole window.
    private var airTrafficControl: AirTrafficControlSheet!
    /// Settings ▸ Tabs ▸ Memory ▸ Always keep these sites active ▸ Sites…, over the whole window.
    private var keepActiveSites: KeepActiveSitesSheet!
    /// Settings ▸ Profiles ▸ Create Profile…: Create a new Profile in the browser window that
    /// last opened Settings.
    var onNewProfile: () -> Void = {}
    /// General ▸ Import from another browser: the browser window in use shows the Import dialog.
    var onImport: () -> Void = {}
    /// Extensions ▸ Remove… and Open Chrome's Extension Manager: the page in a tab of the browser
    /// window in use.
    var onOpenURL: (String) -> Void = { _ in }
    /// Profiles ▸ Languages…: Chromium's page for that profile (nil: Default), in a tab of one of
    /// its spaces.
    var onOpenProfilePage: (String, UUID?) -> Void = { _, _ in }

    init(store: SidebarStore) throws {
        self.store = store
        guard let presenter = try OverlappedPresenter.create() else { throw FloatingWindowError.noPresenter }
        presenter.isResizable = false
        presenter.isMaximizable = false
        presenter.isMinimizable = false
        guard let window = try AppWindow.create(presenter) else { throw FloatingWindowError.noWindow }
        appWindow = window
        appWindow.title = "Settings"
        palette.style(appWindow.titleBar)
        WindowIcon.apply(to: UInt(appWindow.id.value))
        try xaml.initialize(appWindow.id)
        airTrafficControl = AirTrafficControlSheet(store: store, palette: palette)
        keepActiveSites = KeepActiveSitesSheet(store: store, palette: palette)
        xaml.content = makeLayout()
        appWindow.closing.addHandler { [weak self] _, args in
            args?.cancel = true
            self?.hide()
        }
        // An install, switch or removal elsewhere while the Extensions pane shows: its rows follow.
        ExtensionList.shared.onChange.append { [weak self] in
            guard let self, self.shownPane == .extensions else { return }
            self.syncPane()
        }
        refresh()
    }

    /// Shows the window in front, centred on `owner` the first time.
    func show(over owner: HostWindow) {
        if !appWindow.isVisible {
            place(over: owner)
            nav.isOpen = true
            // What Windows changed while it was closed (Task Manager's startup apps).
            syncPane()
        }
        try? appWindow.show(true)
        if let bridge = xaml.siteBridge, let island = HWND(bitPattern: UInt(bridge.windowId.value)) {
            _ = SetFocus(island)
        }
    }

    /// Shows the window on `pane` (the command bar notice's Search Settings… opens Profiles, as on the Mac).
    func show(over owner: HostWindow, pane: DiaSettingsPane) {
        show(over: owner)
        endSearch()
        nav.show(pane)
    }

    func hide() {
        endSearch()
        airTrafficControl.hide()
        keepActiveSites.hide()
        nav.isOpen = false
        try? appWindow.hide()
    }

    // MARK: Layout

    private var scale: Double {
        guard let window = HWND(bitPattern: UInt(appWindow.id.value)) else { return 1 }
        let dpi = GetDpiForWindow(window)
        return dpi > 0 ? Double(dpi) / 96 : 1
    }

    private func place(over owner: HostWindow) {
        let scale = self.scale
        let size = DiaSettingsMetrics.windowSize
        try? appWindow.resizeClient(SizeInt32(width: Int32((Double(size.width) * scale).rounded()),
                                              height: Int32((Double(size.height) * scale).rounded())))
        let client = appWindow.clientSize
        try? xaml.siteBridge?.moveAndResize(RectInt32(x: 0, y: 0, width: client.width, height: client.height))
        let ownerAt = owner.appWindow.position, ownerSize = owner.appWindow.size, outer = appWindow.size
        try? appWindow.move(PointInt32(x: ownerAt.x + (ownerSize.width - outer.width) / 2,
                                       y: ownerAt.y + (ownerSize.height - outer.height) / 2))
    }

    private func makeLayout() -> UIElement {
        let root = Grid()
        root.requestedTheme = palette.isDark ? .dark : .light
        root.background = palette.window
        root.columnDefinitions.append(UI.column(UI.pixels(Double(DiaSettingsMetrics.sidebarWidth))))
        root.columnDefinitions.append(UI.column(UI.pixels(1)))
        root.columnDefinitions.append(UI.column(UI.star))

        sidebarRows.orientation = .vertical
        sidebarRows.spacing = 0
        sidebarRows.padding = Thickness(left: 8, top: 10, right: 8, bottom: 8)
        sidebarRows.background = palette.sidebar
        root.children.append(sidebarRows)

        let divider = Border()
        divider.background = palette.hairline
        root.children.append(divider)
        try? Grid.setColumn(divider, 1)

        let main = Grid()
        main.rowDefinitions.append(UI.row(UI.pixels(Double(DiaSettingsMetrics.toolbarHeight))))
        main.rowDefinitions.append(UI.row(UI.star))
        let toolbar = makeToolbar()
        main.children.append(toolbar)
        scroll.horizontalScrollBarVisibility = .disabled
        scroll.verticalScrollBarVisibility = .auto
        main.children.append(scroll)
        try? Grid.setRow(scroll, 1)
        root.children.append(main)
        try? Grid.setColumn(main, 2)

        root.children.append(airTrafficControl.root)
        try? Grid.setColumnSpan(airTrafficControl.root, 3)
        root.children.append(keepActiveSites.root)
        try? Grid.setColumnSpan(keepActiveSites.root, 3)
        // Local to this Settings island: the browser's Ctrl+F still opens Find in Page.
        root.previewKeyDown.addHandler { [weak self] _, args in
            guard let self, let args, !args.handled,
                  !self.airTrafficControl.isShown, !self.keepActiveSites.isShown,
                  Int32(truncatingIfNeeded: args.key.rawValue) == 0x46,
                  GetKeyState(0x11) < 0, GetKeyState(0x12) >= 0 else { return }
            args.handled = true
            self.beginSearch()
        }
        // Escape closes the sheet, wherever in it the keyboard is (a menu or a list that is open
        // takes its own Escape first).
        root.keyDown.addHandler { [weak self] _, args in
            guard let self, let args, !args.handled,
                  Int32(truncatingIfNeeded: args.key.rawValue) == 0x1B else { return }
            if self.airTrafficControl.isShown || self.keepActiveSites.isShown {
                args.handled = true
                self.airTrafficControl.hide()
                self.keepActiveSites.hide()
            } else if self.searching {
                args.handled = true
                self.endSearch()
                _ = try? self.searchButton.focus(.programmatic)
            }
        }
        return root
    }

    /// The pill 10 DIPs in from the split and the title 10 after it.
    private func makeToolbar() -> UIElement {
        let row = StackPanel()
        row.orientation = .horizontal
        row.spacing = 10
        row.padding = Thickness(left: 10, top: 0, right: 10, bottom: 0)
        row.verticalAlignment = .center

        // A Border draws the capsule (a Grid's corner radius left its fill square, seen on a PC).
        let capsule = Border()
        let pill = Grid()
        let half = Double(DiaSettingsMetrics.navPillSize.width) / 2, height = Double(DiaSettingsMetrics.navPillSize.height)
        let r = height / 2
        capsule.width = Double(DiaSettingsMetrics.navPillSize.width)
        capsule.height = height
        capsule.cornerRadius = CornerRadius(topLeft: r, topRight: r, bottomRight: r, bottomLeft: r)
        capsule.background = palette.pill
        capsule.child = pill
        pill.columnDefinitions.append(UI.column(UI.star))
        pill.columnDefinitions.append(UI.column(UI.star))
        for (arrow, glyph) in [(backArrow, "\u{E76B}"), (forwardArrow, "\u{E76C}")] {
            arrow.glyph = glyph
            arrow.fontSize = 13
            arrow.foreground = palette.text
        }
        backButton = UI.button(backArrow, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in self?.nav.goBack() }
        forwardButton = UI.button(forwardArrow, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
            self?.nav.goForward()
        }
        for (i, button) in [backButton!, forwardButton!].enumerated() {
            button.width = half
            button.height = height
            // Rounded on the capsule's side only, so a hover fills its half.
            button.cornerRadius = i == 0 ? CornerRadius(topLeft: r, topRight: 0, bottomRight: 0, bottomLeft: r)
                : CornerRadius(topLeft: 0, topRight: r, bottomRight: r, bottomLeft: 0)
            try? ToolTipService.setToolTip(button, i == 0 ? "Back" : "Forward")
            pill.children.append(button)
            try? Grid.setColumn(button, Int32(i))
        }
        row.children.append(capsule)

        titleText.fontWeight = UWP.FontWeight(weight: 700)
        titleText.foreground = palette.text
        titleText.verticalAlignment = .center
        row.children.append(titleText)
        paneToolbar = row

        let toolbar = Grid()
        toolbar.columnDefinitions.append(UI.column(UI.star))
        toolbar.columnDefinitions.append(UI.column(UI.auto))
        toolbar.children.append(row)
        searchField.placeholderText = "Search every setting"
        searchField.isSpellCheckEnabled = false
        searchField.verticalAlignment = .center
        searchField.margin = Thickness(left: 10, top: 0, right: 8, bottom: 0)
        searchField.visibility = .collapsed
        try? AutomationProperties.setName(searchField, "Search Settings")
        searchField.textChanged.addHandler { [weak self] _, _ in
            guard let self, self.searching else { return }
            self.searchSelection = 0
            self.renderSearchResults()
            _ = try? self.scroll.changeView(nil, 0, nil, true)
        }
        searchField.previewKeyDown.addHandler { [weak self] _, args in
            guard let self, let args, !args.handled else { return }
            switch Int32(truncatingIfNeeded: args.key.rawValue) {
            case 0x26, 0x28:
                args.handled = true
                let by = Int32(truncatingIfNeeded: args.key.rawValue) == 0x28 ? 1 : -1
                guard let selection = WindowsSettingsSearch.selection(afterMoving: by, from: self.searchSelection,
                                                                       count: self.searchResults.count) else { return }
                self.searchSelection = selection
                self.renderSearchResults()
                try? self.scroll.updateLayout()
                try? self.searchRows[selection].startBringIntoView()
            case 0x0D:
                args.handled = true
                if self.searchResults.indices.contains(self.searchSelection) {
                    self.revealSearchResult(self.searchResults[self.searchSelection])
                }
            default: break
            }
        }
        toolbar.children.append(searchField)
        searchGlyph.glyph = "\u{E721}"
        searchGlyph.fontSize = 15
        searchGlyph.foreground = palette.text
        searchButton = UI.button(searchGlyph) { [weak self] in
            guard let self else { return }
            if self.searching { self.endSearch() } else { self.beginSearch() }
        }
        searchButton.margin = Thickness(left: 0, top: 0, right: 10, bottom: 0)
        searchButton.verticalAlignment = .center
        try? ToolTipService.setToolTip(searchButton, "Search Settings (Ctrl+F)")
        try? AutomationProperties.setName(searchButton, "Search Settings")
        toolbar.children.append(searchButton)
        try? Grid.setColumn(searchButton, 1)
        return toolbar
    }

    // MARK: Settings search

    private func beginSearch() {
        if !searching {
            searching = true
            paneToolbar?.visibility = .collapsed
            searchField.visibility = .visible
            searchGlyph.glyph = "\u{E711}"
            try? AutomationProperties.setName(searchButton, "Close Settings search")
            try? ToolTipService.setToolTip(searchButton, "Close Settings search (Esc)")
            renderSearchResults()
            _ = try? scroll.changeView(nil, 0, nil, true)
        }
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [weak self] in
            guard let self, self.searching else { return }
            _ = try? self.searchField.focus(.programmatic)
            try? self.searchField.selectAll()
        }
    }

    private func endSearch() {
        guard searching else { return }
        searching = false
        searchField.visibility = .collapsed
        paneToolbar?.visibility = .visible
        searchGlyph.glyph = "\u{E721}"
        try? AutomationProperties.setName(searchButton, "Search Settings")
        try? ToolTipService.setToolTip(searchButton, "Search Settings (Ctrl+F)")
        searchField.text = ""
        searchRows = []
        searchResults = []
        showPane(nav.pane)
        queueRefresh()
    }

    private func renderSearchResults() {
        searchResults = WindowsSettingsSearch.results(for: searchField.text, unavailable: unavailableSearchTargets)
        let stack = StackPanel()
        stack.spacing = 2
        stack.margin = Thickness(left: 14, top: 16, right: 14, bottom: 20)
        searchRows = []
        if searchResults.isEmpty {
            let blank = searchField.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let text = blank ? "Type what you’re looking for: a setting, a switch or a pane."
                : "No settings match “\(searchField.text)”."
            let hint = UI.text(text, color: palette.secondaryText, trimmed: false)
            hint.textWrapping = .wrap
            stack.children.append(hint)
        }
        for (index, result) in searchResults.enumerated() {
            let words = StackPanel()
            words.spacing = 2
            let title = UI.text(result.entry.title, color: palette.text, trimmed: false)
            title.textWrapping = .wrap
            words.children.append(title)
            words.children.append(UI.text(result.destination.pane.title, size: 11, color: palette.secondaryText))
            if !result.entry.detail.isEmpty {
                let detail = UI.text(result.entry.detail, size: 11, color: palette.secondaryText, trimmed: false)
                detail.textWrapping = .wrap
                words.children.append(detail)
            }
            let button = UI.button(words, fill: index == searchSelection ? palette.pill : UI.clear) { [weak self] in
                self?.revealSearchResult(result)
            }
            button.horizontalAlignment = .stretch
            button.horizontalContentAlignment = .left
            try? AutomationProperties.setName(button, "\(result.entry.title), \(result.destination.pane.title)")
            stack.children.append(button)
            searchRows.append(button)
        }
        scroll.content = stack
    }

    private func revealSearchResult(_ result: WindowsSettingsSearch.Result) {
        nav.show(result.destination.pane)
        endSearch()
        guard let destination = WindowsSettingsSearch.destination(for: result.entry, availableTargets: palette.searchTargets.names) else {
            // A conditional row vanished between searching and picking it. Remove it from subsequent
            // results rather than treating an unrelated pane or its first row as a successful reveal.
            unavailableSearchTargets.insert(result.destination)
            beginSearch()
            searchField.text = result.entry.title
            return
        }
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [weak self] in
            guard let self, !self.searching, self.shownPane == destination.pane else { return }
            try? self.scroll.updateLayout()
            self.palette.searchTargets.reveal(destination.target)
        }
    }

    // MARK: Navigation → window

    /// Draws the sidebar's selection, the pill and the pane, then waits for the next change to
    /// anything they read (the pane, the settings).
    private func refresh() {
        refreshQueued = false
        withObservationTracking {
            let pane = nav.pane
            buildSidebar(selected: pane)
            titleText.text = pane.title
            // Not disabled: a disabled Button draws WinUI's grey disabled fill over the capsule.
            // Going back or forward with no history does nothing anyway; the arrow dims.
            backArrow.opacity = nav.back.isEmpty ? 0.3 : 0.75
            forwardArrow.opacity = nav.forward.isEmpty ? 0.3 : 0.75
            if !searching {
                if pane != shownPane { showPane(pane) }
                syncPane()
            }
        } onChange: { [weak self] in
            onMain { self?.queueRefresh() }
        }
    }

    private func queueRefresh() {
        guard !refreshQueued else { return }
        refreshQueued = true
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [weak self] in self?.refresh() }
    }

    /// Dia's source list: 28 DIP rows, the glyph 20 DIPs in, the label at 49. The selected row
    /// is accent-filled with white text.
    private func buildSidebar(selected: DiaSettingsPane) {
        sidebarRows.children.clear()
        for pane in DiaSettingsPane.windowsPanes {
            let isSelected = pane == selected
            let ink = isSelected ? palette.onAccent : palette.text
            let icon = FontIcon()
            icon.glyph = Self.glyph(pane)
            icon.fontSize = 14
            icon.foreground = ink
            icon.width = 20
            let label = UI.text(pane.title, color: ink)
            label.margin = Thickness(left: 9, top: 0, right: 0, bottom: 0)
            label.verticalAlignment = .center
            let content = StackPanel()
            content.orientation = .horizontal
            content.children.append(icon)
            content.children.append(label)
            let row = UI.button(content, fill: isSelected ? palette.accent : nil,
                                padding: Thickness(left: 12, top: 0, right: 8, bottom: 0)) { [weak self] in
                self?.endSearch()
                self?.nav.show(pane)
            }
            row.height = 28
            row.horizontalAlignment = .stretch
            row.horizontalContentAlignment = .left
            sidebarRows.children.append(row)
        }
    }

    private func showPane(_ pane: DiaSettingsPane) {
        palette.searchTargets.clear()
        shownPane = pane
        let built: SettingsPaneContent
        switch pane {
        case .tabs:
            built = SettingsPanes.tabs(store: store, palette: palette) { [weak self] button in self?.keepActiveSites.show(from: button) }
        case .links:
            built = SettingsPanes.links(store: store, palette: palette) { [weak self] button in self?.airTrafficControl.show(from: button) }
        case .privacy:
            built = SettingsPanes.privacy(store: store, palette: palette, owner: { [weak self] in
                self.map { UInt($0.appWindow.id.value) } ?? 0
            }) { [weak self] url in self?.onOpenURL(url) }
        case .profiles:
            built = SettingsPanes.profiles(store: store, palette: palette, owner: { [weak self] in
                self.map { UInt($0.appWindow.id.value) } ?? 0
            }, openProfilePage: { [weak self] url, profile in self?.onOpenProfilePage(url, profile) },
            presentDialog: { [weak self] dialog, done in
                guard let self else { return done(nil) }
                dialog.present(over: self.appWindow, completion: done)
            }) { [weak self] in self?.onNewProfile() }
        case .extensions:
            built = SettingsPanes.extensions(store: store, palette: palette, owner: { [weak self] in
                self.map { UInt($0.appWindow.id.value) } ?? 0
            }) { [weak self] url in self?.onOpenURL(url) }
        case .advanced: built = SettingsPanes.advanced(store: store, palette: palette)
        case .shortcuts:
            let view = ShortcutsPaneView(bindings: WinKeyBindings.shared, palette: palette)
            built = SettingsPaneContent(element: view.root) { view.render() }
        default:
            built = SettingsPanes.general(store: store, palette: palette, owner: { [weak self] in
                self.map { UInt($0.appWindow.id.value) } ?? 0
            }, importData: { [weak self] in self?.onImport() }, exportSpaces: { [weak self] in
                guard let self else { return }
                SettingsPanes.exportSpaces(store: self.store, owner: UInt(self.appWindow.id.value))
            })
        }
        scroll.content = built.element
        syncPane = built.sync
        _ = try? scroll.changeView(nil, 0, nil, true)
    }

    /// The Mac's SF Symbols for the panes (DiaSettingsPane.symbol) as Segoe Fluent Icons glyphs.
    private static func glyph(_ pane: DiaSettingsPane) -> String {
        switch pane {
        case .general: return "\u{E713}"  // Settings
        case .tabs: return "\u{E8A9}"  // ViewAll
        case .links: return "\u{E71B}"  // Link
        case .plugins: return "\u{EA86}"  // Puzzle
        case .max: return "\u{E945}"  // LightningBolt (the Mac: Apple Intelligence)
        case .privacy: return "\u{E72E}"  // Lock
        case .profiles: return "\u{E77B}"  // Contact
        case .extensions: return "\u{EA86}"  // Puzzle
        case .shortcuts: return "\u{E765}"  // Keyboard
        case .performance: return "\u{EC4A}"  // SpeedHigh
        case .advanced: return "\u{E90F}"  // Repair
        }
    }
}

/// The window's colours, after Windows' own Settings app in the system's light or dark mode,
/// with the system accent for the selected pane.
@MainActor
struct SettingsPalette {
    let searchTargets = SettingsSearchTargets()
    let isDark: Bool
    let window: Brush
    let sidebar: Brush
    let card: Brush
    let hairline: Brush
    let pill: Brush
    let text: Brush
    let secondaryText: Brush
    let error: Brush
    let accent: Brush
    let onAccent: Brush
    private let windowColor: UWP.Color
    private let textColor: UWP.Color

    init(isDark: Bool = WinAppearance.isDark) {
        self.isDark = isDark
        let a = WinAppearance.accent
        accent = UI.brush(a.r, a.g, a.b)
        onAccent = UI.brush(255, 255, 255)
        if isDark {
            windowColor = UWP.Color(a: 255, r: 32, g: 32, b: 32)
            textColor = UWP.Color(a: 255, r: 255, g: 255, b: 255)
            sidebar = UI.brush(28, 28, 28)
            card = UI.brush(255, 255, 255, alpha: 18)
            hairline = UI.brush(255, 255, 255, alpha: 26)
            pill = UI.brush(0, 0, 0, alpha: 64)
            secondaryText = UI.brush(255, 255, 255, alpha: 150)
            error = UI.brush(255, 153, 164)
        } else {
            windowColor = UWP.Color(a: 255, r: 243, g: 243, b: 243)
            textColor = UWP.Color(a: 255, r: 26, g: 26, b: 26)
            sidebar = UI.brush(235, 235, 235)
            card = UI.brush(255, 255, 255, alpha: 180)
            hairline = UI.brush(0, 0, 0, alpha: 20)
            pill = UI.brush(0, 0, 0, alpha: 15)
            secondaryText = UI.brush(26, 26, 26, alpha: 150)
            error = UI.brush(196, 43, 28)
        }
        window = SolidColorBrush(windowColor)
        text = SolidColorBrush(textColor)
    }

    /// The title bar in the window's colours, so a dark window has a dark one.
    func style(_ bar: AppWindowTitleBar?) {
        guard let bar else { return }
        bar.backgroundColor = windowColor
        bar.inactiveBackgroundColor = windowColor
        bar.buttonBackgroundColor = windowColor
        bar.buttonInactiveBackgroundColor = windowColor
        bar.foregroundColor = textColor
        bar.buttonForegroundColor = textColor
    }
}
