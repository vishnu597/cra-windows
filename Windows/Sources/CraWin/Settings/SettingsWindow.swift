import CraCore
import Foundation
import Observation
import UWP
import WinAppSDK
import WinSDK
import WindowsFoundation
import WinUI

/// Dia's Settings window (SettingsWindowController on the Mac): starts at 778×509 DIPs, with a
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
    private var shownPane: DiaSettingsPane?
    /// The shown pane's content, back in the scroll once the search is cleared.
    private var paneElement: UIElement?
    /// Settings search (Discussion #1089): what each pane named the last time it was built, the
    /// field and what it found, the result the arrows have selected, and the pick to scroll to once
    /// its pane is built.
    private var index: [DiaSettingsPane: [SettingsIndexRecorder.Found]] = [:]
    private let searchField = TextBox()
    private var searchQuery = ""
    private var searchResults: [WindowsSettingsEntry] = []
    private var searchSelection = 0
    private var pendingReveal: WindowsSettingsEntry?
    /// Puts a picked row's fill back after it lights.
    private var flashTimer: WinAppSDK.DispatcherQueueTimer?
    /// The wait for a revealed row's pane to be measured (scrollTo).
    private var revealTimer: WinAppSDK.DispatcherQueueTimer?
    /// Puts the shown pane's controls in step with the settings (changed elsewhere, or by them).
    private var syncPane: () -> Void = {}
    private var refreshQueued = false
    private var staging: SettingsCardStaging?
    private var stagingTimer: WinAppSDK.DispatcherQueueTimer?
    /// Settings ▸ Tabs ▸ Air Traffic Control…, over the whole window.
    private var airTrafficControl: AirTrafficControlSheet!
    /// Settings ▸ Tabs ▸ Memory ▸ Always keep these sites active ▸ Sites…, over the whole window.
    private var keepActiveSites: KeepActiveSitesSheet!
    /// Settings ▸ Tabs ▸ Pages ▸ Sites Kept Light… (#1452), the same sheet on Dark websites' list.
    private var keptLightSites: KeepActiveSitesSheet!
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
    /// Tabs ▸ Containers ▸ Clear Data… (#1535): Chrome's Delete browsing data in a tab in that container.
    var onClearContainerData: (UUID) -> Void = { _ in }

    init(store: SidebarStore) throws {
        self.store = store
        guard let presenter = try OverlappedPresenter.create() else { throw FloatingWindowError.noPresenter }
        presenter.isResizable = true
        presenter.isMaximizable = false
        presenter.isMinimizable = false
        guard let window = try AppWindow.create(presenter) else { throw FloatingWindowError.noWindow }
        appWindow = window
        appWindow.title = L10n.tr("Settings")
        palette.style(appWindow.titleBar)
        WindowIcon.apply(to: UInt(appWindow.id.value))
        try xaml.initialize(appWindow.id)
        airTrafficControl = AirTrafficControlSheet(store: store, palette: palette)
        keepActiveSites = KeepActiveSitesSheet(store: store, palette: palette)
        keptLightSites = KeepActiveSitesSheet(store: store, palette: palette, list: \.lightWebsiteList, copy: .keptLight)
        xaml.content = makeLayout()
        appWindow.changed.addHandler { [weak self] _, args in
            if args?.didSizeChange == true { self?.resizeContent() }
        }
        appWindow.closing.addHandler { [weak self] _, args in
            args?.cancel = true
            self?.hide()
        }
        // An install, switch or removal elsewhere while the Extensions pane shows: its rows follow.
        ExtensionList.shared.onChange.append { [weak self] in
            guard let self, self.shownPane == .extensions || self.shownPane == .profiles else { return }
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
        nav.show(pane)
    }

    func showFilters() {
        pick(WindowsSettingsEntry(pane: .privacy, section: "", title: "My filters", detail: ""))
    }

    func hide() {
        if appWindow.isVisible {
            previousFrame = frame
            previousScale = scale
        }
        airTrafficControl.hide()
        keepActiveSites.hide()
        keptLightSites.hide()
        nav.isOpen = false
        try? appWindow.hide()
    }

    // MARK: Layout

    private var scale: Double {
        guard let window = HWND(bitPattern: UInt(appWindow.id.value)) else { return 1 }
        let dpi = GetDpiForWindow(window)
        return dpi > 0 ? Double(dpi) / 96 : 1
    }

    private var previousFrame: CGRect?
    private var previousScale = 1.0
    private var placing = false

    private var frame: CGRect {
        let p = appWindow.position, s = appWindow.size
        return CGRect(x: Double(p.x), y: Double(p.y), width: Double(s.width), height: Double(s.height))
    }

    /// The minimum client plus the current non-client margins in physical pixels.
    private func openingSize(at dpiScale: Double) -> CGSize {
        let outer = appWindow.size, client = appWindow.clientSize
        let size = DiaSettingsMetrics.windowSize
        let ratio = dpiScale / scale
        return CGSize(width: (Double(size.width) * dpiScale + Double(outer.width - client.width) * ratio).rounded(),
                      height: (Double(size.height) * dpiScale + Double(outer.height - client.height) * ratio).rounded())
    }

    private func place(over owner: HostWindow) {
        placing = true
        let at = owner.frame
        let parent = CGRect(x: at.x, y: at.y, width: at.width, height: at.height)
        let work = owner.workArea.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ?? parent
        let next = SettingsWindowFrame.windows(owner: parent, work: work, opening: openingSize(at: owner.scale),
                                               scale: owner.scale, last: previousFrame, oldScale: previousScale)
        try? appWindow.moveAndResize(RectInt32(x: Int32(next.minX), y: Int32(next.minY),
                                              width: Int32(next.width), height: Int32(next.height)))
        placing = false
        resizeContent()
    }

    private func resizeContent() {
        guard !placing else { return }
        placing = true
        defer { placing = false }
        let current = frame
        let work = HostWindow.workArea(atX: Int(current.midX), y: Int(current.midY))
        let minimum = openingSize(at: scale)
        let width = min(minimum.width, work?.width ?? minimum.width)
        let height = min(minimum.height, work?.height ?? minimum.height)
        if current.width < width || current.height < height {
            try? appWindow.resize(SizeInt32(width: Int32(max(width, current.width)),
                                            height: Int32(max(height, current.height))))
        }
        let client = appWindow.clientSize
        try? xaml.siteBridge?.moveAndResize(RectInt32(x: 0, y: 0, width: client.width, height: client.height))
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
        sidebarRows.padding = Thickness(left: 8, top: 6, right: 8, bottom: 8)
        let sidebarColumn = StackPanel()
        sidebarColumn.orientation = .vertical
        sidebarColumn.background = palette.sidebar
        sidebarColumn.children.append(makeSearchField())
        sidebarColumn.children.append(sidebarRows)
        root.children.append(sidebarColumn)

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
        root.children.append(keptLightSites.root)
        try? Grid.setColumnSpan(keptLightSites.root, 3)
        // Escape closes the sheet, wherever in it the keyboard is (a menu or a list that is open
        // takes its own Escape first).
        root.keyDown.addHandler { [weak self] _, args in
            guard let self, let args, !args.handled else { return }
            let key = Int32(truncatingIfNeeded: args.key.rawValue)
            guard self.airTrafficControl.isShown || self.keepActiveSites.isShown || self.keptLightSites.isShown else {
                // Use the active layout's slash. Text fields and the key recorder
                // get first refusal, and AltGr never becomes a navigation key.
                let slash = Int32(VkKeyScanW(0x2F))
                guard !(args.originalSource is TextBox), GetKeyState(0x11) >= 0, GetKeyState(0x12) >= 0,
                      (key == 0x6F || (slash >= 0 && slash & 0x600 == 0 && key == (slash & 0xFF)
                        && (GetKeyState(0x10) < 0) == (slash & 0x100 != 0))) else { return }
                args.handled = true
                _ = try? self.searchField.focus(.programmatic)
                try? self.searchField.selectAll()
                return
            }
            guard key == 0x1B else { return }
            args.handled = true
            if self.airTrafficControl.cancelDrag() { return }
            self.airTrafficControl.hide()
            self.keepActiveSites.hide()
            self.keptLightSites.hide()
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
        return row
    }

    // MARK: Navigation → window

    /// Draws the sidebar's selection, the pill and the pane, then waits for the next change to
    /// anything they read (the pane, the settings).
    private func refresh() {
        refreshQueued = false
        withObservationTracking {
            let pane = nav.pane
            buildSidebar(selected: pane)
            titleText.text = L10n.lookup(pane.title)
            // Not disabled: a disabled Button draws WinUI's grey disabled fill over the capsule.
            // Going back or forward with no history does nothing anyway; the arrow dims.
            backArrow.opacity = nav.back.isEmpty ? 0.3 : 0.75
            forwardArrow.opacity = nav.forward.isEmpty ? 0.3 : 0.75
            if pane != shownPane { showPane(pane) }
            syncPane()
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
            let label = UI.text(L10n.lookup(pane.title), color: ink)
            label.margin = Thickness(left: 9, top: 0, right: 0, bottom: 0)
            label.verticalAlignment = .center
            let content = StackPanel()
            content.orientation = .horizontal
            content.children.append(icon)
            content.children.append(label)
            let row = UI.button(content, fill: isSelected ? palette.accent : nil,
                                padding: Thickness(left: 12, top: 0, right: 8, bottom: 0)) { [weak self] in self?.nav.show(pane) }
            row.height = 28
            row.horizontalAlignment = .stretch
            row.horizontalContentAlignment = .left
            sidebarRows.children.append(row)
        }
    }

    private func showPane(_ pane: DiaSettingsPane) {
        shownPane = pane
        try? stagingTimer?.stop()
        stagingTimer = nil
        let visible = scroll.actualHeight > 0 ? scroll.actualHeight : Double(DiaSettingsMetrics.windowSize.height)
        let stage = SettingsCardStaging(visible: visible)
        let (built, found) = SettingsIndexRecorder.record(pane, staging: stage) { makePane(pane) }
        staging = stage
        index[pane] = found
        paneElement = built.element
        if searchQuery.isEmpty { scroll.content = built.element }
        syncPane = built.sync
        _ = try? scroll.changeView(nil, 0, nil, true)
        revealPending()
        guard !stage.done else { return }
        guard let timer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer() else {
            stage.advance(finish: true)
            return
        }
        timer.interval = TimeSpan(duration: 160_000)
        timer.isRepeating = true
        timer.tick.addHandler { [weak self, weak stage] _, _ in
            guard let self, let stage, self.staging === stage else { return }
            stage.advance()
            if stage.done {
                try? self.stagingTimer?.stop()
                self.stagingTimer = nil
            }
        }
        stagingTimer = timer
        do { try timer.start() } catch {
            stagingTimer = nil
            stage.advance(finish: true)
        }
    }

    /// The pane's content, built afresh.
    private func makePane(_ pane: DiaSettingsPane) -> SettingsPaneContent {
        let built: SettingsPaneContent
        switch pane {
        case .tabs:
            built = SettingsPanes.tabs(store: store, palette: palette,
                                       keepActiveSites: { [weak self] button in self?.keepActiveSites.show(from: button) },
                                       keptLightSites: { [weak self] button in self?.keptLightSites.show(from: button) },
                                       clearContainerData: { [weak self] id in self?.onClearContainerData(id) })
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
            }, presentDialog: { [weak self] dialog, done in
                guard let self else { return done(nil) }
                dialog.present(over: self.appWindow, completion: done)
            }) { [weak self] url in self?.onOpenURL(url) }
        case .advanced:
            built = SettingsPanes.advanced(store: store, palette: palette, owner: { [weak self] in
                self.map { UInt($0.appWindow.id.value) } ?? 0
            })
        case .shortcuts:
            let view = ShortcutsPaneView(bindings: WinKeyBindings.shared, palette: palette, store: store)
            built = SettingsPaneContent(element: view.root) { view.render() }
        default:
            built = SettingsPanes.general(store: store, palette: palette, owner: { [weak self] in
                self.map { UInt($0.appWindow.id.value) } ?? 0
            }, importData: { [weak self] in self?.onImport() }, exportSpaces: { [weak self] in
                guard let self else { return }
                SettingsPanes.exportSpaces(store: self.store, owner: UInt(self.appWindow.id.value))
            })
        }
        return built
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

// MARK: Search

/// Settings search (Discussion #1089, the Mac's SettingsSearchResults): a field over the pane list;
/// what it finds takes the pane's place, each row its name and where it is. A click, or Return on the
/// row the arrows selected, opens its pane scrolled to the row and lights it.
extension SettingsWindow {
    fileprivate func makeSearchField() -> UIElement {
        searchField.placeholderText = L10n.tr("Search Settings…")
        searchField.margin = Thickness(left: 8, top: 10, right: 8, bottom: 0)
        try? AutomationProperties.setName(searchField, L10n.tr("Search Settings…"))
        searchField.textChanged.addHandler { [weak self] _, _ in self?.searchChanged() }
        searchField.keyDown.addHandler { [weak self] _, args in
            guard let self, let args, !self.searchQuery.isEmpty else { return }
            switch Int32(truncatingIfNeeded: args.key.rawValue) {
            case 0x28: self.moveSearchSelection(1)  // Down
            case 0x26: self.moveSearchSelection(-1)  // Up
            case 0x0D:  // Return
                guard self.searchResults.indices.contains(self.searchSelection) else { return }
                self.pick(self.searchResults[self.searchSelection])
            case 0x1B: self.searchField.text = ""  // Escape
            default: return
            }
            args.handled = true
        }
        return searchField
    }

    private func searchChanged() {
        let typed = searchField.text
        let query = typed.trimmingCharacters(in: .whitespaces).isEmpty ? "" : typed
        guard query != searchQuery else { return }
        searchQuery = query
        searchSelection = 0
        guard !query.isEmpty else {
            scroll.content = paneElement
            _ = try? scroll.changeView(nil, 0, nil, true)
            return
        }
        indexAllPanes()
        let entries = DiaSettingsPane.windowsPanes.flatMap { pane in
            [WindowsSettingsEntry(pane: pane, section: "", title: pane.title, detail: "")] + (index[pane] ?? []).map(\.entry)
        }
        searchResults = WindowsSettingsSearch.results(for: query, in: entries)
        showSearchResults()
    }

    /// What each pane names, read by building the ones not built yet once (their content is dropped).
    private func indexAllPanes() {
        for pane in DiaSettingsPane.windowsPanes where index[pane] == nil {
            // Its keys are listed in the pane itself, not as rows.
            guard pane != .shortcuts else { index[pane] = []; continue }
            let (_, found) = SettingsIndexRecorder.record(pane) { makePane(pane) }
            index[pane] = found
        }
    }

    private func moveSearchSelection(_ by: Int) {
        guard !searchResults.isEmpty else { return }
        searchSelection = min(max(0, searchSelection + by), searchResults.count - 1)
        showSearchResults()
    }

    private func showSearchResults() {
        let list = StackPanel()
        list.orientation = .vertical
        list.spacing = 2
        list.margin = Thickness(left: Double(DiaSettingsMetrics.paneInset) - 10, top: Double(DiaSettingsMetrics.paneTop),
                                right: Double(DiaSettingsMetrics.paneInset) - 10, bottom: 20)
        if searchResults.isEmpty {
            let hint = UI.text("No settings match “\(searchQuery)”.", size: 13, color: palette.secondaryText, trimmed: false)
            hint.horizontalAlignment = .center
            hint.margin = Thickness(left: 0, top: 40, right: 0, bottom: 0)
            list.children.append(hint)
        }
        for (i, entry) in searchResults.enumerated() {
            let words = StackPanel()
            words.orientation = .vertical
            words.spacing = 2
            words.children.append(UI.text(L10n.lookup(entry.title), size: 13, color: palette.text, trimmed: false))
            words.children.append(UI.text(entry.place, size: 11, color: palette.secondaryText, trimmed: false))
            if !entry.detail.isEmpty {
                let detail = UI.text(L10n.lookup(entry.detail), size: 11, color: palette.secondaryText, trimmed: false)
                detail.textWrapping = .wrap
                words.children.append(detail)
            }
            let row = UI.button(words, fill: i == searchSelection ? palette.pill : nil,
                                padding: Thickness(left: 10, top: 7, right: 10, bottom: 7)) { [weak self] in self?.pick(entry) }
            row.horizontalAlignment = .stretch
            row.horizontalContentAlignment = .left
            try? AutomationProperties.setName(row, "\(L10n.lookup(entry.title)), \(entry.place)")
            list.children.append(row)
        }
        scroll.content = list
        _ = try? scroll.changeView(nil, 0, nil, true)
    }

    /// Opens the result's pane scrolled to its row, the search cleared.
    private func pick(_ entry: WindowsSettingsEntry) {
        pendingReveal = entry
        searchField.text = ""
        searchQuery = ""
        scroll.content = paneElement
        if shownPane == entry.pane, nav.pane == entry.pane {
            revealPending()
        } else {
            nav.show(entry.pane)
        }
    }

    /// The picked row, once its pane is on screen: scrolled near the top and lit for a moment.
    fileprivate func revealPending() {
        guard let entry = pendingReveal, shownPane == entry.pane, let found = index[entry.pane] else { return }
        pendingReveal = nil
        staging?.advance(finish: true)
        let target = found.first { $0.entry.title == entry.title && $0.entry.section == entry.section }
            ?? found.first { $0.entry.title == entry.title }
        guard let element = target?.element else { return }
        scrollTo(element, tries: 5)
    }

    /// Waits for the pane's layout (a pane built this turn has no positions yet), then scrolls.
    private func scrollTo(_ element: FrameworkElement, tries: Int) {
        // Every 40 ms until the pane is measured in the scroller and the row can be reached: a pane built or put back
        // this turn has no positions yet (or its old ones), and scrolled then, the offset was cut to 0 and the pane
        // opened at its top (#215, PC test 18 Dec 2026). Dispatcher turns alone came before the layout.
        let retry: () -> Void = { [weak self] in
            guard let self, tries > 0,
                  let timer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer() else { return }
            try? self.revealTimer?.stop()
            timer.interval = TimeSpan(duration: 400_000)
            timer.isRepeating = false
            timer.tick.addHandler { [weak self] _, _ in
                self?.revealTimer = nil
                self?.scrollTo(element, tries: tries - 1)
            }
            try? timer.start()
            self.revealTimer = timer
        }
        guard let pane = paneElement else { return }
        guard element.actualHeight > 0, let t = try? element.transformToVisual(pane),
              let o = try? t.transformPoint(WindowsFoundation.Point(x: 0, y: 0)) else { return retry() }
        let offset = max(0, Double(o.y) - 24)
        if offset > scroll.scrollableHeight + 1, tries > 0 { return retry() }
        _ = try? scroll.changeView(nil, offset, nil, false)
        if let field = element as? TextBox { _ = try? field.focus(.programmatic) }
        flash(element)
    }

    /// The Mac lights the row it scrolled to; here its fill shows the selection colour for 1.5 s.
    private func flash(_ element: FrameworkElement) {
        let lit = palette.pill
        let restore: () -> Void
        if let panel = element as? Panel {
            let old = panel.background
            panel.background = lit
            restore = { panel.background = old }
        } else if let control = element as? Control {
            let old = control.background
            control.background = lit
            restore = { control.background = old }
        } else {
            return
        }
        try? flashTimer?.stop()
        guard let timer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer() else { return restore() }
        timer.interval = TimeSpan(duration: 15 * 1_000_000)
        timer.isRepeating = false
        timer.tick.addHandler { _, _ in restore() }
        try? timer.start()
        flashTimer = timer
    }
}

/// The window's colours, after Windows' own Settings app in the system's light or dark mode,
/// with the system accent for the selected pane.
@MainActor
struct SettingsPalette {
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
