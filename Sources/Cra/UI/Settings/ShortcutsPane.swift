import AppKit
import SwiftUI

/// Arc's Shortcuts tab (Arc 1.172.2, GitHub #372): "Start with the basics" and a button for the Essential Shortcuts,
/// a card with a search field (an action's name, or its keys as words: "command e") over one flat list of actions
/// with their keys on white caps, and a column on the right with the chosen action's keys as big caps, its name
/// and what it does, who gets its keys when a page wants them too (#374), "Reset Shortcut to Default" and a "…" menu.
struct ShortcutsPane: View {
    let nav: SettingsNavigation
    let actions: SettingsActions
    @Environment(KeyBindingRegistry.self) private var bindings
    @Environment(SidebarStore.self) private var store
    @State private var query = ""
    @State private var selectedID: String?
    @State private var showingTabs = false
    @State private var recorder = ShortcutRecorder()
    /// When the big key's face came alive, nil while it's still.
    @State private var faceStart: Date?
    @Environment(\.colorScheme) private var colorScheme

    private static let listWidth: CGFloat = 340
    private static let rowHeight: CGFloat = 48

    var body: some View {
        let tabs = showingTabs ? tabTargets : []
        VStack(spacing: 30) {
            basics
            HStack(alignment: .top, spacing: 16) {
                list(tabs)
                detail(tabs.first { $0.id == selectedID })
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, SettingsMetrics.paneInset)
        .padding(.top, SettingsMetrics.paneTop)
        .padding(.bottom, SettingsMetrics.paneBottom)
        // Arc's width, in the middle of the window, which is wider for the tabs with a list of pages (#2156).
        .frame(maxWidth: SettingsMetrics.pageWidth, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { ShortcutsDetailProbe.pane = $0 }
        .frame(maxWidth: .infinity)
        .onAppear {
            openRequested()
            ShortcutsDetailProbe.record = { id in
                showingTabs = PinnedTabShortcut.tabID(for: id) != nil
                record(id)
            }
            faceStart = nav.smiley.plays(reduceMotion: ReduceMotion.isOn) ? Date() : nil
        }
        .onDisappear {
            recorder.stop()
            ShortcutsDetailProbe.record = nil
        }
        .onChange(of: nav.shortcut) { _, id in if id != nil { openRequested() } }
        .onChange(of: nav.highlight) { _, title in if title != nil { openRequested() } }
    }

    /// Use Both's "Edit the shortcut" opens the pane on its action.
    private func openRequested() {
        guard let id = nav.shortcut else {
            if nav.highlight == "Pinned Tabs & Favorites" { selectList(true) }
            return
        }
        nav.shortcut = nil
        query = ""
        showingTabs = PinnedTabShortcut.tabID(for: id) != nil
        choose(id)
    }

    private func choose(_ id: String?) {
        recorder.stop()
        recorder.warning = nil
        selectedID = id
    }

    private func record(_ id: String) {
        choose(id)
        recorder.start(id, in: bindings) { tab in
            guard let item = store.item(tab), store.isPinned(tab), PinnedTabShortcut.accepts(item) else { return nil }
            return item.displayTitle
        }
    }

    private func selectList(_ tabs: Bool) {
        query = ""
        showingTabs = tabs
        choose(nil)
        if tabs, let current = store.selectedTabID, store.isPinned(current),
           let item = store.item(current), PinnedTabShortcut.accepts(item) {
            choose(PinnedTabShortcut.actionID(for: current))
        }
    }

    // MARK: Basics

    private var basics: some View {
        HStack(spacing: 8) {
            Text(L10n.tr("Start with the basics")).font(.system(size: 13)).foregroundStyle(.secondary)
            Button { actions.essentialShortcuts() } label: {
                Label(L10n.tr("Learn the Essential Shortcuts"), systemImage: "command.circle.fill")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Color.settingsAccent))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12).frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.14)))
        .frame(maxWidth: .infinity)
    }

    // MARK: List

    /// Every action but Help's, by name; the ones the user changed first, as Arc's "Customized Shortcuts".
    private var visible: [(title: String, actions: [KeyAction])] {
        // The commands of cards only while Open folders on cards is on (TabGroupEdits.offers).
        let cards = store.settings.folderCards
        let all = bindings.actions.filter {
            $0.section != .help && TabGroupEdits.offers(action: $0.id, cards: cards)
                && ShortcutSearch.matches(query, name: $0.name, shortcuts: $0.shortcuts)
        }
            .sorted { L10n.lookup($0.name).localizedCaseInsensitiveCompare(L10n.lookup($1.name)) == .orderedAscending }
        let customized = all.filter { bindings.isOverridden($0.id) }
        let rest = all.filter { !bindings.isOverridden($0.id) }
        return [(L10n.tr("Customized Shortcuts"), customized), (L10n.tr("Default Shortcuts"), rest)].filter { !$0.1.isEmpty }
    }

    /// Who shares keys with whom. A key shared with a command cards hide while they are off is no conflict
    /// (TabGroupEdits.offers).
    private var conflicts: ShortcutConflicts {
        let cards = store.settings.folderCards
        return ShortcutConflicts(bindings.actions.filter { TabGroupEdits.offers(action: $0.id, cards: cards) }
            .map { ($0.id, L10n.lookup($0.name), $0.shortcuts) })
    }

    private var tabTargets: [PinnedTabShortcut] {
        let assigned = Dictionary(uniqueKeysWithValues: bindings.tabActions.map { ($0.id, $0.shortcuts) })
        return PinnedTabShortcut.targets(in: store.orderedSpaces, assigned: assigned, tabs: store.tabs(under:))
    }

    private func list(_ tabs: [PinnedTabShortcut]) -> some View {
        VStack(spacing: 0) {
            Picker("", selection: Binding(get: { showingTabs }, set: selectList)) {
                Text(L10n.tr("Commands")).tag(false)
                Text(L10n.tr("Pinned Tabs & Favorites")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().padding(10)
            .accessibilityLabel(L10n.tr("Shortcut Type"))
            .settingsSearchTarget("Pinned Tabs & Favorites")
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(.secondary)
                let prompt = showingTabs ? L10n.tr("Search tabs, spaces or shortcuts") : L10n.tr("Type a feature name or shortcut (like “⌘E”)")
                TextField("", text: $query, prompt: Text(prompt).foregroundStyle(.secondary))
                    .textFieldStyle(.plain).font(.system(size: 13))
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14).frame(height: 46)
            .background(Color.primary.opacity(0.08))
            SettingsScrollView {
                LazyVStack(spacing: 0, pinnedViews: []) {
                    if showingTabs { tabRows(tabs) } else { commandRows }
                }
            }
            .id(showingTabs)
        }
        .frame(width: Self.listWidth)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous).fill(Color(nsColor: SettingsPalette.card)))
        .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous).strokeBorder(Color.settingsHairline, lineWidth: 1))
    }

    @ViewBuilder private var commandRows: some View {
        let conflicts = conflicts
        let groups = visible
        ForEach(groups, id: \.title) { group in
            heading(group.title, first: group.title == groups.first?.title)
            // A row is its section's own: one that moved to the other kept drawing the keys it had there (#2156).
            ForEach(group.actions.map { (id: "\(group.title) \($0.id)", action: $0) }, id: \.id) { _, a in
                row(a, conflict: conflicts.conflict(of: a.id, shortcuts: a.shortcuts))
                if a.id != group.actions.last?.id { SettingsCardDivider().padding(.horizontal, 14) }
            }
        }
    }

    /// Arc's rule and space are under the first heading only; the next stands apart from the rows over it.
    @ViewBuilder private func heading(_ title: String, first: Bool) -> some View {
        Text(title).font(.system(size: Design.TypeSize.body, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 16).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .padding(.top, first ? 0 : 20)
        if first {
            Rectangle().fill(Color.settingsHairline).frame(height: 1).padding(.bottom, 10)
        }
    }

    @ViewBuilder private func tabRows(_ tabs: [PinnedTabShortcut]) -> some View {
        let matches = tabs.filter { $0.matches(query) }
        if matches.isEmpty {
            Text(tabs.isEmpty ? L10n.tr("Pin a tab or add a favorite to give it a shortcut.") : L10n.tr("No matching tabs"))
                .font(.system(size: Design.TypeSize.body)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(24).frame(maxWidth: .infinity)
        }
        let kinds = PinnedTabShortcut.Kind.allCases.filter { kind in matches.contains { $0.kind == kind } }
        ForEach(kinds, id: \.self) { kind in
            let group = matches.filter { $0.kind == kind }
            heading(kind.title, first: kind == kinds.first)
            ForEach(group) { tab in
                row(tabAction(tab), conflict: nil, tab: tab)
                if group.last?.id != tab.id { SettingsCardDivider().padding(.horizontal, 14) }
            }
        }
    }

    private func tabAction(_ tab: PinnedTabShortcut) -> KeyAction {
        KeyAction(id: tab.id, name: tab.title, section: .none, shortcuts: tab.shortcuts, inCommandBar: false)
    }

    /// The list's key chips: dark in dark mode, as Arc's (#2156, CraCore ShortcutChipStyle).
    private var chip: ShortcutChipStyle { ShortcutChipStyle.style(dark: colorScheme == .dark) }

    /// An action and its keys: a click on the row shows it at the right, one on its keys records new ones. Keys another
    /// action has too get Arc's red mark, and pointing at them says whose they are.
    private func row(_ a: KeyAction, conflict: (shortcut: KeyChord, name: String)?, tab: PinnedTabShortcut? = nil) -> some View {
        let tint = a.id == selectedID ? ShortcutChipStyle.rowTint(conflict: conflict != nil) : 0
        return Button { choose(a.id) } label: { HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tab?.title ?? L10n.lookup(a.name)).font(.system(size: Design.TypeSize.body)).lineLimit(1)
                if let tab, !tab.subtitle.isEmpty {
                    Text(tab.subtitle).font(.system(size: Design.TypeSize.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if conflict != nil {
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 13)).foregroundStyle(.red)
                    .accessibilityHidden(true)
            }
            // The key chip's place: it's a button of its own, over the row's.
            Color.clear.frame(width: 64, height: 24)
        }
        .padding(.horizontal, 24)
        .frame(height: Self.rowHeight)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.settingsAccent.opacity(tint))
            .padding(.horizontal, 8).padding(.vertical, 4))
        .contentShape(Rectangle()) }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) { keys(of: a, conflict: conflict, records: tab?.kind != .unavailable).padding(.trailing, 24) }
    }

    /// A tab that's gone keeps its keys on show until they are removed, but records no new ones.
    @ViewBuilder private func keys(of a: KeyAction, conflict: (shortcut: KeyChord, name: String)?, records: Bool) -> some View {
        let chip = ShortcutChip(keys: a.shortcuts.isEmpty ? "---" : a.shortcuts.map(\.display).joined(separator: " "),
                                recording: recorder.recording?.action == a.id, style: chip) {
            if records { record(a.id) } else { choose(a.id) }
        }
        .onChange(of: "\(a.shortcuts.map(\.display).joined(separator: " "))\(conflict == nil ? "" : "!")\(recorder.recording?.action == a.id ? " lit" : "")", initial: true) { _, drawn in
            ShortcutsDetailProbe.chips[a.id] = drawn
        }
        if let conflict {
            chip.arcTooltip(L10n.tr("\(conflict.shortcut.display) is already in use by “\(conflict.name)”"))
        } else {
            chip
        }
    }

    // MARK: Detail

    private func detail(_ tab: PinnedTabShortcut?) -> some View {
        let a = showingTabs ? tab.map(tabAction) : selectedID.flatMap { bindings.action($0) }
        let caps = ShortcutDetailCaps(selected: a != nil, chord: a?.primary, held: recorder.recording?.held)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(Array(caps.glyphs.enumerated()), id: \.offset) { index, cap in
                    BigKeyCap(glyph: cap, dim: caps.dimmed, faceStart: faceStart)
                        .onAppear { ShortcutsDetailProbe.set(index, cap) }
                        .onChange(of: cap) { _, updated in ShortcutsDetailProbe.set(index, updated) }
                        .onDisappear { ShortcutsDetailProbe.remove(index) }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { ShortcutsDetailProbe.setWidth($0) }
            .onDisappear { ShortcutsDetailProbe.clear() }
            Text(tab?.title ?? a.map { L10n.lookup($0.name) } ?? (showingTabs ? L10n.tr("Pinned Tabs & Favorites") : L10n.tr("Custom Shortcuts")))
                .font(.system(size: Design.TypeSize.rowTitle, weight: .semibold)).lineLimit(2)
                // With every key let go while recording there are none, and Arc's text moves up to where they were.
                .padding(.top, caps.glyphs.isEmpty ? 10 : 22)
            if let tab, !tab.subtitle.isEmpty {
                Text(tab.subtitle).font(.system(size: Design.TypeSize.tooltip)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 3)
            }
            Text(description(a, tab: tab))
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if let warning = recorder.warning {
                Text(warning).font(.system(size: Design.TypeSize.tooltip)).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            }
            if let a, !a.shortcuts.isEmpty { priority(a) }
            Spacer(minLength: 8)
            if showingTabs {
                if let a, !a.shortcuts.isEmpty {
                    Button(L10n.tr("Remove Shortcut")) { bindings.resetShortcuts(for: a.id) }
                }
            } else {
                commandButtons(a)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func description(_ a: KeyAction?, tab: PinnedTabShortcut?) -> String {
        if showingTabs {
            guard let tab else { return L10n.tr("Choose a pinned tab or favorite to switch to it from any space in Cra.") }
            if tab.kind == .unavailable {
                return L10n.tr("This shortcut is inactive. Restore the original pin or remove its shortcut to reuse these keys.")
            }
            return L10n.tr("Jump to this tab from any space. Click its keys and press a shortcut with Command or Control.")
        }
        return a.map { ShortcutDescriptions.text(for: $0, custom: LiveFolderPluginStore.shared.entry(forCommand: $0.id)?.package.manifest.command?.description) } ?? L10n.tr("Change shortcuts for your favorite actions, and even choose whether Cra or a website takes priority.")
    }

    private func commandButtons(_ a: KeyAction?) -> some View {
        HStack(spacing: 6) {
            if let a {
                Button(L10n.tr("Reset Shortcut to Default")) { bindings.resetShortcuts(for: a.id) }
                    .disabled(!bindings.isOverridden(a.id))
            } else {
                Button(L10n.tr("Reset All Shortcuts")) { bindings.resetOverrides() }
                    .disabled(bindings.tabActions.isEmpty && !bindings.actions.contains { bindings.isOverridden($0.id) })
            }
            Menu {
                Button(L10n.tr("Remove Shortcut")) { if let a { bindings.setShortcuts([], for: a.id) } }
                    .disabled(a == nil || a?.shortcuts.isEmpty == true)
                Divider()
                Button(L10n.tr("Reset All Shortcuts")) { bindings.resetOverrides() }
                Button(L10n.tr("Extension Shortcuts…")) { actions.openURL("chrome://extensions/shortcuts") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.primary.opacity(0.14)))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
    }

    /// Arc 1.172.2: under a rule, a pop-up of who gets the keys when the page wants them too, and a
    /// line saying what that means. Only for an action with a shortcut.
    private func priority(_ a: KeyAction) -> some View {
        let p = bindings.priority(of: a.id)
        return VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Color.settingsHairline).frame(height: 1)
                .padding(.top, 22)
            Picker(L10n.tr("Priority"), selection: Binding(get: { p }, set: { bindings.setPriority($0, for: a.id) })) {
                ForEach(ShortcutPriority.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().fixedSize()
            .padding(.top, 16)
            Text(p.subtitle)
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
    }
}

/// The big key caps `ShortcutsPane` drew in its detail column and their row width, for `cra://debug?shortcutKeyCaps=` (#2348).
@MainActor
enum ShortcutsDetailProbe {
    private(set) static var slots: [Int: String] = [:]
    private(set) static var width: CGFloat = 0

    /// The pane's width, and how often its face came alive (#2156).
    static var pane: CGFloat = 0
    static var facePlays = 0
    /// What each row's key chip last drew: its keys, "!" with the mark, "lit" while it records.
    static var chips: [String: String] = [:]
    /// How many rings have left the chip that records now (#2156).
    static var rings = 0
    /// A click on an action's key chip.
    static var record: ((String) -> Void)?

    static func set(_ index: Int, _ glyph: String) { slots[index] = glyph }
    static func remove(_ index: Int) { slots[index] = nil }
    static func setWidth(_ value: CGFloat) { width = value }
    static func clear() { slots = [:]; width = 0 }

    static func readout(_ label: String) -> String {
        guard !slots.isEmpty else { return "shortcut key caps \(label): none" }
        let glyphs = slots.keys.sorted().compactMap { slots[$0] }.joined(separator: " ")
        return "shortcut key caps \(label): \(glyphs) width=\(Int(width.rounded()))"
    }
}

/// One of the big keys over a shortcut's name: a light cap on a darker rim, in the Mac's accent colour as Arc's (#2156).
struct BigKeyCap: View {
    let glyph: String
    var dim = false
    /// When the face came alive (ShortcutsSmileyFace).
    var faceStart: Date?

    /// The keys' colours for the accent colour now (CraCore ShortcutKeyCapColors).
    static var colors: ShortcutKeyCapColors {
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        return ShortcutKeyCapColors(accent: RGB(Double(accent.redComponent), Double(accent.greenComponent), Double(accent.blueComponent)))
    }

    private static func color(_ c: RGB) -> Color { Color(.sRGB, red: c.r, green: c.g, blue: c.b) }

    var body: some View {
        let keys = Self.colors
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Self.color(keys.rim))
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LinearGradient(colors: [Self.color(keys.capTop), Self.color(keys.capBottom)], startPoint: .top, endPoint: .bottom))
                .padding(.init(top: 4, leading: 4, bottom: 8, trailing: 4))
            Group {
                if glyph == "☺" { ShortcutsSmileyFace(start: faceStart, color: Self.color(keys.glyph)) }
                else { Text(glyph).font(.system(size: glyph.count > 2 ? 20 : 30, weight: .bold)) }
            }
            .foregroundStyle(Self.color(keys.glyph))
            .offset(y: -2)
        }
        .frame(width: 64, height: 64)
        .opacity(dim ? 0.4 : 1)
        .accessibilityHidden(true)
    }
}
