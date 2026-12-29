import CraCore
import Foundation
import Testing

@MainActor
struct KeyBindingsTests {
    @Test func windowsTabShortcutMatchesThePinAcrossSpacesAndLeavesOtherWindowsAlone() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = Self.registry(KeyBindingDefaults.windows, in: dir)
        let f = StoreFixture()
        let normal = f.store.activeWindowID
        let pin = f.store.createTab(url: "https://desk.example", title: "Work")
        f.store.pinTab(pin.id)
        let id = PinnedTabShortcut.actionID(for: pin.id)
        _ = f.store.createSpace(title: "Personal", emoji: "P", focus: true)
        let chord = KeyChord("j", [.control, .option, .shift])
        #expect(registry.tabConflict(chord, for: id) == nil)
        registry.setShortcuts([chord], for: id)
        #expect(registry.action(matching: chord) == nil)
        #expect(registry.action(matching: chord, in: f.store, window: normal)?.id == id)
        #expect(registry.tabTargets(in: f.store).contains { $0.id == id && $0.kind == .pinned })
        let privateWindow = f.store.addIncognitoWindow(frame: nil)
        #expect(registry.action(matching: chord, in: f.store, window: privateWindow.id) == nil)
        f.store.togglePinned(pin.id)
        #expect(registry.action(matching: chord, in: f.store, window: normal) == nil)
        #expect(registry.tabTargets(in: f.store).contains { $0.id == id && $0.kind == .unavailable })
        registry.setShortcuts([], for: id)
        #expect(!registry.isOverridden(id))
    }

    @Test func tabAndCommandConflictsAreSymmetricAndEditorsKeepCtrlLetters() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = Self.registry(KeyBindingDefaults.windows, in: dir)
        let f = StoreFixture()
        let tab = f.store.createTab(url: "https://example.org")
        f.store.addToFavorites(tab.id)
        let id = PinnedTabShortcut.actionID(for: tab.id)
        let existing = try #require(registry.action("newTab")?.primary)
        #expect(registry.tabConflict(existing, for: id)?.id == "newTab")
        let chord = KeyChord("j", [.control, .shift])
        #expect(registry.tabConflict(chord, for: id)?.id == "jsConsole")
        registry.setShortcuts([], for: "jsConsole")
        registry.setShortcuts([chord], for: id)
        #expect(registry.action(matching: chord, in: f.store, window: f.store.activeWindowID)?.id == id)
        #expect(registry.tabConflict(chord, for: "newTab")?.id == id)
        #expect(registry.action(matching: chord, in: f.store, window: f.store.activeWindowID, editingText: true) == nil)
        registry.setShortcuts([existing], for: id)
        #expect(registry.action(matching: existing, in: f.store, window: f.store.activeWindowID)?.id == "newTab")
        let command = try #require(registry.action("newTab"))
        #expect(registry.conflicts(of: command).contains { $0.id == id })
    }

    private static func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-keybindings-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func registry(_ defaults: [KeyAction] = KeyBindingDefaults.mac, in dir: URL) -> KeyBindingRegistry {
        KeyBindingRegistry(defaults: defaults, file: JSONStore("keybindings.json", in: dir))
    }

    private static func chord(_ key: String, _ mods: KeyChord.Modifiers) -> KeyChord { KeyChord(key, mods) }

    // MARK: Defaults

    /// Arc's Exit (#1512) keeps its keys (Esc) but a lookup of commands by key never finds it: they belong to a Peek and
    /// the window's full screen, which read them (Windows too, where it now has its row).
    @MainActor @Test func exitIsNeverLookedUpByItsKeys() throws {
        let windows = Self.registry(KeyBindingDefaults.windows, in: try Self.folder())
        #expect(windows.action(ExitShortcut.id)?.shortcuts == [ExitShortcut.defaultChord])
        #expect(windows.action(matching: ExitShortcut.defaultChord) == nil)
        #expect(windows.action(matching: Self.chord("t", .control))?.id == "newTab")
    }

    /// Windows lists Dark Websites and Dark Website for This Site in its command bar, without keys as on the Mac; the
    /// site's row says what it does on stock CEF (keeps the site light while Dark websites is on).
    @Test func windowsOffersGroupAndLittleWindowActionsWithoutClaimingKeys() {
        for id in ["closeGroup", OpenTabInLittleWindow.action] {
            let action = KeyBindingDefaults.windows.first { $0.id == id }
            #expect(action?.inCommandBar == true)
            #expect(action?.shortcuts.isEmpty == true)
        }
    }

    @Test func windowsListsTheDarkWebsitesCommands() {
        let windows = Dictionary(uniqueKeysWithValues: KeyBindingDefaults.windows.map { ($0.id, $0) })
        for id in ["toggleDarkWebsites", "toggleDarkWebsiteForSite"] {
            #expect(windows[id]?.shortcuts == [])
            #expect(windows[id]?.inCommandBar == true)
        }
        #expect(windows["toggleDarkWebsiteForSite"]?.name == "Dark Website for This Site")
        #expect(KeyBindingDefaults.windowsText["toggleDarkWebsiteForSite"]?.description.contains("light") == true)
    }

    @Test func actionIdsAreUnique() {
        for table in [KeyBindingDefaults.mac, KeyBindingDefaults.windows] {
            #expect(Set(table.map(\.id)).count == table.count)
        }
    }

    /// The commands Windows' sidebar menus label with their keys (UI.menuItem(_:action:)), as the Mac's
    /// SidebarMenus does: each is a command of the table, so a renamed id can't drop its keys unseen,
    /// and those Windows binds read as Windows writes keys.
    @Test func sidebarMenuShortcutsAreCommands() {
        let ids = ["favoriteTab", "pinTab", "renameTab", "addSplitView", "duplicateTab", "muteTab", "closeTab",
                   "flipSplitOrientation", "newFolder", "clearToday", "manageSpaces", "deleteSpace"]
        let mac = Set(KeyBindingDefaults.mac.map(\.id))
        for id in ids { #expect(mac.contains(id), "\(id) is a command") }
        let windows = Dictionary(uniqueKeysWithValues: KeyBindingDefaults.windows.map { ($0.id, $0) })
        #expect(windows["closeTab"]?.primary?.windowsDisplay == "Ctrl+W")
        for id in ids { if let keys = windows[id]?.primary { #expect(!keys.windowsDisplay.isEmpty) } }
    }

    /// Arc's keys on the Mac, kept as they were when the table lived in the app.
    @Test func macKeepsArcsKeys() {
        let mac = Dictionary(uniqueKeysWithValues: KeyBindingDefaults.mac.map { ($0.id, $0) })
        #expect(mac["newTab"]?.shortcuts == [Self.chord("t", .command)])
        #expect(mac["zoomIn"]?.shortcuts == [Self.chord("=", .command), Self.chord("=", [.command, .shift])])
        #expect(mac["recentTab"]?.shortcuts == [Self.chord(KeyChord.tab, .control)])
        #expect(mac["space3"]?.shortcuts == [Self.chord("3", .control)])
        #expect(mac["moveTabToSpace9"]?.shortcuts == [Self.chord("9", [.command, .control])])
        #expect(mac["clearBrowsingData"]?.symbol == "trash")
        #expect(mac["newWindow"]?.inCommandBar == false)
        #expect(mac["recentTabAllSpaces"]?.shortcuts == [Self.chord(KeyChord.tab, [.control, .option])])
        #expect(mac["pauseAllMedia"]?.shortcuts == [])
        // 126 built-in commands, four split-pane actions, 27 numbered tab/space actions and sync #47's seven (two
        // directional splits, four pane focus moves, Quick Actions…), plus Close Group, Edit Ad Block Filters
        // and Open Tab in Little Window in 1.0.6.
        #expect(KeyBindingDefaults.mac.count == 126 + 4 + 27 + 7 + 3)
    }

    /// Windows' table names only actions the Mac has, in the Mac's order, and its keys don't
    /// collide or use the Windows key.
    @Test func windowsTableFollowsTheMacs() throws {
        let macIDs = KeyBindingDefaults.mac.map(\.id)
        let windowsIDs = macIDs.map { KeyBindingDefaults.windowsActionID(forMac: $0) }
        #expect(Set(KeyBindingDefaults.windowsShortcuts.keys).isSubset(of: Set(windowsIDs)))
        #expect(KeyBindingDefaults.windows.count == KeyBindingDefaults.windowsShortcuts.count)
        #expect(KeyBindingDefaults.windows.map(\.id) == windowsIDs.filter { KeyBindingDefaults.windowsShortcuts[$0] != nil })
        let chords = KeyBindingDefaults.windows.flatMap(\.shortcuts)
        #expect(Set(chords).count == chords.count)
        #expect(!chords.contains { $0.keys.contains(.command) })
        let win = Dictionary(uniqueKeysWithValues: KeyBindingDefaults.windows.map { ($0.id, $0) })
        #expect(win["newTab"]?.name == "New Tab…" && win["newTab"]?.triggers == ["new tab"])
        #expect(win["goBack"]?.shortcuts == [Self.chord(KeyChord.left, .option)])
        #expect(win["reload"]?.shortcuts.map(\.windowsDisplay) == ["Ctrl+R", "F5"])
        #expect(win["item9"]?.primary?.windowsDisplay == "Ctrl+9")
        #expect(win["space3"]?.primary?.windowsDisplay == "Alt+3")
        #expect(win["importData"]?.name == "Import from Another Browser…" && win["importData"]?.shortcuts == [])
        // Sync #47's split keys: Shift joins the pane focus keys, as Ctrl+Alt+Left/Right step through spaces.
        #expect(win["addRightSplit"]?.shortcuts == [Self.chord(KeyChord.up, [.control, .shift])])
        #expect(win["focusPaneLeft"]?.shortcuts == [Self.chord(KeyChord.left, [.control, .option, .shift])])
        #expect(win["previousSpace"]?.shortcuts == [Self.chord(KeyChord.left, [.control, .option])])
        #expect(ShortcutDescriptions.text(for: try #require(win["importData"])).contains("Chrome"))
        #expect(ShortcutDescriptions.text(for: try #require(KeyBindingDefaults.mac.first { $0.id == "importData" })).contains("Dia"),
                "the Mac's command keeps its own name and description")
        #expect(win["recentTabAllSpaces"]?.shortcuts == [] && win["recentTabAllSpacesBackward"]?.shortcuts == [],
                "Windows keeps Ctrl+Alt+Tab for itself")
        #expect(win["nextSpace"]?.primary?.windowsDisplay == "Ctrl+Alt+Right")
        #expect(win["copyURL"]?.primary?.windowsDisplay == "Ctrl+Shift+C")
        #expect(win["copyURL"]?.primary?.windowsCaps == ["Ctrl", "Shift", "C"])
        #expect(win["copyURLMarkdown"]?.primary?.windowsDisplay == "Ctrl+Alt+Shift+C")
        #expect(win["capturePage"]?.primary?.windowsDisplay == "Ctrl+Shift+2")
        #expect(win["newIncognitoWindow"]?.primary?.windowsDisplay == "Ctrl+Shift+N")
        #expect(win["closeWindow"]?.primary?.windowsDisplay == "Ctrl+Shift+W")
        // Arc's ⌥⌘G, New ChatGPT Message (#828).
        #expect(win["newChatGPTMessage"]?.primary?.windowsDisplay == "Ctrl+Alt+G")
        // The Mac's ⌥⌘P, Open Passwords (#905); Ctrl+P stays Print.
        #expect(win["openPasswords"]?.primary?.windowsDisplay == "Ctrl+Alt+P" && win["openPasswords"]?.inCommandBar == true)
        #expect(win["print"]?.primary?.windowsDisplay == "Ctrl+P")
        #expect(win["clearCookies"]?.shortcuts == [])
        #expect(win["changeProfile"]?.shortcuts == [] && win["changeProfile"]?.inCommandBar == true)
        #expect(win["devTools"]?.shortcuts.map(\.windowsDisplay) == ["Ctrl+Shift+I", "F12"])
        #expect(win["jsConsole"]?.primary?.windowsDisplay == "Ctrl+Shift+J")
        #expect(win["toggleDeveloperMode"]?.primary?.windowsDisplay == "Ctrl+Shift+D")
        #expect(win["openLibrary"]?.primary?.windowsDisplay == "Ctrl+Shift+L")
        #expect(win["viewArchive"]?.primary?.windowsDisplay == "Ctrl+H")
        // The empty Library ▸ Boosts says to type "New Boost" in the command bar.
        #expect(win["newBoost"]?.shortcuts == [] && win["viewBoosts"]?.shortcuts == [])
        #expect(win["newEasel"]?.primary?.windowsDisplay == "Ctrl+Shift+E")
        #expect(win["viewEasels"]?.inCommandBar == true)
        #expect(win["viewDownloads"]?.primary?.windowsDisplay == "Ctrl+J")
        #expect(win["inspectElement"]?.shortcuts == [])
        #expect(win["newProfile"]?.shortcuts == [] && win["share"]?.shortcuts == [])
    }

    @Test func everyActionHasADescription() {
        for a in KeyBindingDefaults.mac where !a.id.hasPrefix("item") && !a.id.hasPrefix("space") && !a.id.hasPrefix("moveTabToSpace") {
            #expect(ShortcutDescriptions.text(for: a) != a.name + ".", "\(a.id)")
        }
        let mac = Dictionary(uniqueKeysWithValues: KeyBindingDefaults.mac.map { ($0.id, $0) })
        #expect(ShortcutDescriptions.text(for: mac["newFolder"]!, custom: "Add a folder from this plugin.") == "Add a folder from this plugin.")
        #expect(ShortcutDescriptions.text(for: mac["item2"]!) == "Switch to the 2. item in the sidebar. A split counts as one.")
        #expect(ShortcutDescriptions.text(for: mac["space4"]!) == "Switch to the 4. space.")
        #expect(ShortcutDescriptions.text(for: mac["moveTabToSpace5"]!).hasPrefix("Move the current tab"))
        #expect(ShortcutDescriptions.text(for: KeyAction(id: "x", name: "Something", section: .none, shortcuts: [])) == "Something.")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1025"))
    func releaseNotesKeepsArcsSearchWords() throws {
        let notes = try #require(KeyBindingDefaults.mac.first { $0.id == "releaseNotes" })
        #expect(notes.name == "Release Notes")
        #expect(notes.section == .help && notes.shortcuts.isEmpty)
        #expect(notes.triggers == ["release notes", "changelog", "whats new", "what's new", "cra updates"])
        #expect(!KeyBindingDefaults.windows.contains { $0.id == "releaseNotes" })
    }

    @Test func theWindowsThemeEditorKeepsItsSavedCommandID() throws {
        let mac = Set(KeyBindingDefaults.mac.map(\.id))
        #expect(mac.contains("editTheme") && mac.contains("renameSpace") && !mac.contains("editSpace"))
        let editor = try #require(KeyBindingDefaults.windows.first { $0.id == "editSpace" })
        #expect(editor.name == "Edit Space…" && editor.shortcuts.isEmpty)
        #expect(editor.triggers == ["theme", "color", "emoji", "edit space"])
        #expect(!KeyBindingDefaults.windows.contains { $0.id == "editTheme" || $0.id == "renameSpace" })
    }

    // MARK: Registry

    @Test func overridesFromTheFileApply() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let json = #"{"newTab":[{"key":"y","modifiers":1048576}],"gone":[]}"#
        try Data(json.utf8).write(to: dir.appendingPathComponent("keybindings.json"))
        let r = Self.registry(in: dir)
        #expect(r.action("newTab")?.shortcuts == [Self.chord("y", .command)])
        #expect(r.isOverridden("newTab") && !r.isOverridden("closeTab"))
        #expect(r.action("gone") == nil)
        #expect(r.action(matching: Self.chord("y", .command))?.id == "newTab")
        #expect(r.action(matching: Self.chord("t", .command)) == nil)
    }

    @Test func settingResettingAndSaving() async throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("keybindings.json")
        try Data(#"{"gone":[{"key":"q","modifiers":262144}]}"#.utf8).write(to: file)
        let r = Self.registry(KeyBindingDefaults.windows, in: dir)
        let alt = Self.chord("n", .option)
        r.setShortcuts([alt], for: "newTab")
        #expect(r.action("newTab")?.shortcuts == [alt])
        #expect(r.isOverridden("newTab"))
        // Saved after JSONStore's short debounce, with the override this table lacks.
        var saved: [String: [KeyChord]] = [:]
        for _ in 0..<40 where saved["newTab"] == nil {
            try await Task.sleep(nanoseconds: 100_000_000)
            saved = (try? JSONDecoder().decode([String: [KeyChord]].self, from: Data(contentsOf: file))) ?? [:]
        }
        #expect(saved["newTab"] == [alt] && saved["gone"] == [Self.chord("q", .control)])

        r.setShortcuts([], for: "closeTab")
        #expect(r.action("closeTab")?.shortcuts == [])
        r.resetShortcuts(for: "closeTab")
        #expect(r.action("closeTab")?.shortcuts == [Self.chord("w", .control)])
        #expect(!r.isOverridden("closeTab"))

        r.resetOverrides()
        #expect(r.actions == KeyBindingDefaults.windows)
        #expect(try JSONDecoder().decode([String: [KeyChord]].self, from: Data(contentsOf: file)).isEmpty)
    }

    /// Caps Lock and the function-key bit don't keep a key from matching.
    @Test func matchingLooksAtTheFourKeys() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let r = Self.registry(KeyBindingDefaults.windows, in: dir)
        #expect(r.action(matching: KeyChord(key: "t", modifiers: KeyChord.Modifiers.control.rawValue | 0x10000))?.id == "newTab")
        #expect(r.action(matching: Self.chord("t", [.control, .shift]))?.id == "reopenClosedTab")
        #expect(r.action(matching: Self.chord(KeyChord.function(5), []))?.id == "reload")
        #expect(r.action(matching: Self.chord(KeyChord.function(5), .control))?.id == "hardReload")
        #expect(r.action(matching: Self.chord("t", [])) == nil)
    }

    @Test func conflictsAndTheirNote() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let r = Self.registry(KeyBindingDefaults.windows, in: dir)
        #expect(r.conflicts(of: r.action("newTab")!).isEmpty)
        #expect(r.conflicts(of: r.action("separateFromSplit")!).isEmpty)
        #expect(ShortcutsList.conflictNote([]) == nil)
        r.setShortcuts([Self.chord("t", .control)], for: "find")
        #expect(r.conflicts(of: r.action("find")!).map(\.id) == ["newTab"])
        #expect(ShortcutsList.conflictNote(r.conflicts(of: r.action("find")!)) == "This shortcut conflicts with another shortcut: New Tab…")
        r.setShortcuts([Self.chord("t", .control)], for: "settings")
        #expect(ShortcutsList.conflictNote(r.conflicts(of: r.action("find")!))
            == "This shortcut conflicts with other shortcuts: New Tab…, Settings…")
    }

    @Test func commandBarCommandsWriteThePlatformsKeys() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let win = Self.registry(KeyBindingDefaults.windows, in: dir).barCommands(display: \.windowsDisplay)
        #expect(!win.contains { $0.id == "findNext" || $0.id == "item1" })
        #expect(win.first { $0.id == "settings" } == CommandBarCommand(id: "settings", name: "Settings…", triggers: ["preferences", "settings"], shortcut: "Ctrl+,"))
        #expect(win.first { $0.id == "separateFromSplit" }?.shortcut == nil)
        let mac = Self.registry(in: dir).barCommands(display: \.display)
        #expect(mac.first { $0.id == "clearCache" } == CommandBarCommand(id: "clearCache", name: "Clear Cache and Refresh", symbol: "trash"))
        #expect(mac.first { $0.id == "newTab" }?.shortcut == "⌘T")
    }

    /// A private window's Enter on Import did nothing (#35's PC test): the row isn't offered there.
    @Test func privateWindowsLeaveOutTheImport() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = Self.registry(KeyBindingDefaults.windows, in: dir)
        #expect(registry.barCommands(display: \.windowsDisplay).contains { $0.id == "importData" })
        let hidden = registry.barCommands(display: \.windowsDisplay, inPrivateWindow: true)
        #expect(!hidden.contains { $0.id == "importData" } && hidden.contains { $0.id == "newTab" })
    }

    // MARK: Shortcuts pane

    @Test func listGroupsByMenuAndFilters() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let r = Self.registry(KeyBindingDefaults.windows, in: dir)
        let all = ShortcutsList.groups(in: r, query: "")
        #expect(all.map(\.title) == ["Cra", "File", "Edit", "View", "Spaces", "Tabs", "Archive", "Window"])  // Window: the Little Window actions
        // Commands outside the menus (Open Extensions, Manage Extensions) stay out, as on the Mac.
        let listed = Set(ShortcutsList.sections.map(\.0))
        #expect(all.reduce(0) { $0 + $1.actions.count } == KeyBindingDefaults.windows.filter { listed.contains($0.section) }.count)
        #expect(!all.flatMap(\.actions).contains { $0.id == "openExtensions" })
        #expect(ShortcutsList.groups(in: r, query: "  SPLIT ").flatMap(\.actions).map(\.id)
            == ["addSplitView", "addRightSplit", "addBottomSplit", "closeSplitPane", "separateFromSplit", "expandSplitPane", "flipSplitOrientation", "nextSplitPane",
                "previousSplitPane"])
        #expect(ShortcutsList.groups(in: r, query: "nothing like this").isEmpty)
        // Search by keys (#374's pane): Windows' Ctrl is the chord's control.
        #expect(ShortcutsList.groups(in: r, query: "ctrl t").flatMap(\.actions).map(\.id) == ["newTab"])
        #expect(ShortcutsList.groups(in: r, query: "Ctrl+Shift+T").flatMap(\.actions).map(\.id) == ["reopenClosedTab"])
        #expect(ShortcutsList.groups(in: r, query: "ctrl shift").isEmpty, "modifiers alone are no chord")
        #expect(ShortcutsList.groups(in: r, query: "", customizedOnly: true).isEmpty)
        #expect(ShortcutsList.groups(in: r, query: "", conflictingOnly: true).isEmpty)
        r.setShortcuts([Self.chord("t", .control)], for: "find")
        #expect(ShortcutsList.groups(in: r, query: "", customizedOnly: true) == [ShortcutsList.Group(title: "Edit", actions: [r.action("find")!])])
        #expect(ShortcutsList.groups(in: r, query: "", conflictingOnly: true).flatMap(\.actions).map(\.id) == ["newTab", "find"])
    }

    // MARK: Windows keys

    @Test(arguments: [
        (KeyChord("t", .control), "Ctrl+T"),
        (KeyChord("t", [.control, .shift]), "Ctrl+Shift+T"),
        (KeyChord(KeyChord.left, [.control, .option]), "Ctrl+Alt+Left"),
        (KeyChord(KeyChord.right, .option), "Alt+Right"),
        (KeyChord(KeyChord.up, [.command, .control, .option, .shift]), "Win+Ctrl+Alt+Shift+Up"),
        (KeyChord(KeyChord.down, []), "Down"),
        (KeyChord(KeyChord.tab, .control), "Ctrl+Tab"),
        (KeyChord(KeyChord.delete, [.control, .shift]), "Ctrl+Shift+Backspace"),
        (KeyChord(KeyChord.function(5), .control), "Ctrl+F5"),
        (KeyChord(KeyChord.function(12), []), "F12"),
        (KeyChord("=", [.control, .shift]), "Ctrl+Shift+="),
        (KeyChord(",", .control), "Ctrl+,"),
        (KeyChord(key: "d", modifiers: KeyChord.Modifiers.control.rawValue | 0x10000), "Ctrl+D"),
    ])
    func windowsDisplay(chord: KeyChord, shown: String) {
        #expect(chord.windowsDisplay == shown)
    }

    @Test func functionKeysAreAppKits() {
        #expect(KeyChord.function(1).unicodeScalars.map(\.value) == [0xF704])
        #expect(KeyChord.function(19).unicodeScalars.map(\.value) == [0xF716])
        #expect(KeyChord(KeyChord.function(3), []).functionNumber == 3)
        #expect(KeyChord("a", []).functionNumber == nil)
        #expect(KeyChord(KeyChord.left, []).functionNumber == nil)
        #expect(KeyChord(KeyChord.function(3), []).display == KeyChord.function(3))
    }

    @Test(arguments: [
        (Int32(0x54), false, false, false, KeyChord("t", [])),                         // T
        (0x54, true, true, false, KeyChord("t", [.control, .shift])),
        (0x31, true, false, false, KeyChord("1", .control)),                          // 1
        (0x63, true, false, false, KeyChord("3", .control)),                          // the keypad's 3
        (0xBB, true, true, false, KeyChord("=", [.control, .shift])),                 // VK_OEM_PLUS
        (0xBD, true, false, false, KeyChord("-", .control)),
        (0xBC, true, false, false, KeyChord(",", .control)),
        (0xBE, false, false, true, KeyChord(".", .option)),
        (0xBF, true, false, false, KeyChord("/", .control)),
        (0xBA, true, false, false, KeyChord(";", .control)),
        (0xDE, true, false, false, KeyChord("'", .control)),
        (0xC0, true, false, false, KeyChord("`", .control)),
        (0xDB, true, false, false, KeyChord("[", .control)),
        (0xDC, true, false, false, KeyChord("\\", .control)),
        (0xDD, true, false, false, KeyChord("]", .control)),
        (0x09, true, true, false, KeyChord(KeyChord.tab, [.control, .shift])),
        (0x25, false, false, true, KeyChord(KeyChord.left, .option)),
        (0x26, true, false, true, KeyChord(KeyChord.up, [.control, .option])),
        (0x27, false, false, true, KeyChord(KeyChord.right, .option)),
        (0x28, false, false, false, KeyChord(KeyChord.down, [])),
        (0x08, true, true, false, KeyChord(KeyChord.delete, [.control, .shift])),
        (0x70, false, false, false, KeyChord(KeyChord.function(1), [])),               // F1
        (0x74, true, false, false, KeyChord(KeyChord.function(5), .control)),         // F5
    ])
    func virtualKeys(vk: Int32, control: Bool, shift: Bool, alt: Bool, chord: KeyChord) {
        #expect(KeyChord(windowsVirtualKey: vk, control: control, shift: shift, alt: alt) == chord)
    }

    @Test func keysNoShortcutUses() {
        for vk: Int32 in [0x10, 0x11, 0x12, 0x1B, 0x0D, 0x20, 0x5B, 0xFF] {   // Shift, Ctrl, Alt, Esc, Enter, Space, Win
            #expect(KeyChord(windowsVirtualKey: vk, control: true, shift: false, alt: false) == nil)
        }
        #expect(KeyChord(windowsVirtualKey: 0x54, control: false, shift: false, alt: false, windows: true) == KeyChord("t", .command))
    }

    /// Recording: a character needs Ctrl, Alt or Win; Tab, the arrows and F-keys don't.
    @Test func recordingNeedsAModifierForCharacters() {
        #expect(KeyChord.recorded(windowsVirtualKey: 0x54, control: false, shift: false, alt: false) == nil)
        #expect(KeyChord.recorded(windowsVirtualKey: 0x54, control: false, shift: true, alt: false) == nil)
        #expect(KeyChord.recorded(windowsVirtualKey: 0x54, control: true, shift: false, alt: false) == KeyChord("t", .control))
        #expect(KeyChord.recorded(windowsVirtualKey: 0x54, control: false, shift: false, alt: true) == KeyChord("t", .option))
        #expect(KeyChord.recorded(windowsVirtualKey: 0x54, control: false, shift: false, alt: false, windows: true) == KeyChord("t", .command))
        #expect(KeyChord.recorded(windowsVirtualKey: 0x72, control: false, shift: false, alt: false) == KeyChord(KeyChord.function(3), []))
        #expect(KeyChord.recorded(windowsVirtualKey: 0x25, control: false, shift: true, alt: false) == KeyChord(KeyChord.left, .shift))
        #expect(KeyChord.recorded(windowsVirtualKey: 0x09, control: false, shift: false, alt: false) == KeyChord(KeyChord.tab, []))
        #expect(KeyChord.recorded(windowsVirtualKey: 0x1B, control: true, shift: false, alt: false) == nil)
        #expect(KeyChord(KeyChord.right, []).isSpecialKey && !KeyChord(KeyChord.delete, []).isSpecialKey)
    }

    /// Backspace and Delete while recording, as on the Mac (#1360): alone or with Shift they remove the shortcut, with
    /// Ctrl, Alt or Win they become it. Esc stops recording whatever is held (Ctrl+Esc is the Start menu).
    @Test func recordingBackspaceAndDeleteOnWindows() {
        for vk: Int32 in [0x08, 0x2E] {
            #expect(KeyChord.recordingStep(windowsVirtualKey: vk, control: false, shift: false, alt: false) == .clear)
            #expect(KeyChord.recordingStep(windowsVirtualKey: vk, control: false, shift: true, alt: false) == .clear)
            #expect(KeyChord.recordingStep(windowsVirtualKey: vk, control: true, shift: false, alt: false) == .record)
            #expect(KeyChord.recordingStep(windowsVirtualKey: vk, control: false, shift: true, alt: true) == .record)
            #expect(KeyChord.recordingStep(windowsVirtualKey: vk, control: false, shift: false, alt: false, windows: true) == .record)
        }
        #expect(KeyChord.recorded(windowsVirtualKey: 0x08, control: true, shift: false, alt: false)?.windowsDisplay == "Ctrl+Backspace")
        #expect(KeyChord.recorded(windowsVirtualKey: 0x2E, control: false, shift: true, alt: true)?.windowsDisplay == "Alt+Shift+Delete")
        #expect(KeyChord.recordingStep(windowsVirtualKey: 0x1B, control: false, shift: false, alt: false) == .cancel)
        #expect(KeyChord.recordingStep(windowsVirtualKey: 0x1B, control: false, shift: true, alt: false) == .cancel)
        #expect(KeyChord.recordingStep(windowsVirtualKey: 0x54, control: true, shift: false, alt: false) == .record)
    }
}
