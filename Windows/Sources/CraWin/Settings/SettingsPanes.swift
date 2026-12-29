import CraCEFWin
import CraCore
import Foundation
import UWP
import WinAppSDK
import WinUI
import WindowsFoundation

/// A pane's XAML and how to put its controls in step with the settings again.
@MainActor
struct SettingsPaneContent {
    let element: UIElement
    let sync: () -> Void
}

/// The panes the Windows app has so far (DiaSettingsPane.windowsPanes), with the Mac's wording.
/// Rows wait for their feature.
@MainActor
enum SettingsPanes {
    // MARK: General

    /// Dia's card idiom (GeneralPane on the Mac): a "System" card with Cra's place in Windows.
    /// `importData` opens Import from Another Browser in the browser window in use (the Mac's
    /// Advanced ▸ Your data row; Windows' Advanced pane has only how Cra opens).
    static func general(store: SidebarStore, palette: SettingsPalette, owner: @escaping @MainActor () -> UInt = { 0 },
                        importData: @escaping @MainActor () -> Void,
                        exportSpaces: @escaping @MainActor () -> Void) -> SettingsPaneContent {
        let stack = StackPanel()
        stack.orientation = .vertical
        stack.margin = Thickness(left: Double(DiaSettingsMetrics.paneInset), top: Double(DiaSettingsMetrics.paneTop),
                                 right: Double(DiaSettingsMetrics.paneInset), bottom: 20)
        stack.children.append(header("System", palette: palette))

        let footnote = UI.text("", size: 11, color: palette.error, trimmed: false)
        footnote.textWrapping = .wrap
        footnote.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 6, right: 0, bottom: 0)
        footnote.visibility = .collapsed

        let toggle = ToggleSwitch()
        toggle.onContent = ""
        toggle.offContent = ""
        toggle.minWidth = 0
        toggle.isOn = LaunchAtLogin.isEnabled
        toggle.toggled.addHandler { [weak toggle] _, _ in
            guard let toggle else { return }
            let want = toggle.isOn
            guard want != LaunchAtLogin.isEnabled else { return }
            let error = LaunchAtLogin.set(want)
            footnote.text = error ?? ""
            footnote.visibility = error == nil ? .collapsed : .visible
            // Back to what Windows has (toggled again, which then finds nothing to do).
            if error != nil { toggle.isOn = LaunchAtLogin.isEnabled }
        }
        try? AutomationProperties.setName(toggle, L10n.tr("Open Cra at login"))

        // "Default browser": Cra with a check, or the browser links open in now and the button.
        let isCra = StackPanel()
        isCra.orientation = .horizontal
        isCra.spacing = 6
        let check = FontIcon()
        check.glyph = "\u{E930}"
        check.fontSize = 14
        check.foreground = palette.secondaryText
        check.verticalAlignment = .center
        isCra.children.append(check)
        isCra.children.append(UI.text("Cra", color: palette.secondaryText))
        let current = UI.text("", color: palette.secondaryText)
        current.verticalAlignment = .center
        let hint = note("Cra works best as your default browser.", palette: palette)
        hint.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 6, right: 0, bottom: 0)
        var setDefaultButton: Button?
        func syncBrowser() -> Bool {
            let isDefault = DefaultBrowser.isDefault
            isCra.visibility = isDefault ? .visible : .collapsed
            setDefaultButton?.visibility = isDefault ? .collapsed : .visible
            current.text = isDefault ? "" : DefaultBrowser.currentName ?? ""
            current.visibility = current.text.isEmpty ? .collapsed : .visible
            hint.visibility = isDefault ? .collapsed : .visible
            return isDefault
        }
        // Windows asks in its own Settings app: the row follows its answer for two minutes.
        let clock = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()).map { WinScheduler(queue: $0) }
        var watch: ScheduledWork?
        let setDefault = UI.button(L10n.tr("Set Cra as Default")) {
            guard DefaultBrowser.makeDefault() else {
                footnote.text = "Cra could not be registered as a browser."
                footnote.visibility = .visible
                return
            }
            footnote.visibility = .collapsed
            watch?.cancel()
            var ticks = 0
            watch = clock?.every(2) {
                ticks += 1
                if syncBrowser() || ticks >= 60 { watch?.cancel() }
            }
        }
        let browser = StackPanel()
        browser.orientation = .horizontal
        browser.spacing = 10
        browser.children.append(isCra)
        browser.children.append(current)
        browser.children.append(setDefault)
        setDefaultButton = setDefault
        _ = syncBrowser()

        // The Mac's General ▸ Warn before quitting: on Windows, closing the last window quits.
        var syncs: [() -> Void] = []
        let warn = settingSwitch("Warn before quitting", detail: "Closing the last window asks “Quit Cra?” first.",
                                 \.warnBeforeQuitting, store: store, palette: palette, syncs: &syncs)
        stack.children.append(card([cardRow("Default browser", trailing: browser, palette: palette),
                                    cardRow("Open Cra at login", trailing: toggle, palette: palette), warn], palette: palette))
        stack.children.append(hint)
        stack.children.append(footnote)

        let languages = WinLanguages.choices
        let codes: [String?] = [nil] + languages.map { Optional($0.code) }
        stack.children.append(card([
            pickerRow("Language", detail: "Restart Cra to apply the change.", choices: codes, label: { code in
                languages.first { $0.code == code }?.name ?? L10n.tr("Automatic") + " (Windows)"
            }, get: { store.settings.language }, set: { store.settings.language = $0 },
            palette: palette, syncs: &syncs)
        ], palette: palette))

        // The Mac's General ▸ New tab opens (Victor, 4 Dec 2026, after Dia; CraCore HomePage): what Ctrl+T opens. Only
        // Home Page shows Cra's home page, in a window with no tab too; Command Bar is Arc throughout.
        let newTab = header("New tab opens", palette: palette)
        newTab.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 20, right: 0, bottom: 8)
        stack.children.append(newTab)
        stack.children.append(card([
            pickerRow("New tab opens",
                      detail: "With Home Page, a window or space with no tab shows the home page too: a search that works as the command bar does. "
                          + "Right-click the page to add your own sites under it. With Command Bar, a window with no tab stays empty, as in Arc.",
                      choices: NewTabOpens.allCases, label: {
                          switch $0 {
                          case .commandBar: "Command Bar"
                          case .homePage: "Home Page"
                          case .webPage: "Web Page"
                          }
                      },
                      get: { store.settings.newTabOpens }, set: { store.settings.newTabOpens = $0 },
                      palette: palette, syncs: &syncs),
        ], palette: palette))

        // Web Page (#2008): the address Ctrl+T's tab loads; empty is Chrome's new tab page, which an extension can replace.
        let address = TextBox()
        address.width = 200
        address.placeholderText = NewTabPage.chromeNewTab
        address.text = store.settings.newTabPageAddress
        try? AutomationProperties.setName(address, L10n.tr("New tab web page"))
        address.textChanged.addHandler { [weak address] _, _ in
            guard let address, store.settings.newTabPageAddress != address.text else { return }
            store.settings.newTabPageAddress = address.text
        }
        let webPage = card([cardRow("Web page", detail: "Leave it empty for an extension’s new tab page.", trailing: address, palette: palette)],
                           palette: palette)
        webPage.margin = Thickness(left: 0, top: 8, right: 0, bottom: 0)
        // The sync holds the field: its handler's weak capture needs a Swift owner.
        let syncWebPage = {
            webPage.visibility = store.settings.newTabOpens == .webPage ? .visible : .collapsed
            if address.text != store.settings.newTabPageAddress { address.text = store.settings.newTabPageAddress }
        }
        syncWebPage()
        syncs.append(syncWebPage)
        stack.children.append(webPage)

        let data = header("Your data", palette: palette)
        data.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 20, right: 0, bottom: 8)
        stack.children.append(data)
        stack.children.append(card([
            cardRow("Import from another browser", trailing: UI.button(L10n.tr("Import…")) { importData() }, palette: palette),
            // The Mac's Advanced ▸ Your data row (SidebarExport).
            cardRow("Export spaces and pinned tabs",
                    detail: "Save every space’s favorites, pinned tabs and folders as a bookmarks file that Chrome, Edge, Firefox and other browsers can import.",
                    trailing: UI.button(L10n.tr("Export…")) { exportSpaces() }, palette: palette),
        ], palette: palette))

        // Arc's Icon tab (the Mac's IconPane, #372, #1399): a mark on a background, Arc's ready-made set and the
        // user's own (SettingsAppIcon.swift).
        let iconHeader = header("App icon", palette: palette)
        iconHeader.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 20, right: 0, bottom: 8)
        stack.children.append(iconHeader)
        stack.children.append(appIconCard(palette: palette, owner: owner, syncs: &syncs))
        let iconNote = note("Cra’s windows, their taskbar buttons and Alt+Tab show it at once. A taskbar pin and the Start menu keep Segments. "
                            + "Auto is Sand in Windows’ Light app mode and Midnight in Dark. "
                            + "For your own, pick any image: a photo or a logo on a background fills the rounded tile.",
                            palette: palette)
        iconNote.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 6, right: 0, bottom: 0)
        stack.children.append(iconNote)
        // Task Manager can turn it off while the window is open, Windows' Settings change the
        // default browser.
        return SettingsPaneContent(element: stack) {
            let on = LaunchAtLogin.isEnabled
            if toggle.isOn != on { toggle.isOn = on }
            _ = syncBrowser()
            syncs.forEach { $0() }
        }
    }

    // MARK: Privacy

    /// Dia's "Content blocking" card (PrivacyPane on the Mac), with the switches Windows has so
    /// far: the ad and tracker blocker and cookie banners. Fingerprinting, secure connections
    /// and the Data card wait for their features.
    /// `openURL` opens a page in the browser window in use (Clear browsing data's Chrome dialog).
    static func privacy(store: SidebarStore, palette: SettingsPalette, owner: @escaping @MainActor () -> UInt = { 0 },
                        openURL: @escaping @MainActor (String) -> Void) -> SettingsPaneContent {
        let stack = StackPanel()
        stack.orientation = .vertical
        stack.margin = Thickness(left: Double(DiaSettingsMetrics.paneInset), top: Double(DiaSettingsMetrics.paneTop),
                                 right: Double(DiaSettingsMetrics.paneInset), bottom: 20)
        stack.children.append(header("Content blocking", palette: palette))
        var syncs: [() -> Void] = []
        func switchRow(_ title: String, detail: String, _ key: WritableKeyPath<AppSettings, Bool>) -> Grid {
            settingSwitch(title, detail: detail, key, store: store, palette: palette, syncs: &syncs)
        }
        stack.children.append(card([
            switchRow("Block ads and trackers",
                      detail: "Turn off the built-in and Strict lists. Added lists and My filters have their own switches.",
                      \.blocksAdsAndTrackers),
            blockingPicker(store: store, palette: palette, syncs: &syncs),
            switchRow("My filters", detail: "Apply my own rules when pages load.", \.personalFiltersEnabled),
            personalFilters(store: store, palette: palette, syncs: &syncs),
            blockLists(store: store, palette: palette, owner: owner, syncs: &syncs),
            // Arc: Settings ▸ General "Block Cookie Banners", off by default.
            switchRow("Block cookie banners",
                      detail: "Cookie banners from the common consent tools are hidden. Pages load again with the change.",
                      \.blockCookieBanners),
        ], palette: palette))
        let connections = header("Connections", palette: palette)
        connections.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 20, right: 0, bottom: 8)
        stack.children.append(connections)
        // Secure DNS is Chromium's, in Local State: read again each time the pane shows.
        let dns = SecureDNSRows(palette: palette)
        syncs.append { dns.refresh() }
        stack.children.append(card([
            switchRow("Always use secure connections",
                      detail: "Pages load over HTTPS. Before opening a site that doesn’t support it, Cra warns you first.",
                      \.httpsOnly),
            dns.element,
        ], palette: palette))
        let data = header("Data", palette: palette)
        data.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 20, right: 0, bottom: 8)
        stack.children.append(data)
        stack.children.append(card([
            cardRow("Clear browsing data",
                    detail: "Delete history, cookies and cached files for the current space’s profile. History you delete also leaves the command bar.",
                    trailing: UI.button(L10n.tr("Clear…")) { openURL(BrowsingDataClear.pageURL) }, palette: palette),
        ], palette: palette))
        // The Site Control Center's switch and the onboarding change them too.
        return SettingsPaneContent(element: stack) { syncs.forEach { $0() } }
    }

    private static func blockingPicker(store: SidebarStore, palette: SettingsPalette, syncs: inout [() -> Void]) -> Grid {
        let box = ComboBox()
        box.items.append(L10n.lookup("Standard"))
        box.items.append(L10n.lookup("Strict"))
        box.minWidth = 120
        try? AutomationProperties.setName(box, L10n.tr("Blocking"))
        func sync() {
            box.isEnabled = store.settings.blocksAdsAndTrackers
            let index: Int32 = store.settings.adBlockingLevel == .strict ? 1 : 0
            if box.selectedIndex != index { box.selectedIndex = index }
        }
        sync()
        syncs.append(sync)
        box.selectionChanged.addHandler { [weak box] _, _ in
            guard let box, box.isEnabled, box.selectedIndex >= 0 else { return }
            let choice: AdBlockingLevel = box.selectedIndex == 1 ? .strict : .standard
            if store.settings.adBlockingLevel != choice { store.settings.adBlockingLevel = choice }
        }
        return cardRow("Blocking", detail: "Strict adds EasyList, EasyPrivacy and extra page rules. Some sites may need a site exception.",
                       trailing: box, palette: palette)
    }

    private static func personalFilters(store: SidebarStore, palette: SettingsPalette, syncs: inout [() -> Void]) -> UIElement {
        let panel = StackPanel()
        panel.spacing = 6
        let inset = Double(DiaSettingsMetrics.cardRowInset)
        panel.padding = Thickness(left: inset, top: 6, right: inset, bottom: 10)
        let field = TextBox()
        field.acceptsReturn = true
        field.isSpellCheckEnabled = false
        field.fontFamily = FontFamily("Cascadia Mono, Consolas")
        field.height = 112
        field.fontSize = 12
        field.placeholderText = "||ads.example^\nnews.example##.sponsor"
        var saved = store.settings.personalBlockFilters
        field.text = AdBlockFilters.draft(of: saved)
        try? AutomationProperties.setName(field, L10n.tr("My filters"))
        SettingsIndexRecorder.row("My filters", detail: "Edit Ad Block Filters", element: field)
        panel.children.append(field)
        let buttons = StackPanel()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.horizontalAlignment = .right
        let revert = UI.button(L10n.tr("Revert"), color: palette.text) { [weak field] in
            field?.text = AdBlockFilters.draft(of: store.settings.personalBlockFilters)
        }
        let save = UI.button(L10n.tr("Save"), color: palette.text) { [weak field] in
            guard let field else { return }
            store.settings.personalBlockFilters = AdBlockFilters.saved(from: field.text)
        }
        buttons.children.append(revert)
        buttons.children.append(save)
        panel.children.append(buttons)
        func sync() {
            let latest = store.settings.personalBlockFilters
            let edited = AdBlockFilters.isChanged(field.text, from: saved)
            saved = latest
            if !edited && AdBlockFilters.isChanged(field.text, from: latest) {
                field.text = AdBlockFilters.draft(of: latest)
            }
            let changed = AdBlockFilters.isChanged(field.text, from: latest)
            save.isEnabled = changed && field.text.utf8.count <= BlocklistStore.maxBytes
            revert.isEnabled = changed
        }
        field.textChanged.addHandler { [weak field, weak revert, weak save] _, _ in
            guard let field else { return }
            let changed = AdBlockFilters.isChanged(field.text, from: store.settings.personalBlockFilters)
            save?.isEnabled = changed && field.text.utf8.count <= BlocklistStore.maxBytes
            revert?.isEnabled = changed
        }
        sync()
        syncs.append(sync)
        return panel
    }

    /// Block lists added on top of Cra's own (#507, the Mac's BlockListRows): Add List… asks for
    /// an address or a file, and each list is a line with its name, what it blocks or why it
    /// couldn't be fetched, Try Again and Remove. Its lines follow WinBlockLists as it fetches.
    static func blockLists(store: SidebarStore, palette: SettingsPalette, owner: @escaping @MainActor () -> UInt,
                           syncs: inout [() -> Void]) -> UIElement {
        let lists = WinBlockLists.shared
        let section = StackPanel()
        section.orientation = .vertical

        let add = Button()
        add.content = UI.text(L10n.tr("Add List…"), trimmed: false)
        let flyout = Flyout()
        let field = TextBox()
        field.placeholderText = "https://example.com/list.txt"
        field.minWidth = 300
        try? AutomationProperties.setName(field, L10n.tr("List address"))
        let error = UI.text("", size: 11, color: palette.secondaryText, trimmed: false)
        error.textWrapping = .wrap
        error.maxWidth = 300
        error.visibility = .collapsed
        // Strong, as `field` below: a WinRT control built from Swift is only a wrapper, gone
        // once nothing in Swift holds it, so a weak capture was nil by the time Add or Return
        // ran and the typed address was dropped (PC test, 22 Nov 2026). The cycle through the
        // handlers keeps one flyout and field per Privacy pane alive, which is the point.
        let shown: Flyout? = flyout
        func apply(_ addition: CustomBlocklist.Addition) {
            switch addition {
            case .invalid:
                error.text = BlocklistRow.invalidAddress
                error.visibility = .visible
                return
            case .added(let next):
                if let address = next.first(where: { !store.settings.customBlocklists.contains($0) }) {
                    store.settings.setFilterList(address, enabled: true)
                }
            case .alreadyAdded:
                break
            }
            try? shown?.hide()
        }
        let addTyped = {
            apply(CustomBlocklist.adding(field.text, to: store.settings.customBlocklists, httpsOnly: false))
        }
        field.keyDown.addHandler { _, args in
            guard let args, Int32(truncatingIfNeeded: args.key.rawValue) == 0x0D else { return }
            args.handled = true
            addTyped()
        }
        let buttons = StackPanel()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.horizontalAlignment = .right
        let choose = Button()
        choose.content = UI.text(L10n.tr("Choose File…"), trimmed: false)
        choose.click.addHandler { _, _ in
            try? shown?.hide()
            guard let file = WinShell.pickFile(owner: owner(), title: "Choose a block list: a hosts file, a list of domains or an Adblock Plus list") else { return }
            apply(CustomBlocklist.adding(file, to: store.settings.customBlocklists))
        }
        let confirm = Button()
        confirm.content = UI.text(L10n.tr("Add"), trimmed: false)
        confirm.click.addHandler { _, _ in addTyped() }
        buttons.children.append(choose)
        buttons.children.append(confirm)
        let panel = StackPanel()
        panel.orientation = .vertical
        panel.spacing = 8
        panel.children.append(UI.text("Add a Block List", color: palette.text))
        panel.children.append(field)
        panel.children.append(error)
        panel.children.append(buttons)
        flyout.content = panel
        flyout.opened.addHandler { _, _ in
            field.text = ""
            error.visibility = .collapsed
        }
        add.flyout = flyout
        section.children.append(cardRow("Block lists", detail: BlocklistRow.detail, trailing: add, palette: palette))

        // One line per list, built again whenever the lists or their fetches change.
        let rows = StackPanel()
        rows.orientation = .vertical
        rows.spacing = 6
        rows.padding = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 0, right: Double(DiaSettingsMetrics.cardRowInset), bottom: 10)
        section.children.append(rows)
        func render() {
            // User subscriptions keep working independently of Standard and Strict.
            rows.children.clear()
            let addresses = store.settings.customBlocklists + store.settings.disabledCustomBlocklists
            rows.visibility = addresses.isEmpty ? .collapsed : .visible
            for address in addresses {
                let line = Grid()
                line.columnDefinitions.append(UI.column(UI.star))
                line.columnDefinitions.append(UI.column(UI.auto))
                let words = StackPanel()
                words.spacing = 1
                words.margin = Thickness(left: 0, top: 0, right: 12, bottom: 0)
                let cached = lists.cached[address]
                let name = DesktopFilterList.catalog.first { $0.address == address }?.name ?? BlocklistRow.name(address, cached: cached)
                words.children.append(UI.text(name, size: 12, color: palette.text, trimmed: true))
                let actions = StackPanel()
                actions.orientation = .horizontal
                actions.spacing = 4
                actions.verticalAlignment = .center
                let status: String
                switch BlocklistRow.status(cached: cached, failure: lists.failures[address], now: Date()) {
                case .fetching: status = "Fetching…"
                case .fetched(let text): status = lists.fetching.contains(address) ? text + " · Fetching…" : text
                case .failed(let why):
                    status = why
                    if !lists.fetching.contains(address) {
                        actions.children.append(UI.button(L10n.tr("Try Again"), color: palette.text) { lists.fetch(address) })
                    }
                }
                let enabled = store.settings.customBlocklists.contains(address)
                let detail = UI.text(enabled ? status : L10n.lookup("Off"), size: 11, color: palette.secondaryText, trimmed: false)
                detail.textWrapping = .wrap
                words.children.append(detail)
                if store.settings.customFilterAddresses.contains(address) {
                    actions.children.append(UI.button(L10n.lookup(enabled ? "Disable" : "Enable"), color: palette.text) {
                        store.settings.setFilterList(address, enabled: !enabled)
                    })
                }
                let remove = UI.button(L10n.tr("Remove"), color: palette.text) {
                    store.settings.forgetFilterList(address)
                }
                try? AutomationProperties.setName(remove, "Remove \(name)")
                actions.children.append(remove)
                line.children.append(words)
                line.children.append(actions)
                try? Grid.setColumn(actions, 1)
                rows.children.append(line)
            }
        }
        render()
        // Reading WinBlockLists here is what lets the pane follow a fetch as it finishes.
        syncs.append { render() }
        return section
    }

    /// A card row with a switch for one of the store's settings; `syncs` gets what puts the
    /// switch back in step when the setting changes elsewhere.
    static func settingSwitch(_ title: String, detail: String?, _ key: WritableKeyPath<AppSettings, Bool>,
                              store: SidebarStore, palette: SettingsPalette, syncs: inout [() -> Void]) -> Grid {
        let toggle = ToggleSwitch()
        toggle.onContent = ""
        toggle.offContent = ""
        toggle.minWidth = 0
        toggle.isOn = store.settings[keyPath: key]
        toggle.toggled.addHandler { [weak toggle] _, _ in
            guard let toggle else { return }
            let on = toggle.isOn
            if store.settings[keyPath: key] != on { store.settings[keyPath: key] = on }
        }
        try? AutomationProperties.setName(toggle, L10n.lookup(title))
        syncs.append {
            let on = store.settings[keyPath: key]
            if toggle.isOn != on { toggle.isOn = on }
        }
        return cardRow(title, detail: detail, trailing: toggle, palette: palette)
    }

    // MARK: Advanced

    /// The Mac's AdvancedPane, as far as Windows has its features: how Cra opens, and dragging the
    /// window from a page's top.
    static func advanced(store: SidebarStore, palette: SettingsPalette, owner: @escaping @MainActor () -> UInt = { 0 }) -> SettingsPaneContent {
        let stack = StackPanel()
        stack.orientation = .vertical
        stack.margin = Thickness(left: Double(DiaSettingsMetrics.paneInset), top: Double(DiaSettingsMetrics.paneTop),
                                 right: Double(DiaSettingsMetrics.paneInset), bottom: 20)
        var syncs: [() -> Void] = []
        // The search engine and its suggestions are in Profiles, where Arc has them.
        for part in commandBarSection(store: store, palette: palette, syncs: &syncs) { stack.children.append(part) }
        let opening = header("Opening and quitting", palette: palette)
        opening.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 20, right: 0, bottom: 8)
        stack.children.append(opening)
        stack.children.append(card([
            // Arc's Advanced switch: off, only the window in use last comes back.
            settingSwitch("When opening Cra, restore windows from previous session", detail: nil, \.restoreWindows,
                          store: store, palette: palette, syncs: &syncs),
            settingSwitch("Show launch animation", detail: "Skipped when Animation effects is off in Windows.", \.showLaunchAnimation,
                          store: store, palette: palette, syncs: &syncs),
            // Arc's: a press near a page's top moves the window, as from the title bar.
            settingSwitch("Allow window dragging from the top of webpages", detail: nil, \.pageTopWindowDrag,
                          store: store, palette: palette, syncs: &syncs),
            // Not in Arc (X DM 7 Nov 2026): Arc opens on the tab in use last.
            settingSwitch("Start on a new tab",
                          detail: "When Cra opens, it starts on a new tab instead of the tab you used last.", \.startOnNewTab,
                          store: store, palette: palette, syncs: &syncs),
            // The Mac's "Keep Cra in the menu bar" (#231, not in Arc): on Windows, closing the last window is the quit.
            settingSwitch("Keep Cra in the notification area",
                          detail: "Closing the last window keeps Cra running behind its icon by the clock, so a window or Little Window opens at once. Quit Cra from the icon’s menu.",
                          \.keepInMenuBar, store: store, palette: palette, syncs: &syncs),
        ], palette: palette))
        let sidebar = header("Sidebar", palette: palette)
        sidebar.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 20, right: 0, bottom: 8)
        stack.children.append(sidebar)
        stack.children.append(card([
            settingSwitch("Disable window dragging from empty sidebar space", detail: nil, \.disableSidebarEmptyWindowDrag,
                          store: store, palette: palette, syncs: &syncs),
            settingSwitch("Swipe between spaces in the sidebar",
                          detail: "A sideways swipe or wheel, or Shift + wheel, switches spaces. Turn this off to keep those gestures from switching spaces. Space icons, keyboard shortcuts and mouse back/forward buttons still work.",
                          \.swipeBetweenSpaces, store: store, palette: palette, syncs: &syncs),
        ], palette: palette))
        // Arc's Advanced tile: the video of a tab left goes on playing in Picture in Picture.
        let media = header("Media", palette: palette)
        media.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 20, right: 0, bottom: 8)
        stack.children.append(media)
        stack.children.append(card([
            settingSwitch("Enable Picture in Picture when you leave a video tab", detail: nil, \.autoPictureInPicture,
                          store: store, palette: palette, syncs: &syncs),
        ], palette: palette))
        for part in craCard(store: store, palette: palette, owner: owner, syncs: &syncs) { stack.children.append(part) }
        // The Mac's About card: the version (a click copies it with the engine, for a bug report,
        // #461), the engine and where Cra keeps its data.
        let about = header("About", palette: palette)
        about.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 20, right: 0, bottom: 8)
        stack.children.append(about)
        stack.children.append(aboutCard(palette: palette))
        return SettingsPaneContent(element: stack) { syncs.forEach { $0() } }
    }

    private static func aboutCard(palette: SettingsPalette) -> FrameworkElement {
        let version = WinShell.appVersion
        let engine = EngineVersion.label(chromium: String(cString: cra_cef_chromium_version()), cef: String(cString: cra_cef_version()))
        let title = CraVersion.windowsTitle(version: version)
        let lines = StackPanel()
        lines.orientation = .vertical
        lines.spacing = 3
        lines.padding = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 12, right: Double(DiaSettingsMetrics.cardRowInset), bottom: 12)
        let label = UI.text(L10n.lookup(title), color: palette.text, trimmed: false)
        label.fontWeight = UWP.FontWeight(weight: 600)
        label.fontSize = 14
        let copy = Button()
        copy.content = label
        copy.background = UI.clear
        copy.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        copy.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        try? ToolTipService.setToolTip(copy, "Copy the Cra version")
        try? AutomationProperties.setName(copy, L10n.tr("Copy the Cra version"))
        copy.click.addHandler { [weak label] _, _ in
            guard WinShell.copy(CraVersion.windowsLine(version: version, engine: engine)) else { return }
            // Settings has no toast: the title says so for a moment.
            label?.text = "Cra version copied to clipboard"
            try? aboutTimer?.stop()
            guard let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil,
                  let timer = try? queue.createTimer() else { return }
            timer.interval = TimeSpan(duration: 2 * 10_000_000)
            timer.isRepeating = false
            timer.tick.addHandler { [weak label] _, _ in label?.text = title }
            try? timer.start()
            aboutTimer = timer
        }
        lines.children.append(copy)
        lines.children.append(UI.text(engine, size: 12, color: palette.secondaryText, trimmed: false))
        let folder = UI.text(WinPaths.native(WinPaths.supportDir), size: 11, color: palette.secondaryText, trimmed: false)
        lines.children.append(folder)
        return card([lines], palette: palette)
    }

    /// Puts the About title back after "copied", kept until it fires.
    private static var aboutTimer: WinAppSDK.DispatcherQueueTimer?

    /// The Mac's SidebarExport.run: asks where to save CraCore's bookmarks file, writes it and
    /// shows it in Explorer. `owner` is the window the Save dialog opens over.
    static func exportSpaces(store: SidebarStore, owner: UInt) {
        let now = Date()
        guard let path = WinShell.save(owner: owner, title: "Export Spaces", fileName: BookmarksExport.fileName(at: now),
                                       typeName: "Bookmarks file", fileExtension: "html") else { return }
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        do {
            try BookmarksExport.html(store, exportedOn: formatter.string(from: now))
                .write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
            Shell.showInFolder(path)
        } catch {
            print("Cra: exporting spaces failed: \(error)")
        }
    }

    // MARK: Tabs

    /// Dia's two-column form (TabsPane on the Mac): a label per group, checkboxes beside it.
    /// `keepActiveSites` opens the Always Keep Sites Active sheet from its button. Little Window,
    /// Peek and Air Traffic Control moved to Links.
    static func tabs(store: SidebarStore, palette: SettingsPalette, keepActiveSites: @escaping @MainActor (Button) -> Void,
                     keptLightSites: @escaping @MainActor (Button) -> Void = { _ in },
                     clearContainerData: @escaping @MainActor (UUID) -> Void = { _ in }) -> SettingsPaneContent {
        var syncs: [() -> Void] = []
        func checkbox(_ title: String, get: @escaping @MainActor () -> Bool, set: @escaping @MainActor (Bool) -> Void) -> CheckBox {
            let box = CheckBox()
            SettingsIndexRecorder.row(title, detail: nil, element: box)
            let label = UI.text(L10n.lookup(title), trimmed: false)
            label.textWrapping = .wrap
            box.content = label
            box.isChecked = get()
            box.click.addHandler { [weak box] _, _ in
                guard let box else { return }
                let on = box.isChecked == true
                if get() != on { set(on) }
            }
            syncs.append {
                let on = get()
                if box.isChecked != on { box.isChecked = on }
            }
            return box
        }
        func checkbox(_ title: String, _ key: WritableKeyPath<AppSettings, Bool>) -> CheckBox {
            checkbox(title, get: { store.settings[keyPath: key] }, set: { store.settings[keyPath: key] = $0 })
        }

        let form = Form(palette: palette)
        form.group("General:", [
            checkbox("Add new tabs to the top", \.newTabsAtTop),
            checkbox("Add new folders to the top", \.newFoldersAtTop),
            checkbox("Open pinned tabs in Today", \.openPinnedTabsInToday),
            note("Click a pin to open its saved address in a new Today tab. The original pin stays in place.", palette: palette),
            checkbox("Reuse existing tabs", \.reuseExistingTabs),
            checkbox("Create Today headers manually", \.manualTabHeaders),
            note("Right-click selected Today tabs ▸ New Header names a group.", palette: palette),
            checkbox("Tab colors", \.tabColors),
            note("Right-click a tab ▸ Tab Color tints its row.", palette: palette),
            checkbox("Show the New Tab button above tabs", \.newTabButtonAtTop),
            // The Mac's switch: the open favorite's rim in its logo's colours, not a plain one.
            checkbox("Colorful favorite outline", \.favoriteLogoOutline),
            // Not in Arc (Dia has it): a card beside a resting tab (TabHoverCard).
            checkbox("Tab card on hover", \.tabHoverCard),
            note("Rest the pointer on a tab, and a card beside the sidebar shows its full name with buttons to pin it, add it to Favorites and open it in Split View, as in Dia.", palette: palette),
            // Discussion #915, not in Arc: emoji and Replace Folder in a folder's Change Icon… (FolderIconLook).
            // GitHub #971, not in Arc (Dia has it): open folders on cards (SidebarFolderCards).
            checkbox("Open folders on cards", \.folderCards),
            note("An open folder and its tabs sit on a rounded card, as in Dia, so you can see where the folder ends. A folder open inside it gets a card of its own. A Tidy Tabs group sits on a card too, and opens and closes as a folder does. A folder’s or group’s name has a chevron after it, and a closed one is a plain row.", palette: palette),
            checkbox("More folder icons", \.moreFolderIcons),
            note("A folder’s Change Icon… offers emoji too, and its icon can take the folder’s place instead of sitting inside it.", palette: palette),
            // GitHub #601, not in Arc: Arc's Restore Last Closed Tab switches to the space of the
            // tab closed last.
            checkbox("Reopen tabs from this Space only", \.reopenClosedTabCurrentSpaceOnly),
            note("Restore Last Closed Tab (Ctrl+Shift+T) brings back the tab you closed last in the Space you’re in, instead of switching to another Space.", palette: palette),
            // Not in Arc (UnloadedTabFade, PinnedLaunchReset): the Mac's Settings ▸ Tabs switches.
            checkbox("Fade pinned tabs that aren’t loaded", \.fadeUnloadedPinnedTabs),
            checkbox("Fade Today tabs that aren’t loaded", \.fadeUnloadedTodayTabs),
            checkbox("Fade Favorites that aren’t loaded", \.fadeUnloadedFavorites),
            note("A tab whose page isn’t open, because it hasn’t loaded since you opened Cra or was put to sleep to free memory, shows its icon and name faded. It loads when you open it.", palette: palette),
            checkbox("Reset pinned tabs when Cra opens", \.resetPinnedTabsOnLaunch),
            note("Every pinned tab and Favorite starts on its pinned page each time you open Cra, wherever you had browsed to in it. Off, as in Arc, each opens on the page you left it on.", palette: palette),
            // Not in Arc (GitHub #1283, PinnedLaunchLoad).
            checkbox("Load pinned tabs when Cra opens", \.loadPinnedTabsOnLaunch),
            note("Every pinned tab and Favorite loads in the background when Cra opens. Off, as in Arc, each loads when you first open it.", palette: palette),
            // Not in Arc (GitHub #1560): Arc's renamed pinned tab keeps its name on every page (RenamedTabTitle).
            checkbox("Renamed pinned tabs show the page you’re on", \.renamedPinnedTabsShowPage),
            note("A pinned tab you renamed shows the title of the page it’s on once you browse away from its pinned page, and its name again when you go back. Off, as in Arc, it keeps its name wherever you browse.", palette: palette),
        ])
        // Settings ▸ Design ▸ Sidebar ▸ Tab size on the Mac (Discussions #637, Ideas #1755; not in Arc): the rows'
        // height, their titles' size and how round Cra's own shapes are, each from CraCore's ranges (TabSize,
        // CornerRoundness). Windows has no slider in its WinUI projection, so each is a pop-up of the slider's steps.
        func sizePicker(_ title: String, _ choices: [Double], label: @escaping (Double) -> String,
                        get: @escaping @MainActor () -> Double, set: @escaping @MainActor (Double) -> Void) -> StackPanel {
            let row = StackPanel()
            row.orientation = .horizontal
            row.spacing = 8
            row.margin = Thickness(left: 0, top: 2, right: 0, bottom: 2)
            let name = UI.text(L10n.lookup(title), trimmed: false)
            name.verticalAlignment = .center
            name.minWidth = 64
            row.children.append(name)
            let picker = ComboBox()
            picker.minWidth = 96
            for choice in choices { picker.items.append(label(choice)) }
            picker.selectedIndex = Int32(choices.firstIndex(of: get()) ?? -1)
            picker.selectionChanged.addHandler { [weak picker] _, _ in
                guard let picker else { return }
                let i = Int(picker.selectedIndex)
                guard choices.indices.contains(i), get() != choices[i] else { return }
                set(choices[i])
            }
            try? AutomationProperties.setName(picker, L10n.lookup(title))
            SettingsIndexRecorder.row(title, detail: nil, element: picker)
            // The sync holds the picker: its handler's weak capture needs a Swift owner.
            syncs.append {
                let i = Int32(choices.firstIndex(of: get()) ?? -1)
                if picker.selectedIndex != i { picker.selectedIndex = i }
            }
            row.children.append(picker)
            return row
        }
        func arcMark(_ value: Double, _ arc: Double) -> String { value == arc ? " (Arc)" : "" }
        form.group("Sidebar player:", [
            checkbox("Sidebar player", \.sidebarPlayer),
            checkbox("Player in the space’s colour", get: { store.settings.nowPlayingTint == .theme },
                     set: { store.settings.nowPlayingTint = $0 ? .theme : .arc }),
            checkbox("Player with artwork", get: { store.settings.nowPlayingStyle == .island },
                     set: { store.settings.nowPlayingStyle = $0 ? .island : .arc }),
            checkbox("Use cover colours in the open player", \.nowPlayingArtworkGradient),
        ])
        form.group("Tab size:", [
            checkbox("Responsive tab titles", \.responsiveTabTitles),
            note("On this device, shorten long titles by dropping a site name or replacing middle words with an ellipsis. Saved titles stay the same.", palette: palette),
            sizePicker("Height", TabSize.heightChoices, label: { "\(Int($0))\(arcMark($0, TabSize.arcHeight))" },
                       get: { TabSize.clampedHeight(store.settings.tabHeight) }, set: { store.settings.tabHeight = $0 }),
            sizePicker("Text", TabSize.textChoices, label: { "\(Int($0))\(arcMark($0, TabSize.arcText))" },
                       get: { TabSize.clampedText(store.settings.tabTextSize) }, set: { store.settings.tabTextSize = $0 }),
            sizePicker("Corners", CornerRoundness.percentChoices,
                       label: { "\(Int($0)) %\(arcMark($0, CornerRoundness.arcPercent))" },
                       get: { CornerRoundness.clampedPercent(store.settings.cornerRoundness) },
                       set: { store.settings.cornerRoundness = $0 }),
            note("How tall the sidebar’s rows are, how large their names, and how round Cra’s own shapes are: rows, tabs, Favorites and folder cards. Arc’s are marked; 0 % is square.", palette: palette),
        ])
        // Arc's single-space mode ("Hide Space Header" on the space's menu), for people who
        // don't use spaces.
        form.group("Spaces:", [
            checkbox("Show the space header with only one space", \.showSpaceHeaderOnSingleSpace),
            note("Off hides the space’s name and its icon at the bottom of the sidebar while you have one space.", palette: palette),
        ])
        // #305: Arc's View ▸ Show Toolbar, named for what it moves (AddressBarPlacement), and Arc's
        // Show Full URL from the toolbar address's menu (Settings ▸ Advanced on the Mac).
        form.group("Address bar:", [
            checkbox("Show the address in a toolbar above the page", get: { store.settings.addressBarPlacement == .toolbar },
                     set: { store.settings.addressBarPlacement = $0 ? .toolbar : .sidebar }),
            checkbox("Show the full URL in the toolbar", \.toolbarShowsFullURL),
            // #344, not in Arc, whose address opens the command bar. The sidebar's address doesn't have it on Windows yet.
            checkbox("Edit the toolbar’s address in place", \.editAddressInPlace),
            // Not in Arc (Zen's compact mode): the toolbar floats over the page's top until wanted.
            checkbox("Hide the toolbar until the pointer reaches the top of the page", \.autoHideToolbar),
            note("Off keeps the address at the top of the sidebar, as in Arc. Toggle Toolbar in the command bar switches it too.", palette: palette),
        ])
        // Discussion #751, not in Arc: Chromium darkens pages with no dark look of their own (DarkWebsites).
        // #1452, asked on Discord: sites Dark websites leaves light, also the Site Control Center's Dark Website.
        let lightRow = StackPanel()
        lightRow.orientation = .horizontal
        lightRow.spacing = 8
        lightRow.margin = Thickness(left: 0, top: 6, right: 0, bottom: 2)
        let lightButton = Button()
        lightButton.content = UI.text("Sites Kept Light…", trimmed: false)
        lightButton.isEnabled = store.settings.darkenWebsites
        lightButton.click.addHandler { [weak lightButton] _, _ in
            if let lightButton { keptLightSites(lightButton) }
        }
        lightRow.children.append(lightButton)
        func lightSummary() -> String {
            switch store.settings.lightWebsiteList.count {
            case 0: return "No sites"
            case 1: return "1 site"
            case let n: return "\(n) sites"
            }
        }
        let lightCount = UI.text(lightSummary(), size: 11, color: palette.secondaryText)
        lightCount.verticalAlignment = .center
        lightRow.children.append(lightCount)
        form.group("Pages:", [
            checkbox("Dark websites", \.darkenWebsites),
            note("While websites are dark, those with only a light look are shown dark too. Sites with a dark mode of their own keep it.", palette: palette),
            lightRow,
            note("While Dark websites is on, pages on these sites keep their light look.", palette: palette),
        ])
        // GitHub #464, not in Arc: the window's layout in a mirror (SidebarSide), as on the Mac.
        form.group("Sidebar:", [
            checkbox("Sidebar follows the page", \.sidebarFollowsPage),
            note("Use the front page’s toolbar colour in the sidebar and around the page. Your Space keeps its theme.", palette: palette),
            checkbox("Sidebar on the right", get: { store.settings.sidebarSide == .right },
                     set: { store.settings.sidebarSide = $0 ? .right : .left }),
            note("The sidebar sits on the right of the window. Hidden, it slides in from the right edge.", palette: palette),
        ])
        // #154: Arc's favorites, one set per profile (the Mac's "Tabs and Favorites" card).
        form.group("Favorites:", [
            checkbox("Show Favorites in dragged-out windows", \.favoritesInDraggedOutWindows),
            checkbox("Share Favorites across Spaces", get: { store.settings.sharedFavorites }, set: { store.setFavoritesShared($0) }),
            note("Spaces on the same profile show the same Favorites, as in Arc. Turning it on combines their Favorites; turning it off gives each Space its own copy.",
                 palette: palette),
        ])

        let cleanup = StackPanel()
        cleanup.orientation = .horizontal
        cleanup.spacing = 6
        cleanup.children.append(checkbox("Archive tabs I haven’t used in:", get: { store.settings.autoArchiveEnabled }, set: { on in
            store.setAutoArchive(on ? .after(store.settings.autoArchive) : .never, profileID: nil)
        }))
        let thresholds = AutoArchiveThreshold.allCases
        let duration = ComboBox()
        duration.verticalAlignment = .center
        for t in thresholds { duration.items.append(t.label) }
        duration.selectedIndex = Int32(thresholds.firstIndex(of: store.settings.autoArchive) ?? 0)
        duration.isEnabled = store.settings.autoArchiveEnabled
        duration.selectionChanged.addHandler { [weak duration] _, _ in
            guard let duration else { return }
            let i = Int(duration.selectedIndex)
            guard thresholds.indices.contains(i), store.settings.autoArchive != thresholds[i] else { return }
            store.setAutoArchive(.after(thresholds[i]), profileID: nil)
        }
        try? AutomationProperties.setName(duration, L10n.tr("Archive tabs after"))
        syncs.append {
            let i = Int32(thresholds.firstIndex(of: store.settings.autoArchive) ?? 0)
            if duration.selectedIndex != i { duration.selectedIndex = i }
            duration.isEnabled = store.settings.autoArchiveEnabled
        }
        cleanup.children.append(duration)
        // #1422, not in Arc: off, tabs are still archived, without the toast.
        form.group("Tab Cleanup:", [
            cleanup,
            checkbox("Show a toast when tabs are archived", \.autoArchiveToast),
            note("After tabs you haven’t used are archived, a toast says how many, and clicking it opens the Archive. Off, tabs are still archived, without the toast. On, as in Arc.",
                 palette: palette),
        ])
        // The idle timer and pressure choices are independent, as on the Mac.
        let memory = StackPanel()
        memory.orientation = .horizontal
        memory.spacing = 6
        memory.children.append(checkbox("Free memory from tabs I haven’t used in:", \.tabSleepTimerEnabled))
        let sleepAfter = TabSleepThreshold.allCases
        let sleepDuration = ComboBox()
        sleepDuration.verticalAlignment = .center
        for t in sleepAfter { sleepDuration.items.append(t.label) }
        sleepDuration.selectedIndex = Int32(sleepAfter.firstIndex(of: store.settings.tabSleepAfter) ?? 0)
        sleepDuration.isEnabled = store.settings.tabSleepTimerEnabled
        sleepDuration.selectionChanged.addHandler { [weak sleepDuration] _, _ in
            guard let sleepDuration else { return }
            let i = Int(sleepDuration.selectedIndex)
            guard sleepAfter.indices.contains(i), store.settings.tabSleepAfter != sleepAfter[i] else { return }
            store.settings.tabSleepAfter = sleepAfter[i]
        }
        try? AutomationProperties.setName(sleepDuration, "Free memory from tabs after")
        syncs.append {
            let i = Int32(sleepAfter.firstIndex(of: store.settings.tabSleepAfter) ?? 0)
            if sleepDuration.selectedIndex != i { sleepDuration.selectedIndex = i }
            sleepDuration.isEnabled = store.settings.tabSleepTimerEnabled
        }
        memory.children.append(sleepDuration)
        let pressure = StackPanel()
        pressure.orientation = .horizontal
        pressure.spacing = 6
        pressure.children.append(checkbox("Free memory when this PC runs short", \.tabSleepForMemory))
        let levels = TabSleepMemoryLevel.allCases
        let level = ComboBox()
        level.verticalAlignment = .center
        for threshold in levels { level.items.append(threshold.label) }
        try? AutomationProperties.setName(level, "When to free memory")
        level.selectedIndex = Int32(levels.firstIndex(of: store.settings.tabSleepMemoryLevel) ?? 0)
        level.isEnabled = store.settings.tabSleepForMemory
        level.selectionChanged.addHandler { [weak level] _, _ in
            guard let level, store.settings.tabSleepForMemory else { return }
            let index = Int(level.selectedIndex)
            guard levels.indices.contains(index), levels[index] != store.settings.tabSleepMemoryLevel else { return }
            store.settings.tabSleepMemoryLevel = levels[index]
        }
        syncs.append {
            let index = Int32(levels.firstIndex(of: store.settings.tabSleepMemoryLevel) ?? 0)
            if level.selectedIndex != index { level.selectedIndex = index }
            level.isEnabled = store.settings.tabSleepForMemory
        }
        pressure.children.append(level)
        let pressureNote = note("When memory runs short, even recent tabs can reload. Tabs on the keep-active list are considered last.",
                                palette: palette)
        pressureNote.visibility = store.settings.tabSleepForMemory ? .visible : .collapsed
        syncs.append { pressureNote.visibility = store.settings.tabSleepForMemory ? .visible : .collapsed }
        let sleepNote = note(TabSleepPolicy.settingsNote(timerOn: store.settings.tabSleepTimerEnabled, after: store.settings.tabSleepAfter),
                             palette: palette)
        syncs.append {
            sleepNote.text = TabSleepPolicy.settingsNote(timerOn: store.settings.tabSleepTimerEnabled, after: store.settings.tabSleepAfter)
        }
        // #458: Arc's (and Chrome's) list at arc://settings/performance.
        let keepRow = StackPanel()
        keepRow.orientation = .horizontal
        keepRow.spacing = 8
        keepRow.margin = Thickness(left: 0, top: 6, right: 0, bottom: 2)
        let sitesButton = Button()
        sitesButton.content = UI.text("Always Keep Sites Active…", trimmed: false)
        sitesButton.click.addHandler { [weak sitesButton] _, _ in
            if let sitesButton { keepActiveSites(sitesButton) }
        }
        keepRow.children.append(sitesButton)
        func keptSummary() -> String {
            switch store.settings.keepActiveSites.count {
            case 0: return "No sites"
            case 1: return "1 site"
            case let n: return "\(n) sites"
            }
        }
        let keptCount = UI.text(keptSummary(), size: 11, color: palette.secondaryText)
        keptCount.verticalAlignment = .center
        keepRow.children.append(keptCount)
        syncs.append { [sitesButton, lightButton] in
            _ = sitesButton
            keptCount.text = keptSummary()
            lightButton.isEnabled = store.settings.darkenWebsites
            lightCount.text = lightSummary()
        }
        form.group("Memory:", [memory, sleepNote, pressure, pressureNote, keepRow])
        // #1535, not in Arc: tab containers (the Mac's Settings ▸ Tabs & Links ▸ Containers page).
        let containers = ContainersRows(store: store, palette: palette, clearData: clearContainerData)
        syncs.append { containers.refresh() }
        let blurb = UI.text(ContainersRows.blurb, size: 11, color: palette.secondaryText, trimmed: false)
        blurb.textWrapping = .wrap
        blurb.margin = Thickness(left: 0, top: 6, right: 0, bottom: 8)
        form.group("Containers:", [blurb, containers.element])
        return SettingsPaneContent(element: form.grid) { for sync in syncs { sync() } }
    }

    // MARK: Links

    /// Arc's Links pane (LinksPane on the Mac, upstream b4c20de): Little Window, then Peek, each
    /// under its blurb, then "Choose where links open" with Air Traffic Control…, then Cra's New
    /// tabs card. Rows whose feature Windows doesn't have yet (the Little Window's ⌥⌘-click and
    /// archive time, Peek's ⌘-click Expand, hiding either toolbar, background tabs below the
    /// current one, Split View's middle-click and more panes) wait for it.
    static func links(store: SidebarStore, palette: SettingsPalette,
                      airTrafficControl: @escaping @MainActor (Button) -> Void) -> SettingsPaneContent {
        var syncs: [() -> Void] = []
        func checkbox(_ title: String, get: @escaping @MainActor () -> Bool, set: @escaping @MainActor (Bool) -> Void) -> CheckBox {
            let box = CheckBox()
            SettingsIndexRecorder.row(title, detail: nil, element: box)
            let label = UI.text(L10n.lookup(title), trimmed: false)
            label.textWrapping = .wrap
            box.content = label
            box.isChecked = get()
            box.click.addHandler { [weak box] _, _ in
                guard let box else { return }
                let on = box.isChecked == true
                if get() != on { set(on) }
            }
            syncs.append {
                let on = get()
                if box.isChecked != on { box.isChecked = on }
            }
            return box
        }
        func checkbox(_ title: String, _ key: WritableKeyPath<AppSettings, Bool>) -> CheckBox {
            checkbox(title, get: { store.settings[keyPath: key] }, set: { store.settings[keyPath: key] = $0 })
        }

        // Arc's line over each card, in the text colour and flush with the switches.
        func blurb(_ text: String) -> TextBlock {
            let t = UI.text(text, size: 12, color: palette.text, trimmed: false)
            t.textWrapping = .wrap
            t.margin = Thickness(left: 0, top: 0, right: 0, bottom: 4)
            return t
        }
        let form = Form(palette: palette)
        let littleKey = WinKeyBindings.shared.action("newLittleWindow")?.primary?.windowsDisplay ?? "Ctrl+Alt+N"
        form.group("Little Window:", [
            blurb("Little Window is a smaller, simpler window. It’s perfect for quick lookups and reading funny tweets your friends send you."),
            // Arc: "Open Little Arc when I press ⌥⌘N in any app" (#195).
            checkbox("Open Little Window when I press \(littleKey) in any app", \.littleWindowShortcutEverywhere),
            // Arc: "Open Little Arc when clicking on links with ⌥⌘ held" (#1771); Ctrl+Alt on Windows, as Arc for Windows.
            checkbox("Open Little Window when clicking on links with Ctrl+Alt held", \.littleWindowOnOptionCommandClick),
            checkbox("Links from other apps open in Little Window", \.openExternalLinksInLittleWindow),
        ])
        let otherSitesNote = note("Note: This only affects Favorites and Pinned tabs", palette: palette)
        // Cra's addition (#12), under the switch it widens.
        let everyTab = checkbox("Peek at links to other sites in every tab", \.peekInEveryTab)
        everyTab.isEnabled = store.settings.peekLinksToOtherSites
        syncs.append { everyTab.isEnabled = store.settings.peekLinksToOtherSites }
        form.group("Peek:", [
            blurb("Peek is a way to preview a link without opening a new tab. It’s perfect for quickly looking at a link from an email, news article, or tweet."),
            checkbox("Open a Peek window when clicking on links with Shift held", \.peekOnShiftClick),
            checkbox("Open a Peek window when clicking on links to other sites", \.peekLinksToOtherSites),
            otherSitesNote,
            everyTab,
        ])
        // The Mac's Previews… sheet; only the previews Windows has so far.
        form.group("Show Previews:", [
            blurb("Save a click! Hover your mouse over a Folder, Pinned, or Favorited tab to quickly preview what you need from that site!"),
            checkbox("Google Mail", \.favoritePreviews),
            checkbox("Google Calendar", \.calendarHoverPreview),
            checkbox("Folders", \.folderPreviews),
            checkbox("GitHub Pull Requests", \.pullRequestPreviews),
        ])

        let routesRow = StackPanel()
        routesRow.orientation = .horizontal
        routesRow.spacing = 8
        routesRow.margin = Thickness(left: 0, top: 2, right: 0, bottom: 2)
        let routesButton = Button()
        routesButton.content = UI.text(L10n.tr("Air Traffic Control…"), trimmed: false)
        routesButton.click.addHandler { [weak routesButton] _, _ in
            if let routesButton { airTrafficControl(routesButton) }
        }
        routesRow.children.append(routesButton)
        let summary = UI.text(AirTrafficControl.summary(routes: store.settings.linkRoutes.count), size: 11, color: palette.secondaryText)
        summary.verticalAlignment = .center
        routesRow.children.append(summary)
        // Also keeps the button's wrapper while the pane shows, for its handler's weak capture.
        syncs.append { [routesButton] in
            _ = routesButton
            summary.text = AirTrafficControl.summary(routes: store.settings.linkRoutes.count)
        }
        form.group("Air Traffic Control:", [
            blurb("Choose where links open inside Cra."),
            routesRow,
            note(AirTrafficControl.settingsNote, palette: palette),
        ])
        // Cra's own, not in Arc, whose splits are one row or one column (the Mac's Links ▸ Split View card).
        form.group("Split View:", [
            checkbox("Show four panes as a grid", \.splitGrid),
            note("A split of four panes shows them two by two instead of in one row. With more panes, they fill rows of three. Flip Split View Orientation fills columns instead.", palette: palette),
            checkbox("Stack panes in a split", \.splitStacks),
            note("A tab dropped on the top or bottom edge of a pane in a split goes above or below that pane, in the same column, instead of taking its place. A pane’s split menu lists the layouts. Flip Split View Orientation stacks them side by side in rows instead.", palette: palette),
        ])
        // Not in Arc's tab: what the page menu's "Open Link in New Tab" does (#276).
        form.group("New tabs:", [
            checkbox("Switch to links opened in new tabs", \.openLinksInForeground),
            // Not in Arc's settings (GitHub #532): Arc puts a link's tab below its source (LinkTabPlacement).
            checkbox("Open background tabs below the current tab", \.backgroundTabsBelowCurrent),
            note("A link you Ctrl-click or middle-click opens right below the tab you’re reading, in the order you open them, instead of with your other new tabs. Links from pinned tabs and favorites still open with your new tabs.", palette: palette),
            // Not in Arc, after Dia's "Ctrl-clicking links creates tab groups" (LinkGroupFolder, #999).
            checkbox("Group links you Ctrl-click", \.groupCommandClickedLinks),
            note("Ctrl-clicking or middle-clicking a link in a Today tab puts that tab and the new one in a folder, and more links from it join the folder. From a pinned tab or a favorite, which stays where it is, the second link puts the first and itself in a folder in Today. Once only one tab is left, the folder goes away. Rename the folder to keep it.", palette: palette),
            note("“Open Link in New Tab” brings the new tab to the front. Off, the page you’re reading stays in front, as in Arc. Ctrl-click opens a link behind the page and Ctrl+Shift-click switches to it either way.", palette: palette),
        ])

        return SettingsPaneContent(element: form.grid) { for sync in syncs { sync() } }
    }

    // MARK: Profiles

    /// Dia's Profiles pane (ProfilesPane on the Mac): Default and each profile with the spaces on
    /// it, Rename… and Delete… on a profile, Create Profile… under the card. Arc only deletes
    /// profiles no space uses, and never Default. `newProfile` opens Create a new Profile in the
    /// browser window in use.
    static func profiles(store: SidebarStore, palette: SettingsPalette, owner: @escaping @MainActor () -> UInt,
                         openProfilePage: @escaping @MainActor (String, UUID?) -> Void = { _, _ in },
                         presentDialog: @escaping @MainActor (AppDialog, @escaping (Int?) -> Void) -> Void,
                         newProfile: @escaping @MainActor () -> Void) -> SettingsPaneContent {
        let stack = StackPanel()
        stack.orientation = .vertical
        stack.margin = Thickness(left: Double(DiaSettingsMetrics.paneInset), top: Double(DiaSettingsMetrics.paneTop),
                                 right: Double(DiaSettingsMetrics.paneInset), bottom: 20)
        stack.children.append(header("Profiles", palette: palette))
        let holder = Border()
        stack.children.append(holder)

        let create = Button()
        create.content = UI.text(L10n.tr("Create Profile…"), trimmed: false)
        create.margin = Thickness(left: 0, top: 10, right: 0, bottom: 0)
        create.click.addHandler { _, _ in newProfile() }
        if ArcProfileRebuilder.isAvailable {
            // Spaces an Arc import left on Default, back on their Arc profiles (#131), as the Mac's
            // Default profile offers.
            let row = StackPanel()
            row.orientation = .horizontal
            row.spacing = 8
            row.children.append(create)
            let rebuild = Button()
            rebuild.content = UI.text(L10n.tr("Rebuild from Arc…"), trimmed: false)
            rebuild.margin = create.margin
            try? ToolTipService.setToolTip(rebuild, "Put spaces imported from Arc back on the profiles they use in Arc, with their sign-ins.")
            rebuild.click.addHandler { _, _ in ArcProfileRebuilder.run(store: store, present: presentDialog) }
            row.children.append(rebuild)
            stack.children.append(row)
        } else {
            stack.children.append(create)
        }
        let footnote = UI.text("Profiles help keep your data separate across Spaces, like logins, cookies and site data. You can use any Profile across one or more Spaces: choose Change Profile in the command bar, or Set Profile on a Space’s menu. Spaces on the same Profile share their logins. Only Profiles not assigned to any Spaces can be deleted.",
                               size: 11, color: palette.secondaryText, trimmed: false)
        footnote.textWrapping = .wrap
        footnote.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 10, right: 0, bottom: 0)
        stack.children.append(footnote)

        // Rebuilt when a profile, or which spaces use one, changes (not on every space edit, so an
        // open Rename flyout stays).
        var shown = ""
        // The rows' fields and flyouts, which their handlers capture weakly: a WinRT control built
        // from Swift is only a wrapper, gone once nothing in Swift holds it, however long XAML
        // keeps the control.
        var kept: [AnyObject] = []
        func rebuild() {
            let rows: [(String, BrowserProfile?, [Space])] = [(store.profileName(nil), nil, store.spaces(usingProfile: nil))]
                + store.profiles.map { ($0.name, $0, store.spaces(usingProfile: $0.id)) }
            let archiveChoices = rows.map { String(describing: store.settings.autoArchive(profileID: $0.1?.id)) }.joined(separator: "|")
            let askChoices = rows.map { store.settings.askToCleanUpTabs(profileID: $0.1?.id).rawValue }.joined(separator: "|")
            let signature = rows.map { "\($0.1?.id.uuidString ?? "-")|\($0.0)|" + $0.2.map { "\($0.emoji)\($0.title)" }.joined(separator: ",") }
                .joined(separator: "\n") + "\n" + DownloadLocation.bridgeLines(store.settings.downloadLocations, profiles: store.profiles)
                // Chromium's language page changes them while the pane is away.
                + "\n" + rows.map { websiteLanguages(profileID: $0.1?.id, store: store).joined(separator: ",") }.joined(separator: "|")
                + "\n" + archiveChoices
                + "\n" + askChoices
                // Chromium's own page can change it too, and so can an extension.
                + "\n" + rows.map { searchEngine(profileID: $0.1?.id, store: store).keyword }.joined(separator: "|")
            let engines = store.settings.customSearchEngines.map { "\($0.id):\($0.keyword):\($0.name)" }.joined(separator: "|")
            let choices = store.orderedSpaces.map { $0.searchEngine ?? "" }.joined(separator: "|")
            let version = signature + "\n" + engines + "\n" + choices
            guard version != shown else { return }
            shown = version
            var parts: [AnyObject] = []
            holder.child = card(rows.map { name, profile, spaces in
                profileRow(name: name, profile: profile, spaces: spaces, store: store, palette: palette, owner: owner,
                           openProfilePage: openProfilePage, presentDialog: presentDialog, changed: rebuild) { parts.append($0) }
            }, palette: palette)
            kept = parts
        }
        rebuild()
        // Search, as the Mac's Profiles pane has it (the command bar notice's Search Settings… opens here).
        var searchSyncs: [() -> Void] = []
        let search = header("Search", palette: palette)
        search.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 20, right: 0, bottom: 8)
        stack.children.append(search)
        stack.children.append(searchCard(store: store, palette: palette, syncs: &searchSyncs))
        let editor = SearchEngineEditor(store: store, palette: palette, changed: rebuild)
        stack.children.append(editor.root)
        searchSyncs.append { editor.sync() }
        return SettingsPaneContent(element: stack) {
            rebuild()
            searchSyncs.forEach { $0() }
        }
    }

    /// A profile's website languages: Chromium's live value once it has loaded, else its
    /// Preferences file (`BrowserLanguages.codes(livePref:preferencesFile:)`).
    private static func websiteLanguages(profileID: UUID?, store: SidebarStore) -> [String] {
        let path = store.profilePath(profile: profileID)
        var live: String?
        if let json = cra_cef_preference_json(path, BrowserLanguages.pref) {
            live = String(cString: json)
            cra_data_free(json)
        }
        let folder = path.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? store.chromiumCache.appendingPathComponent("Default", isDirectory: true)
        return BrowserLanguages.codes(livePref: live) { try? Data(contentsOf: folder.appendingPathComponent("Preferences")) }
    }

    private static func profileRow(name: String, profile: BrowserProfile?, spaces: [Space], store: SidebarStore,
                                   palette: SettingsPalette, owner: @escaping @MainActor () -> UInt,
                                   openProfilePage: @escaping @MainActor (String, UUID?) -> Void,
                                   presentDialog: @escaping @MainActor (AppDialog, @escaping (Int?) -> Void) -> Void,
                                   changed: @escaping @MainActor () -> Void,
                                   keep: (AnyObject) -> Void) -> Grid {
        let row = Grid()
        row.minHeight = Double(DiaSettingsMetrics.cardRowHeight) + 8
        row.padding = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 6, right: Double(DiaSettingsMetrics.cardRowInset), bottom: 6)
        row.columnDefinitions.append(UI.column(UI.star))
        row.columnDefinitions.append(UI.column(UI.auto))
        let labels = StackPanel()
        labels.orientation = .vertical
        labels.verticalAlignment = .center
        labels.children.append(UI.text(name, color: palette.text))
        let used = spaces.isEmpty ? "No Spaces" : spaces.map { "\($0.emoji) \($0.title)" }.joined(separator: ", ")
        labels.children.append(UI.text(used, size: 11, color: palette.secondaryText))
        // Not in Arc's card: the website languages are Chromium's, per profile (#209, the Mac's
        // languageRow).
        let languages = BrowserLanguages.summary(websiteLanguages(profileID: profile?.id, store: store))
        let languagesLine = UI.text("Website languages: " + (languages.isEmpty ? "Chromium’s default languages" : languages),
                                    size: 11, color: palette.secondaryText, trimmed: false)
        languagesLine.textWrapping = .wrap
        labels.children.append(languagesLine)
        let search = StackPanel()
        search.orientation = .horizontal
        search.spacing = 6
        search.margin = Thickness(left: 0, top: 4, right: 0, bottom: 0)
        let searchLabel = UI.text(L10n.tr("Search engine"), size: 11, color: palette.secondaryText)
        searchLabel.verticalAlignment = .center
        search.children.append(searchLabel)
        search.children.append(searchEngineButton(name: name, profileID: profile?.id, store: store, openProfilePage: openProfilePage,
                                                  presentDialog: presentDialog, picked: changed, keep: keep))
        // In a row of their own under the buttons too: beside them the pickers were cut off (PC test, 22 Dec 2026).
        let pickers = StackPanel()
        pickers.orientation = .vertical
        pickers.children.append(search)
        let rows = WinSearchEngines.shared.keywords(profilePath: store.profilePath(profile: profile?.id))
        let custom = CustomSearchEngine.joined(rows, store.settings.customSearchEngines)
        let current = searchEngine(profileID: profile?.id, store: store)
        for choice in SpaceSearchElsewhere.list(spaces, default: current, among: custom) {
            let reset = Button()
            reset.content = UI.text(L10n.tr("Use Default"), trimmed: false)
            reset.click.addHandler { _, _ in
                store.setSearchEngine(nil, forSpace: choice.id)
                changed()
            }
            keep(reset)
            pickers.children.append(cardRow(choice.space, detail: choice.engine, trailing: reset, palette: palette))
        }
        let archive = StackPanel()
        archive.orientation = .horizontal
        archive.spacing = 6
        archive.margin = Thickness(left: 0, top: 4, right: 0, bottom: 0)
        let archiveLabel = UI.text(L10n.tr("Archive tabs after"), size: 11, color: palette.secondaryText)
        archiveLabel.verticalAlignment = .center
        archive.children.append(archiveLabel)
        archive.children.append(autoArchiveButton(name: name, profileID: profile?.id, store: store, keep: keep))
        pickers.children.append(archive)
        if OldTabsCard.applies(to: store.settings.autoArchive(profileID: profile?.id)) {
            let profileID = profile?.id
            let ask = ComboBox()
            let choices = CleanUpTabsAsk.allCases
            for choice in choices { ask.items.append(choice.label) }
            ask.selectedIndex = Int32(choices.firstIndex(of: store.settings.askToCleanUpTabs(profileID: profileID)) ?? 0)
            try? AutomationProperties.setName(ask, L10n.tr("Ask to clean up tabs"))
            ask.selectionChanged.addHandler { [weak ask] _, _ in
                guard let ask else { return }
                let index = Int(ask.selectedIndex)
                guard choices.indices.contains(index), choices[index] != store.settings.askToCleanUpTabs(profileID: profileID) else { return }
                store.settings.setAskToCleanUpTabs(choices[index], profileID: profileID)
            }
            keep(ask)
            pickers.children.append(cardRow("Ask to clean up tabs", trailing: ask, palette: palette))
        }
        row.rowDefinitions.append(UI.row(UI.auto))
        row.rowDefinitions.append(UI.row(UI.auto))
        row.children.append(labels)
        row.children.append(pickers)
        try? Grid.setRow(pickers, 1)
        try? Grid.setColumnSpan(pickers, 2)

        let buttons = StackPanel()
        buttons.orientation = .horizontal
        buttons.spacing = 6
        buttons.verticalAlignment = .center
        row.children.append(buttons)
        try? Grid.setColumn(buttons, 1)
        buttons.children.append(downloadLocationButton(name: name, profileID: profile?.id, store: store, owner: owner, keep: keep))
        let languagesButton = Button()
        languagesButton.content = UI.text(L10n.tr("Languages"), trimmed: false)
        languagesButton.isEnabled = !spaces.isEmpty
        try? AutomationProperties.setName(languagesButton, "Website languages for \(name)")
        try? ToolTipService.setToolTip(languagesButton, spaces.isEmpty ? "Set this Profile on a Space first."
                                                                  : "Open Chromium’s language settings for this Profile.")
        let profileID = profile?.id
        languagesButton.click.addHandler { _, _ in openProfilePage(BrowserLanguages.settingsPage, profileID) }
        buttons.children.append(languagesButton)
        // Rename…: Arc's sheet with the name in a field, Save waiting for one (the Mac's
        // ProfilesPane.rename, Default too).
        let rename = Button()
        rename.content = UI.text(L10n.tr("Rename…"), trimmed: false)
        try? AutomationProperties.setName(rename, "Rename “\(name)”…")
        let renamedID = profile?.id
        rename.click.addHandler { _, _ in
            let prompt = ProfilePrompts.rename(current: store.profileName(renamedID))
            let dialog = AppDialog(prompt, width: 496, buttonSpacing: 30, buttonOutset: 0)
            presentDialog(dialog) { [dialog] picked in
                guard picked == 0, let typed = prompt.accepted(dialog.input) else { return }
                store.renameProfile(renamedID, to: typed)
            }
        }
        buttons.children.append(rename)
        guard let profile else { return row }

        // Delete…: only a profile no space uses, after Arc's warning sheet.
        let delete = Button()
        delete.content = UI.text("Delete…", trimmed: false)
        delete.isEnabled = spaces.isEmpty
        try? AutomationProperties.setName(delete, "Delete “\(profile.name)”…")
        delete.click.addHandler { _, _ in
            let dialog = AppDialog(ProfilePrompts.delete(name: profile.name))
            presentDialog(dialog) { picked in
                if picked == 0 { store.deleteProfile(profile.id) }
            }
        }
        buttons.children.append(delete)
        return row
    }

    /// Arc's per-profile timer, including Never (the Mac's ProfilesPane). The store preserves
    /// other profiles before changing Default; every duration comes from the shared thresholds.
    private static func autoArchiveButton(name: String, profileID: UUID?, store: SidebarStore,
                                          keep: (AnyObject) -> Void) -> Button {
        let choice = store.settings.autoArchive(profileID: profileID)
        let label: String
        switch choice {
        case .after(let threshold): label = threshold.label
        case .never: label = "Never"
        }
        let button = Button()
        button.content = UI.text(label + "  ⌄", trimmed: false)
        try? AutomationProperties.setName(button, "Archive tabs after for \(name)")
        let menu = MenuFlyout()
        func append(_ text: String, _ value: AutoArchiveChoice) {
            let item = ToggleMenuFlyoutItem()
            item.text = text
            item.isChecked = choice == value
            item.click.addHandler { _, _ in
                guard store.settings.autoArchive(profileID: profileID) != value else { return }
                store.setAutoArchive(value, profileID: profileID)
            }
            menu.items.append(item)
        }
        for threshold in AutoArchiveThreshold.allCases { append(threshold.label, .after(threshold)) }
        menu.items.append(MenuFlyoutSeparator())
        append("Never", .never)
        button.flyout = menu
        keep(menu)
        keep(button)
        return button
    }

    /// Arc's per-profile "Download location" pop-up (the Mac's ProfilesPane.downloadPicker): the
    /// folder, Other… for Windows' folder picker, and Ask Where to Save Each File.
    private static func downloadLocationButton(name: String, profileID: UUID?, store: SidebarStore,
                                               owner: @escaping @MainActor () -> UInt, keep: (AnyObject) -> Void) -> Button {
        let location = store.settings.downloadLocation(profileID: profileID)
        let button = Button()
        button.content = UI.text((location.askWhereToSave ? "Ask Each Time" : location.folderName) + "  ⌄", trimmed: false)
        try? AutomationProperties.setName(button, "Download location for \(name)")
        if let folder = location.folder { try? ToolTipService.setToolTip(button, folder) }
        let menu = MenuFlyout()
        func set(_ change: (inout DownloadLocation) -> Void) {
            var l = store.settings.downloadLocation(profileID: profileID)
            change(&l)
            store.settings.setDownloadLocation(l, profileID: profileID)
        }
        let folderItem = ToggleMenuFlyoutItem()
        folderItem.text = location.folderName
        folderItem.isChecked = !location.askWhereToSave
        folderItem.click.addHandler { _, _ in set { $0.askWhereToSave = false } }
        menu.items.append(folderItem)
        let other = MenuFlyoutItem()
        other.text = "Other…"
        other.click.addHandler { _, _ in
            guard let path = WinShell.pickFolderPath(owner: owner(), title: "Choose where \(name) saves downloaded files"),
                  DownloadLocation.isAbsolute(path) else { return }
            // Picking Downloads itself goes back to the default, as on the Mac.
            set { $0.folder = DownloadLocation.picked(path, downloads: WinShell.downloadsFolder); $0.askWhereToSave = false }
        }
        menu.items.append(other)
        menu.items.append(MenuFlyoutSeparator())
        let ask = ToggleMenuFlyoutItem()
        ask.text = "Ask Where to Save Each File"
        ask.isChecked = location.askWhereToSave
        ask.click.addHandler { _, _ in set { $0.askWhereToSave = true } }
        menu.items.append(ask)
        button.flyout = menu
        keep(menu)
        keep(button)
        return button
    }

    // MARK: Pieces

    /// Labels end 178.5 DIPs in and controls start at 202, as in Dia's form panes.
    @MainActor
    private final class Form {
        let grid = Grid()
        private let palette: SettingsPalette
        private var rows: Int32 = 0

        init(palette: SettingsPalette) {
            self.palette = palette
            grid.margin = Thickness(left: 0, top: Double(DiaSettingsMetrics.formTop), right: Double(DiaSettingsMetrics.paneInset), bottom: 20)
            grid.rowSpacing = Double(DiaSettingsMetrics.formGroupSpacing)
            grid.columnDefinitions.append(UI.column(UI.pixels(Double(DiaSettingsMetrics.formLabelWidth))))
            grid.columnDefinitions.append(UI.column(UI.pixels(Double(DiaSettingsMetrics.formControlX - DiaSettingsMetrics.formLabelWidth))))
            grid.columnDefinitions.append(UI.column(UI.star))
        }

        func group(_ label: String, _ controls: [UIElement]) {
            grid.rowDefinitions.append(UI.row(UI.auto))
            let heading = label.hasSuffix(":") ? L10n.lookup(String(label.dropLast())) + ":" : L10n.lookup(label)
            let title = UI.text(heading, color: palette.text, trimmed: false)
            title.textWrapping = .wrap
            title.horizontalAlignment = .right
            title.verticalAlignment = .top
            // On the first checkbox's text line (a CheckBox is 32 DIPs tall).
            title.margin = Thickness(left: 0, top: 6, right: 0, bottom: 0)
            grid.children.append(title)
            try? Grid.setRow(title, rows)
            SettingsIndexRecorder.formGroup(label, element: title)
            let stack = StackPanel()
            stack.orientation = .vertical
            for control in controls { stack.children.append(control) }
            grid.children.append(stack)
            try? Grid.setRow(stack, rows)
            try? Grid.setColumn(stack, 2)
            rows += 1
        }
    }

    static func header(_ title: String, palette: SettingsPalette) -> TextBlock {
        let t = UI.text(L10n.lookup(title), size: 13, color: palette.text, trimmed: false)
        t.fontWeight = UWP.FontWeight(weight: 600)
        t.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 0, right: 0, bottom: 8)
        SettingsIndexRecorder.section(title, element: t)
        return t
    }

    static func note(_ text: String, palette: SettingsPalette) -> TextBlock {
        let t = UI.text(L10n.lookup(text), size: 11, color: palette.secondaryText, trimmed: false)
        t.textWrapping = .wrap
        t.margin = Thickness(left: 28, top: 0, right: 0, bottom: 0)
        return t
    }

    /// Rounded card behind grouped rows, with a hairline between them.
    static func card(_ rows: [UIElement], palette: SettingsPalette) -> Border {
        let stack = StackPanel()
        stack.orientation = .vertical
        for (i, row) in rows.enumerated() {
            if i > 0 {
                let line = Border()
                line.height = 1
                line.background = palette.hairline
                line.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 0, right: Double(DiaSettingsMetrics.cardRowInset), bottom: 0)
                stack.children.append(line)
            }
            stack.children.append(SettingsIndexRecorder.staged(row))
        }
        let border = Border()
        let corner = Double(DiaSettingsMetrics.cardCorner)
        border.cornerRadius = CornerRadius(topLeft: corner, topRight: corner, bottomRight: corner, bottomLeft: corner)
        border.background = palette.card
        border.child = stack
        return border
    }

    /// Label on the left, control on the right, 43 DIPs tall. A `detail` goes under the label
    /// in secondary text (the Mac's SettingsToggleRow), and the row grows to fit it.
    static func cardRow(_ title: String, detail: String? = nil, trailing: FrameworkElement, palette: SettingsPalette) -> Grid {
        let row = Grid()
        SettingsIndexRecorder.row(title, detail: detail, element: row)
        row.minHeight = Double(DiaSettingsMetrics.cardRowHeight)
        let pad = detail == nil ? 0.0 : 10.0
        row.padding = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: pad, right: Double(DiaSettingsMetrics.cardRowInset), bottom: pad)
        row.columnDefinitions.append(UI.column(UI.star))
        row.columnDefinitions.append(UI.column(UI.auto))
        let label = UI.text(L10n.lookup(title), color: palette.text)
        if let detail {
            let words = StackPanel()
            words.spacing = 2
            words.verticalAlignment = .center
            words.margin = Thickness(left: 0, top: 0, right: 16, bottom: 0)
            words.children.append(label)
            let more = UI.text(L10n.lookup(detail), size: 11, color: palette.secondaryText, trimmed: false)
            more.textWrapping = .wrap
            words.children.append(more)
            row.children.append(words)
        } else {
            label.verticalAlignment = .center
            row.children.append(label)
        }
        trailing.verticalAlignment = .center
        row.children.append(trailing)
        try? Grid.setColumn(trailing, 1)
        return row
    }
}
