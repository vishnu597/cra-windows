import Foundation

/// The actions and their default shortcuts on each platform.
public enum KeyBindingDefaults {
    // Arc's defaults, read from Arc 1.168's menu bar on this Mac (see
    // docs/arc-reverse-engineering.md, "Key bindings"). Items Cra doesn't
    // have (Little Arc, Easels, Split View, Capture) are left out.
    public static let mac: [KeyAction] = {
        let cmd: KeyChord.Modifiers = .command
        let cmdShift: KeyChord.Modifiers = [.command, .shift]
        let cmdOpt: KeyChord.Modifiers = [.command, .option]
        let cmdOptShift: KeyChord.Modifiers = [.command, .option, .shift]
        var list: [KeyAction] = [
            // File
            KeyAction(id: "newTab", name: L10n.key("New Tab…"), section: .file, shortcuts: [KeyChord("t", cmd)], triggers: ["new tab"]),
            KeyAction(id: "newWindow", name: L10n.key("New Window"), section: .file, shortcuts: [KeyChord("n", cmd)], inCommandBar: false),
            // Arc: File ▸ Blank Window ⌃⌘N, a window with a sidebar of its own (#220).
            KeyAction(id: "newBlankWindow", name: L10n.key("Blank Window"), section: .file, shortcuts: [KeyChord("n", [.command, .control] as KeyChord.Modifiers)],
                      triggers: ["blank window", "this window"]),
            KeyAction(id: "newIncognitoWindow", name: L10n.key("New Incognito Window"), section: .file, shortcuts: [KeyChord("n", cmdShift)],
                      triggers: ["incognito", "private"]),
            // Arc: File ▸ New Little Arc Window ⌥⌘N.
            KeyAction(id: "newLittleWindow", name: L10n.key("New Little Window"), section: .file, shortcuts: [KeyChord("n", cmdOpt)], triggers: ["little window", "little arc"]),
            KeyAction(id: "reopenClosedTab", name: L10n.key("Restore Last Closed Tab"), section: .file, shortcuts: [KeyChord("t", cmdShift)], triggers: ["reopen", "undo close", "restore"]),
            KeyAction(id: "editURL", name: L10n.key("Open Command Bar"), section: .file, shortcuts: [KeyChord("l", cmd)], triggers: ["url", "address", "command bar"]),
            KeyAction(id: "newFolder", name: L10n.key("New Folder"), section: .file, shortcuts: [], triggers: ["folder"]),
            KeyAction(id: "newSpace", name: L10n.key("New Space…"), section: .file, shortcuts: [], triggers: ["space"]),
            // Arc: File ▸ New Profile, the dialog Set Profile ▸ New Profile… opens (#279).
            KeyAction(id: "newProfile", name: L10n.key("New Profile"), section: .file, shortcuts: [], triggers: ["profile"]),
            // Arc's command bar: New Boost, the open site's boost.
            KeyAction(id: "newBoost", name: L10n.key("New Boost"), section: .none, shortcuts: [], triggers: ["boost", "restyle", "zap"],
                      symbol: "paintbrush.pointed"),
            // Arc: File ▸ New Easel ⌃⇧E.
            KeyAction(id: "newEasel", name: L10n.key("New Easel"), section: .file, shortcuts: [KeyChord("e", [.control, .shift] as KeyChord.Modifiers)],
                      triggers: ["easel", "whiteboard", "canvas", "draw"]),
            KeyAction(id: "closeWindow", name: L10n.key("Close Window"), section: .file, shortcuts: [KeyChord("w", cmdShift)], inCommandBar: false),
            KeyAction(id: "closeTab", name: L10n.key("Close Tab"), section: .file, shortcuts: [KeyChord("w", cmd)], triggers: ["close", "archive tab"]),
            // Not in Arc or Dia: the open tab's whole group (Open folders on cards, TabGroupEdits.groupToClose), listed only
            // while cards are on. No key until one is set.
            KeyAction(id: "closeGroup", name: L10n.key("Close Group"), section: .file, shortcuts: [], triggers: ["close tab group"]),
            // Arc: File ▸ Share…, the system's share list for the page (#279).
            KeyAction(id: "share", name: L10n.key("Share…"), section: .file, shortcuts: [], triggers: ["share", "airdrop"]),
            KeyAction(id: "capturePage", name: L10n.key("Capture…"), section: .file, shortcuts: [KeyChord("2", cmdShift)], triggers: ["capture", "screenshot"]),
            // Arc's gptMessage (#828): no menu item, a shortcut and a command; Settings ▸ Max ▸ ChatGPT in the Command Bar.
            KeyAction(id: ChatGPTCommandBar.actionID, name: ChatGPTCommandBar.actionName, section: .none, shortcuts: [KeyChord("g", cmdOpt)],
                      triggers: ["chatgpt", "ask chatgpt", "gpt"]),
            // Arc: File ▸ Capture Full Page, Save Page As ⇧⌘S.
            KeyAction(id: "captureFullPage", name: L10n.key("Capture Full Page"), section: .file, shortcuts: [], triggers: ["full page", "screenshot"]),
            KeyAction(id: "capturePortrait", name: L10n.key("Capture in Portrait Mode"), section: .file, shortcuts: [], triggers: ["portrait", "mobile screenshot"]),
            KeyAction(id: "savePageAs", name: L10n.key("Save Page As"), section: .file, shortcuts: [KeyChord("s", cmdShift)], triggers: ["save page", "download page"]),
            // Discussion #470 (not in Arc): the page in front as an app of its own, with a window and a Dock icon.
            KeyAction(id: "installApp", name: L10n.key("Install Page as App…"), section: .file, shortcuts: [],
                      triggers: ["install app", "add to dock", "web app", "create shortcut"]),
            // Cra's own (Max ▸ Notify Me, after Safari's): Cra checks the page on a schedule and says when what you described
            // shows up. No menu item (Arc's File menu is pinned, #279): the command bar and a tab's menu offer it, only
            // while that setting is on and the page can be watched (PageWatchCommand).
            KeyAction(id: "notifyMe", name: L10n.key("Notify Me When This Page Changes…"), section: .none, shortcuts: [],
                      triggers: ["notify", "watch", "monitor", "alert", "track page"], symbol: "bell.badge"),
            KeyAction(id: "print", name: L10n.key("Print"), section: .file, shortcuts: [KeyChord("p", cmd)]),
            // Edit
            KeyAction(id: "copyURL", name: L10n.key("Copy URL"), section: .edit, shortcuts: [KeyChord("c", cmdShift)], triggers: ["copy link"]),
            KeyAction(id: "copyURLMarkdown", name: L10n.key("Copy URL as Markdown"), section: .edit, shortcuts: [KeyChord("c", cmdOptShift)], triggers: ["markdown"]),
            // Arc: Edit ▸ Copy URL as Quote ⌃⇧⌘C, the selection with a link to it.
            KeyAction(id: "copyURLQuote", name: L10n.key("Copy URL as Quote"), section: .edit, shortcuts: [KeyChord("c", [.command, .shift, .control] as KeyChord.Modifiers)], triggers: ["quote", "highlight"]),
            // Arc 2023's "paste clipboard as new tab" ⌥⌘V, which Arc dropped in March 2024; kept here (#610).
            KeyAction(id: "pasteAndGo", name: L10n.key("Paste and Go"), section: .edit, shortcuts: [KeyChord("v", cmdOpt)],
                      triggers: ["paste and go", "paste clipboard", "open clipboard"]),
            KeyAction(id: "find", name: L10n.key("Find…"), section: .edit, shortcuts: [KeyChord("f", cmd)], triggers: ["find", "search page"]),
            KeyAction(id: "findNext", name: L10n.key("Find Next"), section: .edit, shortcuts: [KeyChord("g", cmd)], inCommandBar: false),
            KeyAction(id: "findPrevious", name: L10n.key("Find Previous"), section: .edit, shortcuts: [KeyChord("g", cmdShift)], inCommandBar: false),
            // Arc: Edit ▸ Find ▸ Use Selection to Find (no key: ⌘E opens extensions) and Jump to Selection ⌘J.
            KeyAction(id: "useSelectionForFind", name: L10n.key("Use Selection to Find"), section: .edit, shortcuts: [], inCommandBar: false),
            KeyAction(id: "jumpToSelection", name: L10n.key("Jump to Selection"), section: .edit, shortcuts: [KeyChord("j", cmd)], inCommandBar: false),
            // View
            KeyAction(id: "toggleSidebar", name: L10n.key("Hide Sidebar"), section: .view, shortcuts: [KeyChord("s", cmd)], triggers: ["sidebar", "hide sidebar", "show sidebar"]),
            KeyAction(id: "toggleToolbar", name: L10n.key("Hide Toolbar"), section: .view, shortcuts: [KeyChord("d", cmdShift)], triggers: ["toolbar"]),
            // Arc: View ▸ Appearance ("Websites, Easels, and Notes will use:"), which turns Arc itself too.
            // Names, aliases and symbols are Arc's command bar entries for those items (#362).
            KeyAction(id: "appearanceAutomatic", name: L10n.key("Switch to Automatic Appearance"), section: .none, shortcuts: [],
                      triggers: ["switch automatic mode", "automatic mode", "system appearance", "website appearance"], symbol: "sparkles"),
            KeyAction(id: "appearanceLight", name: L10n.key("Switch to Light Mode"), section: .none, shortcuts: [],
                      triggers: ["switch light mode", "light mode", "light websites"], symbol: "sun.max"),
            KeyAction(id: "appearanceDark", name: L10n.key("Switch to Dark Mode"), section: .none, shortcuts: [],
                      triggers: ["switch dark mode", "dark mode", "night mode", "dark websites"], symbol: "moon.stars.fill"),
            // Settings ▸ General ▸ Pages ▸ Dark websites and the Site Control Center's Dark Website row (#1529), by their names.
            KeyAction(id: "toggleDarkWebsites", name: L10n.key("Dark Websites"), section: .view, shortcuts: [],
                      triggers: ["dark websites", "adaptive dark mode", "darken websites", "force dark"], symbol: "moon.fill"),
            KeyAction(id: "toggleDarkWebsiteForSite", name: L10n.key("Dark Website for This Site"), section: .view, shortcuts: [],
                      triggers: ["dark website for this site", "adaptive dark mode for this site", "keep site light"], symbol: "moon.circle"),
            // Arc: View ▸ Collapse Pinned Tabs / Expand Pinned Tabs.
            KeyAction(id: "collapsePinned", name: L10n.key("Collapse Pinned Tabs"), section: .view, shortcuts: [], triggers: ["collapse pinned", "expand pinned"]),
            // Not in Arc (#1202, Victor's call; Arc Search's Reader on the iPhone): the page's article alone, over the page.
            // ⌥⌘R, R for Reader: free in Cra and in Arc; ⇧⌘R is Force Refresh, as in Arc.
            KeyAction(id: "readerMode", name: L10n.key("Show Reader"), section: .view, shortcuts: [KeyChord("r", cmdOpt)],
                      triggers: ["reader", "reader mode", "reading mode", "reader view", "article", "read"], symbol: "doc.plaintext"),
            KeyAction(id: "stop", name: L10n.key("Stop Loading"), section: .view, shortcuts: [KeyChord(".", cmd)], inCommandBar: false),
            // Arc's View ▸ Exit (#1512): no menu row here, whose ⎋ would come before the page's; a Peek and the window's
            // full screen read its keys (ExitShortcut).
            KeyAction(id: ExitShortcut.id, name: ExitShortcut.name, section: .none, shortcuts: [ExitShortcut.defaultChord],
                      triggers: ExitShortcut.triggers, inCommandBar: false),
            KeyAction(id: "reload", name: L10n.key("Refresh the Page"), section: .view, shortcuts: [KeyChord("r", cmd)], triggers: ["refresh", "reload"]),
            KeyAction(id: "hardReload", name: L10n.key("Force Refresh the Page"), section: .view, shortcuts: [KeyChord("r", cmdShift)]),
            // Arc's command bar (1.171): "clear" lists both, cache first, with a trash glyph.
            KeyAction(id: "clearCache", name: L10n.key("Clear Cache and Refresh"), section: .view, shortcuts: [], symbol: "trash"),
            KeyAction(id: "clearCookies", name: L10n.key("Clear Cookies and Refresh"), section: .view, shortcuts: [], symbol: "trash"),
            // Cra's (#853): everything this site keeps (storage, IndexedDB, service workers, cookies), then a reload
            // past the cache. After Arc's two, so "clear" still lists Clear Cache first.
            KeyAction(id: "clearSiteData", name: L10n.key("Clear Site Data and Refresh"), section: .view, shortcuts: [],
                      triggers: ["clear storage", "clear local storage", "reset site", "site data"], symbol: "trash"),
            // The profile's saved passwords, on the site the window shows (#905): ⌥⌘P, P for Passwords (free in Cra and
            // in Chrome; Victor chose a key of its own, 28 Nov).
            // Arc 1.177 calls it Manage Passwords and finds it by "manage passwords" (#1543).
            KeyAction(id: "openPasswords", name: L10n.key("Open Passwords"), section: .none, shortcuts: [KeyChord("p", cmdOpt)],
                      triggers: ["passwords", "manage passwords", "password manager", "saved passwords", "logins", "keychain"],
                      symbol: "key.fill"),
            // Arc: View ▸ Developer ▸ "Turn on/off Developer Mode for this site" (⌃D).
            KeyAction(id: "toggleDeveloperMode", name: L10n.key("Toggle Developer Mode for this Site"), section: .view, shortcuts: [KeyChord("d", KeyChord.Modifiers.control)], triggers: ["developer mode", "dev mode"]),
            KeyAction(id: "resetZoom", name: L10n.key("Zoom to Actual Size"), section: .view, shortcuts: [KeyChord("0", cmd)], triggers: ["reset zoom"]),
            KeyAction(id: "zoomIn", name: L10n.key("Zoom In"), section: .view, shortcuts: [KeyChord("=", cmd), KeyChord("=", cmdShift)]),
            KeyAction(id: "zoomOut", name: L10n.key("Zoom Out"), section: .view, shortcuts: [KeyChord("-", cmd)]),
            // Arc: View ▸ Developer ▸ Allow JavaScript from Apple Events (AppleScript's `execute`).
            KeyAction(id: "allowAppleEventsJavaScript", name: L10n.key("Allow JavaScript from Apple Events"), section: .none, shortcuts: [],
                      triggers: ["applescript", "apple events"], inCommandBar: false),
            KeyAction(id: "viewSource", name: L10n.key("View Source"), section: .view, shortcuts: [KeyChord("u", cmdOpt)]),
            KeyAction(id: "devTools", name: L10n.key("Developer Tools"), section: .view, shortcuts: [KeyChord("i", cmdOpt), KeyChord(KeyChord.f12, [] as KeyChord.Modifiers)], triggers: ["devtools", "inspect", "console"]),
            KeyAction(id: "inspectElement", name: L10n.key("Inspect Elements"), section: .view, shortcuts: [KeyChord("c", cmdOpt)], inCommandBar: false),
            KeyAction(id: "jsConsole", name: L10n.key("JavaScript Console"), section: .view, shortcuts: [KeyChord("j", cmdOpt)], inCommandBar: false),
            // Arc: Extensions ▸ Picture in Picture (no shortcut); "Open Picture in Picture" in the command bar.
            // Arc: View ▸ Cast; Help ▸ Troubleshooting ▸ Open Task Manager. Chrome's own.
            KeyAction(id: "cast", name: L10n.key("Cast…"), section: .view, shortcuts: [], triggers: ["cast", "chromecast", "airplay"]),
            KeyAction(id: "taskManager", name: L10n.key("Open Task Manager"), section: .help, shortcuts: [], triggers: ["task manager", "memory", "processes"]),
            KeyAction(id: "pictureInPicture", name: L10n.key("Picture in Picture"), section: .view, shortcuts: [], triggers: ["pip", "picture in picture", "pop out", "popout", "video"]),
            // Arc: View ▸ Add Split View ⌃⇧=, Close this Split Pane ⌃⇧-, Separate Page from Split View, Expand Current Split.
            KeyAction(id: "addSplitView", name: L10n.key("Add Split View"), section: .view, shortcuts: [KeyChord("=", [.control, .shift] as KeyChord.Modifiers)], triggers: ["split", "split view", "add split"]),
            // Arc's command bar has both, with no keys; ⇧⌘↑ and ⇧⌘↓ are Cra's. A page's text field gets them first
            // (ShortcutPriority.pageFieldFirst), so it keeps them for selecting to its start and end.
            KeyAction(id: "addRightSplit", name: L10n.key("Add Right Split"), section: .view, shortcuts: [KeyChord(KeyChord.up, cmdShift)], triggers: ["right split", "split right", "split horizontally"]),
            KeyAction(id: "addBottomSplit", name: L10n.key("Add Bottom Split"), section: .view, shortcuts: [KeyChord(KeyChord.down, cmdShift)], triggers: ["bottom split", "split down", "split vertically"]),
            KeyAction(id: "closeSplitPane", name: L10n.key("Close this Split Pane"), section: .view, shortcuts: [KeyChord("-", [.control, .shift] as KeyChord.Modifiers)], triggers: ["close split", "close pane"]),
            KeyAction(id: "separateFromSplit", name: L10n.key("Separate Page from Split View"), section: .view, shortcuts: [], triggers: ["separate", "unsplit"]),
            // Arc 1.172: View ▸ Expand Current Split (expandSplitViewPane), no shortcut; the command bar
            // finds it by "Expand; Expand Split View; Maximize" (MainMenu.nib).
            KeyAction(id: "expandSplitPane", name: L10n.key("Expand Current Split"), section: .view, shortcuts: [], triggers: ["expand", "expand split view", "maximize"]),
            KeyAction(id: "flipSplitOrientation", name: L10n.key("Flip Split View Orientation"), section: .view, shortcuts: [], triggers: ["vertical split", "horizontal split", "flip split"]),
            KeyAction(id: "nextSplitPane", name: L10n.key("Switch to Next Split View"), section: .view, shortcuts: [], inCommandBar: false),
            KeyAction(id: "previousSplitPane", name: L10n.key("Switch to Previous Split View"), section: .view, shortcuts: [], inCommandBar: false),
            // Not in Arc: the focus by direction (SplitPaneFocus).
            KeyAction(id: "focusPaneLeft", name: L10n.key("Focus Pane Left"), section: .view, shortcuts: [KeyChord(KeyChord.left, [.control, .command] as KeyChord.Modifiers)], inCommandBar: false),
            KeyAction(id: "focusPaneRight", name: L10n.key("Focus Pane Right"), section: .view, shortcuts: [KeyChord(KeyChord.right, [.control, .command] as KeyChord.Modifiers)], inCommandBar: false),
            KeyAction(id: "focusPaneUp", name: L10n.key("Focus Pane Up"), section: .view, shortcuts: [KeyChord(KeyChord.up, [.control, .command] as KeyChord.Modifiers)], inCommandBar: false),
            KeyAction(id: "focusPaneDown", name: L10n.key("Focus Pane Down"), section: .view, shortcuts: [KeyChord(KeyChord.down, [.control, .command] as KeyChord.Modifiers)], inCommandBar: false),
            // Spaces
            KeyAction(id: "nextSpace", name: L10n.key("Next Space"), section: .spaces, shortcuts: [KeyChord(KeyChord.right, cmdOpt)], inCommandBar: false),
            KeyAction(id: "previousSpace", name: L10n.key("Previous Space"), section: .spaces, shortcuts: [KeyChord(KeyChord.left, cmdOpt)], inCommandBar: false),
            // Arc's Spaces menu (Arc 1.171 over AX): Edit Theme… and Rename Space, where Cra had one Edit Space… sheet. Edit
            // Theme… keeps that sheet's words, so "emoji" and "edit space" still find the way in.
            KeyAction(id: "editTheme", name: L10n.key("Edit Theme…"), section: .spaces, shortcuts: [], triggers: ["theme", "color", "emoji", "edit space"]),
            KeyAction(id: "renameSpace", name: L10n.key("Rename Space"), section: .spaces, shortcuts: [], triggers: ["rename space", "space name", "edit space"]),
            KeyAction(id: "changeProfile", name: L10n.key("Change Profile"), section: .spaces, shortcuts: [], triggers: ["profile", "change profile", "set profile"]),
            KeyAction(id: "deleteSpace", name: L10n.key("Delete Space…"), section: .spaces, shortcuts: [], triggers: ["delete space", "remove space"]),
            KeyAction(id: "manageSpaces", name: L10n.key("Manage Spaces…"), section: .spaces, shortcuts: [], triggers: ["manage spaces", "reorder spaces"]),
            // Tabs
            KeyAction(id: "pinTab", name: L10n.key("Pin/Unpin Tab"), section: .tabs, shortcuts: [KeyChord("d", cmd)], triggers: ["pin", "unpin"]),
            // Arc: Next Tab ⌥⌘↓ and ⌘}, Previous Tab ⌥⌘↑ and ⌘{ (Settings ▸ Shortcuts).
            KeyAction(id: "nextTab", name: L10n.key("Next Tab"), section: .tabs, shortcuts: [KeyChord(KeyChord.down, cmdOpt), KeyChord("]", cmdShift)], inCommandBar: false),
            KeyAction(id: "previousTab", name: L10n.key("Previous Tab"), section: .tabs, shortcuts: [KeyChord(KeyChord.up, cmdOpt), KeyChord("[", cmdShift)], inCommandBar: false),
            // Arc: Tabs ▸ Reveal Tab in Sidebar; Reveal Current Tab ⌃Space.
            KeyAction(id: "revealTab", name: L10n.key("Reveal Tab in Sidebar"), section: .tabs, shortcuts: [KeyChord(KeyChord.space, KeyChord.Modifiers.control)], triggers: ["reveal", "find tab"]),
            KeyAction(id: "recentTab", name: L10n.key("Next Recent Tab"), section: .tabs, shortcuts: [KeyChord(KeyChord.tab, KeyChord.Modifiers.control)], inCommandBar: false),
            KeyAction(id: "recentTabBackward", name: L10n.key("Previous Recent Tab"), section: .tabs, shortcuts: [KeyChord(KeyChord.tab, [.control, .shift] as KeyChord.Modifiers)], inCommandBar: false),
            // Not in Arc (#467): the same switcher over every space's tabs.
            KeyAction(id: "recentTabAllSpaces", name: L10n.key("Next Recent Tab in All Spaces"), section: .tabs,
                      shortcuts: [KeyChord(KeyChord.tab, [.control, .option] as KeyChord.Modifiers)], inCommandBar: false),
            KeyAction(id: "recentTabAllSpacesBackward", name: L10n.key("Previous Recent Tab in All Spaces"), section: .tabs,
                      shortcuts: [KeyChord(KeyChord.tab, [.control, .option, .shift] as KeyChord.Modifiers)], inCommandBar: false),
            KeyAction(id: "clearToday", name: L10n.key("Clear Today"), section: .tabs, shortcuts: [KeyChord("k", cmdShift)], triggers: ["clear", "tidy"]),
            KeyAction(id: "favoriteTab", name: L10n.key("Add to Favorites"), section: .tabs, shortcuts: [], triggers: ["favorite", "top app"]),
            // Arc's Join Meeting ⌃⌘J (Settings ▸ Shortcuts; the command bar's "Join next video conference"):
            // the call from a Calendar favorite's Live Calendar.
            KeyAction(id: "joinNextMeeting", name: L10n.key("Join Meeting"), section: .none, shortcuts: [KeyChord("j", [.control, .command] as KeyChord.Modifiers)],
                      triggers: ["join", "meeting", "video call", "join next video conference"]),
            KeyAction(id: "renameTab", name: L10n.key("Rename Tab…"), section: .tabs, shortcuts: [], triggers: ["rename"]),
            KeyAction(id: "duplicateTab", name: L10n.key("Duplicate Tab"), section: .tabs, shortcuts: [], triggers: ["duplicate"]),
            // Arc's ⌥⌘-click on a sidebar tab, which Cra keeps for picking (#922): no key until one is set (#2161).
            KeyAction(id: OpenTabInLittleWindow.action, name: OpenTabInLittleWindow.name, section: .tabs, shortcuts: [],
                      triggers: ["open in little window", "little window tab"]),
            // Dia's New Group with Tab (Open folders on cards, TabGroupEdits), listed only while cards are on. No key: Dia's
            // ⌃⌘N is Arc's Blank Window here, so a person gives it one in Settings ▸ Shortcuts.
            KeyAction(id: "newGroupWithTab", name: L10n.key("New Group with Tab"), section: .none, shortcuts: [], triggers: ["new group", "group tab"]),
            // Dia's New Tab in Group ⌥⌘T: ⌘T's bar for the open tab's group, or with cards off its folder, a pinned one too.
            KeyAction(id: "newTabInGroup", name: L10n.key("New Tab in Group"), section: .none, shortcuts: [KeyChord("t", cmdOpt)],
                      triggers: ["tab in group", "tab in folder"]),
            KeyAction(id: "resetTab", name: L10n.key("Reset Pinned Tab"), section: .tabs, shortcuts: [], triggers: ["reset", "home"]),
            KeyAction(id: "muteTab", name: L10n.key("Mute / Unmute Tab"), section: .tabs, shortcuts: [], triggers: ["mute"]),
            // Not in Arc (Zen's Unload Tab; asked on X, Victor 5 Dec 2026): the open tab's page closes now (TabUnload).
            KeyAction(id: "unloadTab", name: L10n.key("Unload Tab"), section: .none, shortcuts: [],
                      triggers: ["unload", "sleep", "free memory", "discard"], symbol: "moon.zzz"),
            // Not in Arc (#438): pauses what plays in every loaded page; also AppleScript's `pause media`.
            KeyAction(id: "pauseAllMedia", name: L10n.key("Pause All Media"), section: .none, shortcuts: [],
                      triggers: ["pause", "pause all", "stop music", "stop video", "media", "silence"], symbol: "pause.fill"),
            KeyAction(id: "resetSpaceTabs", name: L10n.key("Reset all tabs in this Space"), section: .tabs, shortcuts: [], triggers: ["reset all", "reset pinned"]),
            // Arc lists these in Settings ▸ Shortcuts and the command bar only.
            KeyAction(id: "collapseAllFolders", name: L10n.key("Collapse All Folders"), section: .none, shortcuts: [], triggers: ["collapse folders", "close folders"]),
            KeyAction(id: "expandAllFolders", name: L10n.key("Expand All Folders"), section: .none, shortcuts: [], triggers: ["expand folders", "open folders"]),
            KeyAction(id: "manageExtensions", name: L10n.key("Manage Extensions…"), section: .none, shortcuts: [], triggers: ["manage extensions", "chrome extensions"], symbol: "puzzlepiece.extension"),
            KeyAction(id: "openExtensions", name: L10n.key("Open Extensions"), section: .none, shortcuts: [KeyChord("e", cmd)], triggers: ["extensions", "site controls"]),
            // Archive
            KeyAction(id: "goBack", name: L10n.key("Go Back"), section: .archive, shortcuts: [KeyChord("[", cmd), KeyChord(KeyChord.left, cmd)]),
            KeyAction(id: "goForward", name: L10n.key("Go Forward"), section: .archive, shortcuts: [KeyChord("]", cmd), KeyChord(KeyChord.right, cmd)]),
            // Arc: Archive ▸ View History ⌘Y, Chromium's History page for the space's profile (#590, HistoryPage).
            KeyAction(id: HistoryPage.action, name: L10n.key("View History"), section: .archive, shortcuts: [KeyChord("y", cmd)], triggers: HistoryPage.triggers),
            // Arc: Archive ▸ View Archive…, Clear Archive.
            KeyAction(id: "showArchive", name: L10n.key("View Archive…"), section: .archive, shortcuts: [], triggers: ["archive", "archived tabs", "closed tabs"]),
            KeyAction(id: "clearArchive", name: L10n.key("Clear Archive"), section: .archive, shortcuts: [], triggers: ["clear archive"], symbol: "trash"),
            // Window
            KeyAction(id: "openLibrary", name: L10n.key("Open Library…"), section: .window, shortcuts: [KeyChord("l", cmdShift)], triggers: ["library"]),
            KeyAction(id: "viewDownloads", name: L10n.key("View Downloads…"), section: .window, shortcuts: [KeyChord("j", cmdShift)], triggers: ["downloads"]),
            // Arc: Window ▸ View Boosts….
            KeyAction(id: "viewBoosts", name: L10n.key("View Boosts…"), section: .window, shortcuts: [], triggers: ["boosts"]),
            // Arc: Window ▸ View Easels….
            KeyAction(id: "viewEasels", name: L10n.key("View Easels…"), section: .window, shortcuts: [], triggers: ["easels"]),
            // Arc: Window ▸ View Media….
            KeyAction(id: "viewMedia", name: L10n.key("View Media…"), section: .window, shortcuts: [], triggers: ["media", "screenshots", "photos"]),
            // Arc: Window ▸ Stay On Top.
            KeyAction(id: "stayOnTop", name: L10n.key("Stay On Top"), section: .window, shortcuts: [], triggers: ["stay on top", "float", "always on top", "pin window"]),
            // Arc's Tabs ▸ "Open Little Arc or Peek in" (openTabIn), the Little Arc's "Open in <space>" button;
            // the menu row reads "Open in <space>" (TabsMenu).
            KeyAction(id: "promoteLittleWindow", name: TabsMenu.openInName, section: .tabs, shortcuts: [KeyChord("o", cmd)], inCommandBar: false),
            // Arc: Show Little Arc "Open In" Menu ⇧⌘O.
            KeyAction(id: "littleWindowOpenInMenu", name: L10n.key("Show Little Window “Open In” Menu"), section: .window,
                      shortcuts: [KeyChord("o", cmdShift)], inCommandBar: false),
            KeyAction(id: "closeLittleWindows", name: L10n.key("Close Little Windows"), section: .window, shortcuts: [], triggers: ["close little"]),
            // App
            KeyAction(id: "settings", name: L10n.key("Settings…"), section: .app, shortcuts: [KeyChord(",", cmd)], triggers: ["preferences", "settings"]),
            KeyAction(id: "quickActions", name: L10n.key("Quick Actions…"), section: .none, shortcuts: [],
                      triggers: ["manage quick actions", "aliases", "url aliases"], symbol: "bolt.fill"),
            // Not in Arc (Duro on Discord, 23 Dec 2026): one's own ad block filters, ready to type in (AdBlockFilters).
            KeyAction(id: "editAdBlockFilters", name: L10n.key("Edit Ad Block Filters…"), section: .none, shortcuts: [],
                      triggers: ["adblock", "ad block", "adblocker", "block ads", "block list", "blocklist", "filter list", "my filters",
                                 "custom filters"], symbol: "hand.raised"),
            // Arc's app menu: Share Arc, its "Share Arc with a friend" sheet (AppMenu, ShareCra).
            KeyAction(id: "shareCra", name: ShareCra.menuTitle, section: .app, shortcuts: [],
                      triggers: ["share cra", "invite", "invite a friend", "gift", "tell a friend", "refer a friend", "share with a friend"],
                      symbol: "gift"),
            // Arc's app menu shows ⌘♡ beside it, a glyph no key types (see buildMenus).
            KeyAction(id: "setDefaultBrowser", name: L10n.key("Set as Default Browser"), section: .app, shortcuts: [], triggers: ["default browser"]),
            KeyAction(id: "importData", name: L10n.key("Import from Arc or Dia…"), section: .app, shortcuts: [], triggers: ["import", "arc", "dia"]),
            // Not in Arc: Settings ▸ AI ▸ Agents, where Claude, Codex, Cursor and the others get Cra with one click (1 Dec 2026).
            KeyAction(id: "connectAgent", name: L10n.key("Connect an Agent…"), section: .app, shortcuts: [],
                      triggers: ["agent", "agents", "mcp", "claude", "claude code", "codex", "cursor", "ai agent"],
                      symbol: "cursorarrow.motionlines"),
            KeyAction(id: "rebuildArcProfiles", name: L10n.key("Rebuild Profiles from Arc…"), section: .app, shortcuts: [], triggers: ["profiles", "arc profiles"]),
            // Chrome's app menu item and key; Arc has neither, only Settings ▸ Profiles ▸ Clear Browsing Data.
            KeyAction(id: "clearBrowsingData", name: L10n.key("Clear Browsing Data…"), section: .app, shortcuts: [KeyChord(KeyChord.delete, cmdShift)],
                      triggers: ["clear history", "delete history", "clear browsing data", "delete browsing data"], symbol: "trash"),
            // Arc's Translate bubble item "Language Settings": Chromium's page, in the space's profile (#209).
            KeyAction(id: "languageSettings", name: L10n.key("Language Settings"), section: .app, shortcuts: [],
                      triggers: ["language", "languages", "preferred language", "accept language"], symbol: "globe"),
            KeyAction(id: "checkForUpdates", name: L10n.key("Check for Updates…"), section: .app, shortcuts: [],
                      triggers: ["update", "upgrade", "new version"], symbol: "arrow.down.circle"),
            // Arc: Help ▸ Essential Keyboard Shortcuts.
            KeyAction(id: "essentialShortcuts", name: L10n.key("Essential Keyboard Shortcuts"), section: .help, shortcuts: [],
                      triggers: ["shortcuts", "keyboard shortcuts", "hotkeys"], symbol: "keyboard"),
            // Arc's Release Notes row and its command-bar keywords (MainMenu.nib, resourcesReleaseNotes, #1025).
            KeyAction(id: "releaseNotes", name: L10n.key("Release Notes"), section: .help, shortcuts: [],
                      triggers: ["release notes", "changelog", "whats new", "what's new", "cra updates"], symbol: "clock"),
            // Arc: Help ▸ Troubleshooting ▸ Reveal Arc Data, Copy Arc Info.
            KeyAction(id: "revealData", name: L10n.key("Reveal Cra Data"), section: .help, shortcuts: [], triggers: ["data folder", "reveal data"]),
            KeyAction(id: "copyAppInfo", name: L10n.key("Copy Cra Info"), section: .help, shortcuts: [], triggers: ["version", "copy info"]),
        ]
        // Arc: Switch to Split View 1–4 (⌃⇧1…4), the panes of the open split.
        for n in 1...4 {
            list.append(KeyAction(id: "splitPane\(n)", name: L10n.key("Switch to Split View \(n)"), section: .none,
                                  shortcuts: [KeyChord("\(n)", [.control, .shift] as KeyChord.Modifiers)], inCommandBar: false))
        }
        for n in 1...9 {
            // Arc: ⌘9 is "Go to last Sidebar Item", as in Chrome.
            list.append(KeyAction(id: "item\(n)", name: n == 9 ? L10n.key("Go to Last Tab") : L10n.key("Go to Tab \(n)"), section: .tabs,
                                  shortcuts: [KeyChord("\(n)", cmd)], triggers: ["\(n). tab", "\(n). item"], inCommandBar: false))
            list.append(KeyAction(id: "space\(n)", name: L10n.key("Go to Space \(n)"), section: .spaces,
                                  shortcuts: [KeyChord("\(n)", KeyChord.Modifiers.control)], inCommandBar: false))
        }
        // Arc has no default for this (its command bar's "Move to Today in <space>" has no key);
        // ⌃⌘N adds ⌘ to Go to Space N (#86). Neither Arc nor macOS binds ⌃⌘1–9.
        for n in 1...9 {
            list.append(KeyAction(id: "moveTabToSpace\(n)", name: L10n.key("Move Tab to Space \(n)"), section: .spaces,
                                  shortcuts: [KeyChord("\(n)", [.command, .control] as KeyChord.Modifiers)], inCommandBar: false))
        }
        return list
    }()

    /// Windows' table: the Mac's actions the Windows app has so far, in the Mac's order, with
    /// Windows' keys. On Windows a chord's `.control` bit is Ctrl and `.option` is Alt (the keys
    /// the bits are named after); `.command` would be the Windows key, which no default uses.
    /// ⌘ becomes Ctrl, and where that collides or Windows has its own convention the key is
    /// Chrome's on Windows: Alt+Left and Right go back and forward, Ctrl+Tab cycles tabs in
    /// sidebar order (Windows has no tab switcher yet), F3 and F5 keep their meaning. Spaces take
    /// Arc for Windows' keys: Ctrl+Alt+Left and Right page them, Alt+1–9 go to one (Ctrl+1–9 is
    /// already Go to Tab, as in Chrome).
    public static let windows: [KeyAction] = mac.compactMap { action in
        let id = windowsActionID(forMac: action.id)
        guard let keys = windowsShortcuts[id] else { return nil }
        let text = windowsText[id]
        return KeyAction(id: id, name: text?.name ?? action.name, section: action.section, shortcuts: keys,
                         triggers: text?.triggers ?? action.triggers,
                         inCommandBar: action.inCommandBar || windowsCommandBarAdds.contains(id), symbol: action.symbol)
    }

    /// Windows keeps its existing theme-editor handler and saved shortcut ID after the Mac splits
    /// Edit Space into Edit Theme and Rename Space. Unimplemented Mac commands remain absent.
    public static func windowsActionID(forMac id: String) -> String {
        id == "editTheme" ? "editSpace" : id
    }

    /// Commands that do more or less on Windows than on the Mac, named for what they do there.
    public static let windowsText: [String: (name: String, description: String, triggers: [String])] = [
        "editSpace": ("Edit Space…", "Open the current space's theme editor.", ["theme", "color", "emoji", "edit space"]),
        // No Dia on Windows; the Chromium browsers come over too.
        "importData": ("Import from Another Browser…", "Bring spaces, bookmarks, open tabs, passwords and sign-ins over from Arc, Chrome, Edge or another browser.",
                       ["import", "arc", "chrome", "edge"]),
        // The Mac opens Chromium's History page (#590, HistoryPage); Windows' Ctrl+H still opens
        // the Library's Archived Tabs.
        "viewArchive": ("View History", "Open the archive of closed tabs.", ["archive", "history", "closed tabs"]),
        // The Mac names it Show or Hide Toolbar as the View menu opens; Windows' command bar has one name.
        // Windows stages the sign-ins for the next start instead of restarting, and leaves extensions
        // loading in every profile (stock CEF).
        "rebuildArcProfiles": ("Rebuild Profiles from Arc…", "Put spaces imported from Arc back on their Arc profiles, with their sign-ins.",
                               ["profiles", "arc profiles"]),
        // Stock CEF has no per-site Adaptive Dark Mode: the command keeps a site light, or dark again, while
        // Dark websites is on (AppSettings.toggleDarkWebsiteWithoutAdaptive).
        "toggleDarkWebsiteForSite": ("Dark Website for This Site", "Keep the current site light while Dark websites draws pages dark, or draw it dark again.",
                                     ["dark website for this site", "adaptive dark mode for this site", "keep site light"]),
        "toggleToolbar": ("Toggle Toolbar", "Show or hide the toolbar above the page.", ["toolbar", "address bar"]),
    ]

    /// The Mac's menu-bar-only commands (Edit ▸ Find's) that Windows lists in its command bar:
    /// Windows has no menu bar, and their Mac keys (⌘E, ⌘J) are Open Extensions and the
    /// Library's Downloads here, so the bar is the way to reach them.
    public static let windowsCommandBarAdds: Set<String> = ["useSelectionForFind", "jumpToSelection"]

    /// Commands a private window's command bar leaves out: an import adds spaces and sign-ins to
    /// the normal windows, which a private window doesn't show or use, and Manage Spaces shows
    /// those spaces (the Mac turns it off in a standalone window).
    public static let hiddenInPrivateWindows: Set<String> = ["importData", "manageSpaces"]

    /// Action id to Windows' default shortcuts. An action joins when the Windows app performs it.
    public static let windowsShortcuts: [String: [KeyChord]] = {
        let ctrl: KeyChord.Modifiers = .control
        let ctrlShift: KeyChord.Modifiers = [.control, .shift]
        let ctrlAlt: KeyChord.Modifiers = [.control, .option]
        let alt: KeyChord.Modifiers = .option
        var table: [String: [KeyChord]] = [
            "newTab": [KeyChord("t", ctrl)],
            "newWindow": [KeyChord("n", ctrl)],
            "newIncognitoWindow": [KeyChord("n", ctrlShift)],
            // Arc's Blank Window, from the command bar: the Mac's ⌃⌘N would be Ctrl+Win+N, and Ctrl+Alt+N
            // is New Little Window here.
            "newBlankWindow": [],
            "closeWindow": [KeyChord("w", ctrlShift)],
            "reopenClosedTab": [KeyChord("t", ctrlShift)],
            "editURL": [KeyChord("l", ctrl)],
            "closeTab": [KeyChord("w", ctrl)],
            "closeGroup": [],
            "capturePage": [KeyChord("2", ctrlShift)],
            // The Mac has no key for it either.
            "captureFullPage": [],
            "capturePortrait": [],
            "copyURL": [KeyChord("c", ctrlShift)],
            "copyURLMarkdown": [KeyChord("c", [.control, .option, .shift] as KeyChord.Modifiers)],
            // The Mac's ⌃⇧⌘C has no Windows counterpart left (Ctrl+Alt+Shift+C is Markdown).
            "copyURLQuote": [],
            // Edit ▸ Paste and Go, from the command bar: the Mac's ⌥⌘V would be Ctrl+Alt+V, which
            // is AltGr+V and types a letter on many keyboards.
            "pasteAndGo": [],
            "find": [KeyChord("f", ctrl)],
            "findNext": [KeyChord("g", ctrl), KeyChord(KeyChord.function(3), [] as KeyChord.Modifiers)],
            "findPrevious": [KeyChord("g", ctrlShift), KeyChord(KeyChord.function(3), KeyChord.Modifiers.shift)],
            // Edit ▸ Find's Use Selection to Find and Jump to Selection, from the command bar: the
            // Mac's ⌘E and ⌘J are Open Extensions and Downloads (Ctrl+E, Ctrl+J) here.
            "useSelectionForFind": [],
            "jumpToSelection": [],
            // The Mac's ⇧⌘S, and Chrome's Ctrl+S is Hide Sidebar here as in Arc for Windows.
            "savePageAs": [KeyChord("s", ctrlShift)],
            "reload": [KeyChord("r", ctrl), KeyChord(KeyChord.function(5), [] as KeyChord.Modifiers)],
            "hardReload": [KeyChord("r", ctrlShift), KeyChord(KeyChord.function(5), ctrl)],
            "addSplitView": [KeyChord("=", ctrlShift)],
            "closeSplitPane": [KeyChord("-", ctrlShift)],
            // The Mac's ⇧⌘↑ ⇧⌘↓; its ⌃⌘ arrows would take the Windows key, and Ctrl+Alt+Left/Right step through
            // spaces here, so the pane focus keys add Shift.
            "addRightSplit": [KeyChord(KeyChord.up, ctrlShift)],
            "addBottomSplit": [KeyChord(KeyChord.down, ctrlShift)],
            "focusPaneLeft": [KeyChord(KeyChord.left, [.control, .option, .shift])],
            "focusPaneRight": [KeyChord(KeyChord.right, [.control, .option, .shift])],
            "focusPaneUp": [KeyChord(KeyChord.up, [.control, .option, .shift])],
            "focusPaneDown": [KeyChord(KeyChord.down, [.control, .option, .shift])],
            // Arc's Exit (#1512): Esc closes a Peek and leaves the window's full screen; Settings ▸ Shortcuts can change it.
            "exit": [KeyChord(KeyChord.escape, [] as KeyChord.Modifiers)],
            // Quick Actions… from the command bar, as on the Mac (no key there either).
            "quickActions": [],
            "editAdBlockFilters": [],
            // Settings' Dark websites switch and the Site Control Center's Dark Website row, by name, as on the Mac.
            "toggleDarkWebsites": [],
            "toggleDarkWebsiteForSite": [],
            "separateFromSplit": [],
            "flipSplitOrientation": [],
            "nextSplitPane": [],
            "previousSplitPane": [],
            // Arc's View ▸ Expand Current Split, from the command bar as on the Mac. Switch to Split
            // View 1–4 wait for Windows keys: the Mac's ⌃⇧2 is Ctrl+Shift+2, Capture, here.
            "expandSplitPane": [],
            // Arc's sidebar commands, from the command bar. Reveal Tab in Sidebar has no key: the
            // Mac's ⌃Space would be Ctrl+Space, which switches input methods on Windows.
            "collapsePinned": [], "revealTab": [], "collapseAllFolders": [], "expandAllFolders": [],
            // Join Meeting, from the command bar: the Mac's ⌃⌘J has no Windows counterpart (Ctrl+J
            // is Downloads), so it waits for a key as Arc for Windows gives none.
            "joinNextMeeting": [],
            "nextSpace": [KeyChord(KeyChord.right, ctrlAlt)],
            "previousSpace": [KeyChord(KeyChord.left, ctrlAlt)],
            "stayOnTop": [],
            // View ▸ Show Toolbar from the command bar: the Mac's ⇧⌘D is Ctrl+Shift+D, Developer
            // Mode, here. Stop is the toolbar's ✕ (Escape stays the page's).
            "toggleToolbar": [],
            "stop": [],
            "changeProfile": [],
            "newProfile": [],
            "rebuildArcProfiles": [],
            "share": [],
            "pinTab": [KeyChord("d", ctrl)],
            // The sidebar's row commands; the Mac gives them no keys either.
            "favoriteTab": [],
            "renameTab": [],
            "duplicateTab": [],
            "muteTab": [],
            // Unload Tab (TabUnload): no key on the Mac either.
            "unloadTab": [],
            "pauseAllMedia": [],
            "pictureInPicture": [],
            // Back to Pinned Page and Reset all tabs in this Space, from the command bar (no keys
            // on the Mac either).
            "resetTab": [],
            "resetSpaceTabs": [],
            // The sidebar's New Folder, New Space and Clear Today, and the Library's archive, as
            // commands. Clear Today keeps the Mac's ⇧⌘K as Ctrl+Shift+K.
            "newFolder": [],
            "newSpace": [],
            // The Library's Spaces page (no keys on the Mac either).
            "manageSpaces": [],
            // Edit Space… (the theme editor on Windows) and Delete Space…, which asks first.
            "editSpace": [],
            "deleteSpace": [],
            "clearToday": [KeyChord("k", ctrlShift)],
            "showArchive": [],
            "clearArchive": [],
            // View ▸ Appearance, from the command bar (no keys on the Mac either).
            "appearanceAutomatic": [], "appearanceLight": [], "appearanceDark": [],
            // Help ▸ Troubleshooting's Reveal Cra Data and Copy Cra Info, and Language Settings
            // (Chromium's page), from the command bar.
            "revealData": [], "copyAppInfo": [], "languageSettings": [],
            // Help ▸ Essential Keyboard Shortcuts, Arc's card (no keys on the Mac either).
            "essentialShortcuts": [],
            // Chrome's Task Manager and Cast…, from the command bar (no keys on the Mac either).
            "taskManager": [], "cast": [],
            // Arc's Share Arc, from the command bar (no key on the Mac either): Share Cra with a friend.
            "shareCra": [],
            // Cra ▸ Check for Updates…, from the command bar (WinUpdater; no key on the Mac either).
            "checkForUpdates": [],
            // Arc's ⌃Tab: the switcher over the space's recent tabs. Sidebar order moves to
            // Chrome for Windows' other keys for it.
            "recentTab": [KeyChord(KeyChord.tab, ctrl)],
            "recentTabBackward": [KeyChord(KeyChord.tab, ctrlShift)],
            // The Mac's ⌃⌥Tab over every space (#467). Windows keeps Ctrl+Alt+Tab for its own app
            // switcher, so it has no default; a chord with Ctrl held works from the Shortcuts pane.
            "recentTabAllSpaces": [], "recentTabAllSpacesBackward": [],
            "nextTab": [KeyChord(KeyChord.pageDown, ctrl)],
            "previousTab": [KeyChord(KeyChord.pageUp, ctrl)],
            "goBack": [KeyChord(KeyChord.left, alt)],
            "goForward": [KeyChord(KeyChord.right, alt)],
            "settings": [KeyChord(",", ctrl)],
            // Chrome's DevTools keys on Windows. Its Inspect key, Ctrl+Shift+C, is Copy URL here as
            // in Arc, and Ctrl+Alt+C would take AltGr+C from layouts that type with it: none.
            "devTools": [KeyChord("i", ctrlShift), KeyChord(KeyChord.function(12), [] as KeyChord.Modifiers)],
            "jsConsole": [KeyChord("j", ctrlShift)],
            "inspectElement": [],
            // The Mac's ⌃D is Pin Tab's Ctrl+D here, so Shift joins it (Chrome's Bookmark All Tabs,
            // which Cra doesn't have).
            "toggleDeveloperMode": [KeyChord("d", ctrlShift)],
            "clearCache": [],
            "clearCookies": [],
            "clearSiteData": [],
            // Arc for Windows' Little Arc key. Where AltGr+N types a letter (Polish ń), Cra lets it
            // type (WinKeyboard.typesCharacter) and doesn't take it from other apps.
            "newLittleWindow": [KeyChord("n", ctrlAlt)],
            "openTabInLittleWindow": [],
            // The Mac's ⌥⌘R (#1202): the page's article alone over the page, or the page again.
            "readerMode": [KeyChord("r", ctrlAlt)],
            // Arc's ⌥⌘G (gptMessage, #828) as Ctrl+Alt+G. Where AltGr+G types a letter, Cra lets it type
            // (WinKeyboard.typesCharacter), as with Ctrl+Alt+N.
            "newChatGPTMessage": [KeyChord("g", ctrlAlt)],
            // The Mac's ⌥⌘P (#905) as Ctrl+Alt+P; Ctrl+P is Print. Where AltGr+P types a letter, Cra
            // lets it type (WinKeyboard.typesCharacter), as with Ctrl+Alt+N.
            "openPasswords": [KeyChord("p", ctrlAlt)],
            "promoteLittleWindow": [KeyChord("o", ctrl)],
            "closeLittleWindows": [],
            // The Library: Ctrl+Shift+L as on the Mac; history and downloads take Chrome's keys.
            "openLibrary": [KeyChord("l", ctrlShift)],
            // Arc for Windows' Hide Sidebar key (Chrome's Save Page, which Cra's Windows app
            // doesn't have).
            "toggleSidebar": [KeyChord("s", ctrl)],
            "viewArchive": [KeyChord("h", ctrl)],
            "viewDownloads": [KeyChord("j", ctrl)],
            // Boosts: the editor on the page in front, and Library ▸ Boosts. Neither has a key in Arc.
            "newBoost": [],
            "viewBoosts": [],
            "newEasel": [KeyChord("e", ctrlShift)],
            "viewEasels": [],
            // Registers Cra and opens Windows' Default apps page for it (PR 9).
            "setDefaultBrowser": [],
            // The Import dialog: Arc's and Chromium browsers' spaces, bookmarks and tabs (PR 10).
            "importData": [],
            // Chrome for Windows' key for its Delete browsing data dialog (the Mac's ⇧⌘⌫).
            "clearBrowsingData": [KeyChord(KeyChord.forwardDelete, ctrlShift)],
            // Extensions: Arc's Open Extensions (the Site Control Center and its extension tiles)
            // takes ⌘E's Ctrl+E, which Chrome gives its omnibox search Cra doesn't have; Manage
            // Extensions is chrome://extensions.
            "openExtensions": [KeyChord("e", ctrl)],
            "manageExtensions": [],
            // Chrome for Windows' page keys. Zoom In keeps only Ctrl+=: Ctrl+Shift+= (Chrome's
            // Ctrl++) is Add Split View here, as ⌃⇧= is on the Mac.
            "print": [KeyChord("p", ctrl)],
            "viewSource": [KeyChord("u", ctrl)],
            "resetZoom": [KeyChord("0", ctrl)],
            "zoomIn": [KeyChord("=", ctrl)],
            "zoomOut": [KeyChord("-", ctrl)],
        ]
        for n in 1...9 {
            table["item\(n)"] = [KeyChord("\(n)", ctrl)]
            table["space\(n)"] = [KeyChord("\(n)", alt)]
            // The Mac adds ⌘ to Go to Space N's key; Windows adds Shift to its Alt+N. Ctrl+Alt
            // would be AltGr, which types on many layouts' digits.
            table["moveTabToSpace\(n)"] = [KeyChord("\(n)", [.option, .shift] as KeyChord.Modifiers)]
        }
        // Arc's Switch to Split View 1–4 (⌃⇧1…4) take no keys on Windows: Ctrl+Shift+2 is Capture
        // and Ctrl+Alt is AltGr. Settings ▸ Shortcuts can give them some.
        for n in 1...4 { table["splitPane\(n)"] = [] }
        return table
    }()
}

/// One-line descriptions for the Shortcuts pane's detail column (Dia: "Create a new tab.").
public enum ShortcutDescriptions {
    public static func text(for a: KeyAction, custom: String? = nil) -> String {
        if let custom { return L10n.lookup(custom) }
        if let windows = KeyBindingDefaults.windowsText[a.id], windows.name == a.name { return windows.description }
        if let t = table[a.id] { return L10n.lookup(t) }
        if a.id.hasPrefix("item"), let n = a.id.dropFirst(4).first { return L10n.tr("Switch to the \(n). item in the sidebar. A split counts as one.") }
        if a.id.hasPrefix("space"), let n = a.id.dropFirst(5).first { return L10n.tr("Switch to the \(n). space.") }
        if a.id.hasPrefix("splitPane"), let n = a.id.dropFirst(9).first { return L10n.tr("Switch to the \(n). pane of the open split.") }
        if a.id.hasPrefix("moveTabToSpace"), let n = a.id.dropFirst(14).first { return L10n.tr("Move the current tab, or a Little Window's page, to the \(n). space and switch to it.") }
        return L10n.lookup(a.name) + "."
    }

    private static let table: [String: String] = [
        ChatGPTCommandBar.actionID: L10n.key("Compose a ChatGPT message in the Command Bar."),
        "clearSiteData": L10n.key("Clear everything this site stores and reload the page, ignoring cached content."),
        "openPasswords": L10n.key("Open this space’s saved passwords, searched for the site you’re on."),
        // Upstream's Arc parity sweep (#28).
        "newEasel": "Create an Easel, a canvas for text, shapes, drawings and captures.",
        "captureFullPage": "Capture the whole page, top to bottom.",
        "capturePortrait": "Capture the page as a phone would show it.",
        "savePageAs": "Save the page to a file.",
        "copyURLQuote": "Copy the selected text with a link to it.",
        "useSelectionForFind": "Search the page for the selected text.",
        "jumpToSelection": "Scroll the selected text into view.",
        "appearanceAutomatic": "Websites follow your system's light or dark appearance.",
        "appearanceLight": "Websites always show their light appearance.",
        "appearanceDark": "Websites always show their dark appearance.",
        "collapsePinned": "Collapse or expand the pinned tabs.",
        "cast": "Cast the page to a device on your network.",
        "taskManager": "Open Chromium's task manager to see what each page uses.",
        "revealTab": "Scroll the sidebar to the open tab.",
        "resetSpaceTabs": "Take every pinned tab in this space back to its pinned page.",
        "collapseAllFolders": "Close every folder in the space.",
        "expandAllFolders": "Open every folder in the space.",
        "manageExtensions": "Open the page that lists your extensions.",
        "openExtensions": "Open the Extensions menu for this page.",
        "showArchive": "Open the Library's Archived Tabs.",
        "clearArchive": "Remove every archived tab.",
        "viewEasels": "Open the Library's Easels.",
        "viewBoosts": "Open the Library's Boosts.",
        "newBoost": "Create a Boost that restyles the site you're on.",
        "allowAppleEventsJavaScript": "Let AppleScript run JavaScript in your tabs.",
        "joinNextMeeting": "Join the next video call on your Calendar favorite's Live Calendar.",
        "viewMedia": "Open the Library's Media: screenshots, pictures and videos.",
        "stayOnTop": "Keep this window above other apps' windows.",
        "littleWindowOpenInMenu": "Show where a Little Window's page can open.",
        "essentialShortcuts": "Show a card with five shortcuts worth knowing.",
        "revealData": "Show Cra's data folder.",
        "copyAppInfo": "Copy Cra's version and system details, for a bug report.",
        "newTab": L10n.key("Create a new tab."),
        "newWindow": L10n.key("Open a new window."),
        "newBlankWindow": "Open a window with a sidebar of its own, apart from your spaces.",
        "newIncognitoWindow": L10n.key("Open a window that keeps no history, cookies or tabs once closed."),
        "newLittleWindow": L10n.key("Open a small, disposable window for a quick look."),
        "reopenClosedTab": L10n.key("Bring back the tab you closed last."),
        "editURL": L10n.key("Open the command bar to search or enter a URL."),
        "newFolder": L10n.key("Create a folder in the sidebar."),
        "newProfile": "Create a browser profile with separate logins and site data.",
        "share": "Open the system share list for the current page.",
        "newSpace": L10n.key("Create a new space."),
        "closeWindow": L10n.key("Close the current window."),
        "closeTab": L10n.key("Close the current tab."),
        "capturePage": L10n.key("Take a screenshot of the page."),
        "print": L10n.key("Print the page."),
        "installApp": L10n.key("Make the page an app of its own, with its own window and Dock icon."),
        "notifyMe": L10n.key("Have Cra check the page now and then, and tell you when what you described shows up."),
        "readerMode": L10n.key("Show the page’s article alone as clean text, or go back to the page."),
        "toggleDarkWebsites": L10n.key("Turn Dark websites on or off: light sites drawn dark while websites are in dark mode."),
        "toggleDarkWebsiteForSite": L10n.key("Draw the current site dark, or keep it light as it draws itself."),
        "unloadTab": L10n.key("Close the open tab’s page to free memory. The tab stays, and loads again when you open it."),
        "newGroupWithTab": L10n.key("Put the current tab in a new group in its place, with the group’s name ready to type."),
        "newTabInGroup": L10n.key("Open a new tab at the end of the current tab’s group or folder."),
        "copyURL": L10n.key("Copy the page’s URL."),
        "copyURLMarkdown": L10n.key("Copy the page’s title and URL as a Markdown link."),
        "pasteAndGo": L10n.key("Open the copied link as a new tab, or search the copied text. In a text field it just pastes."),
        "find": L10n.key("Search for text on the page."),
        "findNext": L10n.key("Jump to the next match."),
        "findPrevious": L10n.key("Jump to the previous match."),
        "toggleSidebar": L10n.key("Show or hide the sidebar."),
        "toggleToolbar": L10n.key("Show or hide the toolbar above the page."),
        "stop": L10n.key("Stop loading the page."),
        ExitShortcut.id: ExitShortcut.summary,
        "reload": L10n.key("Reload the page."),
        "hardReload": L10n.key("Reload the page, ignoring cached content."),
        "clearCache": L10n.key("Clear the browser cache and reload the page."),
        "clearCookies": L10n.key("Clear this site’s cookies and reload the page."),
        "toggleDeveloperMode": L10n.key("Show the full URL and developer tools for this site."),
        "resetZoom": L10n.key("Return the page to its actual size."),
        "zoomIn": L10n.key("Make the page larger."),
        "zoomOut": L10n.key("Make the page smaller."),
        "viewSource": L10n.key("Show the page’s source."),
        "devTools": L10n.key("Open the developer tools."),
        "inspectElement": L10n.key("Open the developer tools on the Elements panel."),
        "jsConsole": L10n.key("Open the developer tools on the Console panel."),
        "pictureInPicture": L10n.key("Pop the playing video out into a floating window."),
        "addSplitView": L10n.key("Open another page beside this one."),
        "addRightSplit": L10n.key("Open another page to the right of the focused pane."),
        "addBottomSplit": L10n.key("Open another page below the focused pane."),
        "quickActions": "Open Quick Actions: short aliases you type in the command bar to go to a page.",
        "closeSplitPane": L10n.key("Close the focused split pane."),
        "separateFromSplit": L10n.key("Move the page out of the split view into its own tab."),
        "expandSplitPane": L10n.key("Give the focused split pane the window, leaving the other panes narrow."),
        "flipSplitOrientation": L10n.key("Switch the split view between side by side and stacked."),
        "nextSplitPane": L10n.key("Focus the next split pane."),
        "previousSplitPane": L10n.key("Focus the previous split pane."),
        "focusPaneLeft": L10n.key("Focus the pane to the left in the split view."),
        "focusPaneRight": L10n.key("Focus the pane to the right in the split view."),
        "focusPaneUp": L10n.key("Focus the pane above in the split view."),
        "focusPaneDown": L10n.key("Focus the pane below in the split view."),
        "nextSpace": L10n.key("Switch to the next space, or out of the Library to the first one."),
        "previousSpace": L10n.key("Switch to the previous space. On the first space, go to the last one."),
        "editSpace": "Change the space’s name, emoji and theme.",
        "editTheme": L10n.key("Open the space’s theme editor: its colours, grain and light or dark."),
        "renameSpace": L10n.key("Give the current space a new name."),
        "releaseNotes": "Open Cra’s release notes.",
        "changeProfile": L10n.key("Pick the profile the space’s sign-ins, cookies and extensions come from."),
        "deleteSpace": L10n.key("Delete the current space."),
        "manageSpaces": L10n.key("Open the Library’s Spaces page: every space side by side, to reorder or edit them."),
        "pinTab": L10n.key("Pin the tab or unpin it."),
        "nextTab": L10n.key("Switch to the next tab."),
        "previousTab": L10n.key("Switch to the previous tab."),
        "recentTab": L10n.key("Open the tab switcher and cycle through recent tabs, like ⌘Tab for apps."),
        "recentTabBackward": L10n.key("Cycle backwards through recent tabs in the tab switcher."),
        "recentTabAllSpaces": L10n.key("Open the tab switcher on recent tabs from every space. Picking one goes to its space; a quick tap goes back."),
        "recentTabAllSpacesBackward": L10n.key("Cycle backwards through recent tabs from every space."),
        "pauseAllMedia": L10n.key("Pause the audio and video playing in every window, space and profile. Sleeping tabs stay asleep, and nothing starts playing again by itself."),
        "clearToday": L10n.key("Archive background Today tabs. Clear again to archive the last tab if it isn’t playing."),
        "favoriteTab": L10n.key("Add the tab to the favorites grid."),
        "renameTab": L10n.key("Give the tab a name of your own."),
        "duplicateTab": L10n.key("Open a copy of the tab."),
        "resetTab": L10n.key("Return a pinned tab to its original URL."),
        "muteTab": L10n.key("Mute or unmute the tab."),
        "goBack": L10n.key("Go back a page."),
        "goForward": L10n.key("Go forward a page."),
        "viewArchive": L10n.key("Open the browsing history of this space’s profile."),
        "openLibrary": L10n.key("Open the Library."),
        "viewDownloads": L10n.key("Show your downloads."),
        "promoteLittleWindow": L10n.key("Move the Little Window’s or Peek’s page into the space its Open in button names."),
        "closeLittleWindows": L10n.key("Close all Little Windows."),
        "settings": L10n.key("Open Settings."),
        "shareCra": L10n.key("Copy or share a link that helps a friend move from Arc to Cra."),
        "setDefaultBrowser": L10n.key("Make Cra the default browser."),
        "importData": L10n.key("Bring tabs, spaces and extensions over from Arc or Dia."),
        "connectAgent": L10n.key("Let Claude, Codex, Cursor or another AI agent on this Mac use Cra."),
        "rebuildArcProfiles": L10n.key("Put spaces imported from Arc back on their Arc profiles, with their sign-ins and extensions."),
        "clearBrowsingData": L10n.key("Delete history, cookies and cached files with Chrome’s dialog."),
        "languageSettings": L10n.key("Choose the languages websites show their pages in, for this space’s profile."),
        "checkForUpdates": L10n.key("Look for a newer version of Cra."),
        "closeGroup": L10n.key("Close the current tab’s group and every tab in it. Pinned groups stay."),
        "openTabInLittleWindow": L10n.key("Open the tab’s page in a Little Window. The tab stays where it is."),
        "editAdBlockFilters": L10n.key("Open your own ad block filters, ready to type in."),
    ]
}
