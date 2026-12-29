import CraCore
import Foundation
import UWP
import WinAppSDK
import WinSDK
import WindowsFoundation
import WinUI

/// Arc's ⌘T / ⌘L bar on Windows (Ctrl+T, Ctrl+L): the field with the highlighted row's glyph,
/// the scope's pill and its "Search YouTube  Tab" hint, and up to five rows. CraCore ranks the
/// rows (SuggestionEngine) and decides what the field shows and what Return opens; this is the
/// Mac's CommandBarController and CommandTextField for a XAML TextBox.
@MainActor
final class CommandBarView {
    // Arc's sizes (CraCore CommandBarLayout, the Mac's too), in DIPs.
    static let width = CommandBarLayout.width
    static let fieldHeight = CommandBarLayout.fieldHeight
    static let rowHeight = CommandBarLayout.rowHeight
    static func height(forRows n: Int) -> Double { CommandBarLayout.height(forRows: n) }

    /// Return on a row (or on nothing, with text typed): the row, the text it goes to, the mode.
    var onCommit: (Suggestion?, String, CommandBarMode) -> Void = { _, _, _ in }
    /// Ctrl+Return: the row's page in a background tab, the bar staying open. False when the row
    /// opens no page; Return happens instead.
    var onOpenInBackground: (Suggestion?, String) -> Bool = { _, _ in false }
    /// Alt+Return (Arc's ⌥Return): the row in Split View beside the current tab. False when there
    /// is no split to make; Return happens instead.
    var onOpenInSplit: (Suggestion?, String) -> Bool = { _, _ in false }
    var onClose: () -> Void = {}
    /// A Ctrl or Alt chord the field doesn't use: the window's shortcuts (#1428), which the bar's own window would
    /// otherwise keep from it. True when a shortcut ran.
    var onKey: (KeyPress) -> Bool = { _ in false }
    /// The search-suggestions notice's Search Settings… and its "here" (the bar closes first).
    var onNoticeSettings: () -> Void = {}
    var onNoticeLearnMore: () -> Void = {}
    /// The rows changed: the window takes the new height (`height(forRows:)`).
    var onResize: (Double) -> Void = { _ in }

    let root = Grid()
    private let engine: SuggestionEngine
    private let store: SidebarStore
    /// The window it opens in.
    private let windowID: UUID
    private let favicons: Favicons

    private(set) var isOpen = false
    /// Arc's address panel from the sidebar's address (#663, CraCore SidebarAddressPanel): a 45 DIP
    /// field in 13 pt medium, no divider, rows with their titles only in 13 pt. Set before `open`.
    var compact = false
    /// Open on the home page's box: it lists nothing until something is typed (CraCore HomePage.listsRows), so the
    /// site cards under it stay in view. Set before `open`.
    var quietUntilTyped = false
    /// The last close came from Escape (not a scope's), which on a New Tab with nothing typed closes the tab too
    /// (HomePage.escapeClosesTab).
    private(set) var closedByEscape = false
    private(set) var mode: CommandBarMode = .newTab
    /// What was typed (or accepted), not the completion shown after it.
    private(set) var query = ""
    private var result = SuggestionResult()
    private var selectedIndex = 0
    /// The highlighted row, for Copy URL with the bar open (#1758).
    var selectedRow: Suggestion? { result.items.indices.contains(selectedIndex) ? result.items[selectedIndex] : nil }
    /// Arrowed onto a row other than the top: the field shows that row (fieldText).
    private var previewing = false
    /// The arrows moved the selection since the text last changed: a late answer leaves the rows as they
    /// are (CraCore CommandBarRelist). Set by Up and Down, cleared by the next edit, wherever the selection is.
    private var arrowed = false
    private var allowCompletion = true
    private var scope: CommandBarScope?
    private var actionRequest: QuickActionInvocation?
    private var actionGeneration = 0
    private var actionURL: String?
    private var actionTimer: WinAppSDK.DispatcherQueueTimer?
    private var actionPending = false
    private var actionCommit: (() -> Void)?
    var littleWindowSpace: (() -> UUID?)?
    var currentPageURL: () -> String? = { nil }
    private var spaceShown: UUID { littleWindowSpace?() ?? store.focusedSpaceID(window: windowID) }
    private var firstVisible = 0
    private var wheel = CommandBarRowWindow.Wheel()
    private var visibleCount: Int { CommandBarRowWindow.shown(count: result.items.count, banner: showsNoticeBanner) }

    private func suggestions() -> SuggestionResult {
        listed(engine.suggestions(for: query, mode: mode, currentTabID: store.selectedTabID(window: windowID),
                                  spaceShown: spaceShown, folderSpace: littleWindowSpace == nil ? spaceShown : nil))
    }
    /// What was typed when Tab entered the scope; Backspace puts it back.
    private var scopeTyped = ""
    /// The URL Ctrl+L opened with (the page's), nil for Ctrl+T.
    private var openedPrefill: String?
    private var space: SpaceTheme = SpaceTheme.presets[0]
    /// Arc's (i) was pressed in this opening: the search-suggestions banner takes the last row's
    /// place (CraCore SearchSuggestionsNotice, #314).
    private var noticePressed = false

    // The field, as CommandTextField's coordinator keeps it.
    private var lastTyped = ""
    private var pendingCompletion: String?
    /// The text this code put in the field last, and how many of its changes TextChanged has
    /// still to report: the event comes after the change, for programmatic ones too, and those
    /// are not typing. (Typing the next letter of a completion makes the same text the code
    /// set, so the text alone can't tell them apart.)
    private var setText: String?
    private var pendingSets = 0
    /// Where the pointer last was over the rows: rows coming and going under a pointer that
    /// hasn't moved don't take the highlight from the keyboard.
    private var lastPointer = (x: -1.0, y: -1.0)

    private let field = TextBox()
    private let fieldRow = UI.row(UI.pixels(CommandBarLayout.fieldHeight))
    private let glyph = FontIcon()
    /// The glyph's place when it is a site's favicon.
    private let leadingFavicon = WinUI.Image()
    private let pill = Border()
    private let pillLabel = TextBlock()
    private let hint = StackPanel()
    private let hintLabel = TextBlock()
    private let keycap = Border()
    private let keycapLabel = TextBlock()
    /// "or" and the Space keycap when Space also scopes ("Search YouTube  Tab or Space", CraCore CommandBarScopeHint, #2048).
    private let orLabel = TextBlock()
    private let spaceKeycap = Border()
    private let spaceKeycapLabel = TextBlock()
    private let divider = Border()
    private let rowsPanel = StackPanel()
    private var rows: [Row] = []
    /// The (i) at the field's end, and the black banner it opens.
    private let info = Button()
    private let infoGlyph = FontIcon()
    private let banner = Border()
    private let noticeSettings = Button()
    private let noticeDismiss = Button()
    /// Tab into a scope and out of it (CraCore CommandBarScopeMotion): the bar dips and a site's colour
    /// washes through it, frame by frame.
    private let bounceTransform = CompositeTransform()
    private let splash = Border()
    private var shownScopeActive = false
    private var motionStart: Date?
    private var motionTimer: WinAppSDK.DispatcherQueueTimer?

    init(engine: SuggestionEngine, store: SidebarStore, windowID: UUID, favicons: Favicons = .shared) {
        self.windowID = windowID
        self.engine = engine
        engine.windowID = windowID
        self.store = store
        self.favicons = favicons
        build()
    }

    // MARK: Open and close

    /// Ctrl+T (`newTab`) or Ctrl+L (`editURL`, `prefill` the page's address).
    func open(mode: CommandBarMode, prefill: String?, theme: SpaceTheme) {
        // A bar session: the index's slices still valid from the last opening are kept, and stale ones are built off the
        // main thread while the bar comes up (#617), as on the Mac.
        clearQuickAction()
        engine.beginSession(spaceShown: spaceShown, prepareAsync: prefill == nil) { [weak self] in
            // Chromium's keywords came in, changed since the last opening.
            guard let self, self.isOpen else { return }
            self.relist()
        }
        noticePressed = false
        closedByEscape = false
        self.mode = mode
        space = theme
        scope = nil
        openedPrefill = prefill
        query = prefill ?? ""
        allowCompletion = false
        selectedIndex = 0
        firstVisible = 0
        wheel = CommandBarRowWindow.Wheel()
        previewing = false
        arrowed = false
        caretOnFocus = nil
        pendingCompletion = nil
        pendingSets = 0
        lastTyped = query
        result = suggestions()
        isOpen = true
        applyCompact()
        applyTheme()
        showText(query, selected: true)
        render()
    }

    /// cra://commandbar?query=: `text` in the field as if typed, the caret after it, or at `caret`
    /// (UTF-16 offset) where an edit begun elsewhere had it (the developer bar's address, #1736).
    func setQuery(_ text: String, caret: Int? = nil) {
        guard isOpen else { return }
        lastTyped = text
        update(query: text, allowCompletion: false)
        showText(text, selected: false)
        if let caret {
            let at = min(max(0, caret), text.utf16.count)
            try? field.select(Int32(at), 0)
            caretOnFocus = at
        }
    }

    /// Where focusField leaves the caret instead of selecting the text, once.
    private var caretOnFocus: Int?

    /// Gives the field the keyboard (after the window is in front).
    func focusField() {
        _ = try? field.focus(.programmatic)
        if let caret = caretOnFocus {
            caretOnFocus = nil
            try? field.select(Int32(min(caret, field.text.utf16.count)), 0)
        } else if !previewing {
            try? field.selectAll()
        }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        clearQuickAction()
        scope = nil
        shownScopeActive = false
        stopScopeMotion()
        engine.endSession()
        onClose()
    }

    // MARK: Typing

    private func textChanged() {
        let text = field.text
        guard isOpen else { return }
        if pendingSets > 0, text == setText {
            pendingSets -= 1
            return
        }
        pendingSets = 0
        setText = nil
        let deleting = text.count < lastTyped.count || (pendingCompletion != nil && text == lastTyped)
        // An input method's text still being composed lists as it goes but neither completes (a selected suffix would
        // end the composition) nor counts as typed until it is confirmed (CraCore CommandBarComposing, #1803).
        let change = CommandBarComposing.change(composing: composing, deleting: deleting)
        // Space typed (not pasted) after a keyword scopes the bar to its engine (#944). Backspace on the empty field
        // then gives back the keyword with its space.
        let before = lastTyped, typed = typedSpace
        typedSpace = false
        if change.settles, scope == nil, let site = engine.spaceScope(before: before, after: text, typed: typed) {
            scopeTyped = text
            scope = .site(site)
            pushText("")
            return
        }
        if change.settles { lastTyped = text }
        pendingCompletion = nil
        update(query: text, allowCompletion: change.completes)
    }

    /// The last key pressed in the field was Space, its text not in yet.
    private var typedSpace = false

    /// An input method is composing text in the field (between its composition's start and end).
    private var composing = false

    private func update(query newQuery: String, allowCompletion: Bool) {
        query = newQuery
        self.allowCompletion = allowCompletion
        selectedIndex = 0
        firstVisible = 0
        wheel = CommandBarRowWindow.Wheel()
        previewing = false
        arrowed = false
        refreshQuickAction()
        if let scope {
            switch scope {
            case .site(let site): result = listed(engine.suggestions(for: newQuery, in: site, completing: allowCompletion, spaceShown: spaceShown))
            case .tabs: result = listed(engine.suggestions(for: newQuery, inTabsOf: spaceShown, currentTabID: store.selectedTabID(window: windowID)))
            case .actions: result = listed(engine.suggestions(forActionsMatching: newQuery, currentTabID: store.selectedTabID(window: windowID), spaceShown: spaceShown))
            }
            render()
            applyCompletion()
            return
        }
        // Asked first: while the answer loads, the previous one keeps its rows.
        let typed = newQuery
        engine.fetchSearchSuggestions(for: typed) { [weak self] in
            guard let self, self.isOpen, self.query == typed else { return }
            self.relist()
        }
        result = suggestions()
        if !allowCompletion { result.inlineCompletion = nil }
        render()
        applyCompletion()
    }

    /// The search engine answered: list again, keeping the selected row where it still is. Once the arrows
    /// moved the selection for what is typed, the answer changes nothing: only a row that went away (its tab
    /// closed) leaves (CraCore CommandBarRelist, the Mac's CommandBarController.relist).
    private func relist() {
        guard scope == nil else { return }
        if arrowed {
            dropGoneRows()
            return
        }
        let shown = result.items.map(\.id)
        let selectedID = shown.indices.contains(selectedIndex) ? shown[selectedIndex] : nil
        result = suggestions()
        if !allowCompletion { result.inlineCompletion = nil }
        selectedIndex = CommandBarRelist.rows(shown: shown, selected: selectedIndex, fresh: result.items.map(\.id), arrowed: false).selected
        let stillSelected = result.items.indices.contains(selectedIndex) && result.items[selectedIndex].id == selectedID
        if !stillSelected, previewing { showPreview(nil) }
        render()
    }

    /// A row whose tab closed leaves the arrowed list; the row that takes its place is selected if it was,
    /// and the completion goes with the row that supplies it.
    private func dropGoneRows() {
        let shown = result.items
        let rows = CommandBarRelist.rows(shown: shown.map(\.id), selected: selectedIndex, fresh: [], arrowed: true) { [store] id in
            guard let row = shown.first(where: { $0.id == id }), case .switchToTab(let tab) = row.kind else { return false }
            return store.item(tab) == nil
        }
        guard rows.ids.count != shown.count else { return }
        result.inlineCompletion = CommandBarRelist.completion(result.inlineCompletion, from: result.completionRowID, listed: rows.ids)
        let wasSelected = shown.indices.contains(selectedIndex) ? shown[selectedIndex].id : nil
        result.items = shown.filter { rows.ids.contains($0.id) }
        selectedIndex = rows.selected
        if !(result.items.indices.contains(selectedIndex) && result.items[selectedIndex].id == wasSelected) {
            showPreview(selectedIndex == 0 || !result.items.indices.contains(selectedIndex) ? nil
                        : result.items[selectedIndex].fieldText(typed: query))
        }
        render()
    }

    /// The completion after what was typed, selected, so typing on replaces it.
    private func applyCompletion() {
        guard !previewing, allowCompletion, let c = result.inlineCompletion else {
            if result.inlineCompletion == nil { pendingCompletion = nil }
            return
        }
        guard pendingCompletion != c else { return }
        let typed = lastTyped
        guard c.lowercased().hasPrefix(typed.lowercased()), c.count > typed.count else { return }
        let remainder = String(c.dropFirst(typed.count))
        pendingCompletion = c
        setField(typed + remainder)
        try? field.select(Int32(typed.utf16.count), Int32(remainder.utf16.count))
        render()
    }

    private var completionSelected: Bool { pendingCompletion != nil && field.selectionLength > 0 }

    /// Puts `text` in the field, all selected (a prefill) or with the caret after it.
    private func showText(_ text: String, selected: Bool) {
        setField(text)
        if selected { try? field.selectAll() } else { try? field.select(Int32(text.utf16.count), 0) }
    }

    /// Changes the field's text from code (no TextChanged comes when it is the same).
    private func setField(_ text: String) {
        guard field.text != text else { return }
        setText = text
        pendingSets += 1
        field.text = text
    }

    /// Shows the arrowed-to row's text, or (nil) puts back what was typed.
    private func showPreview(_ text: String?) {
        let shown = text ?? query
        previewing = text != nil
        lastTyped = shown
        pendingCompletion = nil
        showText(shown, selected: false)
    }

    // MARK: Keys

    /// The field's keys and any page/sidebar press that arrived while the bar has the front
    /// take the same route. Navigation repeats too, before the app shortcut repeat guard.
    func routeSelectionKey(_ key: KeyPress, visible: Bool) -> CommandBarSelectionKeys.WindowsRoute {
        var modifiers: KeyChord.Modifiers = []
        if key.control { modifiers.insert(.control) }
        if key.shift { modifiers.insert(.shift) }
        if key.alt { modifiers.insert(.option) }
        if GetKeyState(0x5B) < 0 || GetKeyState(0x5C) < 0 { modifiers.insert(.command) }
        let route = CommandBarSelectionKeys.route(windowsVirtualKey: key.keyCode, modifiers: modifiers,
                                                 visible: visible && isOpen, isRepeat: key.isRepeat)
        if case .move(let step) = route { moveSelection(by: step) }
        return route
    }

    private func keyDown(_ args: KeyRoutedEventArgs) {
        let vk = Int32(truncatingIfNeeded: args.key.rawValue)
        let control = GetKeyState(0x11) < 0
        let alt = GetKeyState(0x12) < 0
        let shift = GetKeyState(0x10) < 0
        let key = KeyPress(keyCode: vk, control: control, shift: shift, alt: alt)
        typedSpace = vk == 0x20 && !control && !alt
        if case .move = routeSelectionKey(key, visible: true) {
            args.handled = true
            return
        }
        if CommandBarFieldKeys.passesToWindow(windowsVirtualKey: vk, control: control, shift: shift, alt: alt), onKey(key) {
            args.handled = true
            return
        }
        switch vk {
        case 0x28: moveSelection(by: 1)  // Down
        case 0x26: moveSelection(by: -1)  // Up
        case 0x2E where shift && !control && !alt: // Shift+Delete removes a history or archive suggestion.
            guard scope == nil, let row = selectedRow, engine.delete(row) else { return }
            let index = selectedIndex
            if previewing || pendingCompletion != nil { showText(query, selected: false) }
            pendingCompletion = nil
            allowCompletion = false
            result = suggestions()
            result.inlineCompletion = nil
            selectedIndex = SuggestionDeletion.selection(afterDeleting: index, count: result.items.count)
            arrowed = true
            keepSelectionVisible()
            showPreview(selectedIndex > 0 ? selectedRow?.fieldText(typed: query) : nil)
            render()
        case 0x0D:  // Return
            acceptSelectedCompletion()
            if control { commitInBackground() } else if alt { commitInSplit() } else { commit() }
        case 0x1B:  // Escape: out of a scope back to how the bar opened, else closed (Arc)
            if scope != nil {
                open(mode: mode, prefill: openedPrefill, theme: space)
            } else {
                closedByEscape = true
                close()
            }
        case 0x09:  // Tab: into the offered scope, else accept the completion; never out of the field
            if !enterScope(), completionSelected { collapseCompletion() }
        case 0x27, 0x23:  // Right, End
            guard completionSelected else { return }
            collapseCompletion()
        case 0x08:  // Backspace
            if scope != nil, field.text.isEmpty {
                leaveScope()
            } else if pendingCompletion != nil, InlineCompletionDelete.removesOnlyTheSuggestion(
                selectionStart: Int(field.selectionStart), selectionLength: Int(field.selectionLength),
                typedLength: lastTyped.utf16.count, fieldLength: field.text.utf16.count) {
                // Removes the completion, keeps what was typed. A selection with what was typed in it (Ctrl+A,
                // Shift+Home) is deleted as it is, as in Arc (#1846).
                let typed = lastTyped
                pendingCompletion = nil
                showText(typed, selected: false)
                update(query: typed, allowCompletion: false)
            } else {
                return
            }
        default:
            return
        }
        args.handled = true
    }

    private func keepSelectionVisible() {
        firstVisible = CommandBarRowWindow.first(selected: selectedIndex, count: result.items.count,
                                                shown: visibleCount, previous: firstVisible)
    }

    private func moveSelection(by delta: Int) {
        guard !result.items.isEmpty else { return }
        let n = result.items.count
        selectedIndex = ((selectedIndex + delta) % n + n) % n
        arrowed = true
        actionCommit = nil
        keepSelectionVisible()
        // The top row is what was typed (with its completion).
        showPreview(selectedIndex == 0 ? nil : result.items[selectedIndex].fieldText(typed: query))
        render()
    }

    /// The completion becomes typed text, the caret after it.
    private func collapseCompletion() {
        let text = field.text
        try? field.select(Int32(text.utf16.count), 0)
        lastTyped = text
        pendingCompletion = nil
        update(query: text, allowCompletion: false)
    }

    /// Return with the completion selected goes to the completed text, unless an open tab
    /// supplied it: then Return switches to that tab (Arc 1.171), as CommandTextField does.
    private func acceptSelectedCompletion() {
        guard completionSelected else { return }
        if result.inlineCompletion == pendingCompletion, result.items.first?.tabID != nil { return }
        lastTyped = field.text
        update(query: field.text, allowCompletion: false)
    }

    private func enterScope() -> Bool {
        guard scope == nil, !previewing, let offered = result.scope else { return false }
        scopeTyped = query
        scope = offered
        pushText("")
        return true
    }

    /// The bar already scoped to `site`, nothing typed (Arc's ⌥⌘G for ChatGPT, #828): as Tab on its hint.
    func openScoped(to site: SiteSearch) {
        scopeTyped = ""
        scope = .site(site)
        pushText("")
    }

    private func leaveScope() {
        guard scope != nil else { return }
        scope = nil
        pushText(scopeTyped)
    }

    private func pushText(_ text: String) {
        lastTyped = text
        pendingCompletion = nil
        showText(text, selected: false)
        update(query: text, allowCompletion: false)
    }

    // MARK: Scripted Quick Actions

    private func clearQuickAction() {
        actionGeneration &+= 1
        try? actionTimer?.stop()
        actionTimer = nil
        actionRequest = nil
        actionURL = nil
        actionPending = false
        actionCommit = nil
    }

    private func refreshQuickAction() {
        clearQuickAction()
        guard scope == nil, !composing,
              let request = store.quickActions.invocation(for: query, currentURL: currentPageURL()),
              let input = request.input else { return }
        let generation = actionGeneration
        actionRequest = request
        actionPending = true

        // A short pause avoids launching a process for every keystroke. Neither a profile nor a session
        // origin is available to user code. Only a plain, validated web address is accepted in reply.
        func start() {
            guard isOpen, actionGeneration == generation else { return }
            actionTimer = nil
            LiveFolderPluginRunner.invoke(script: request.hostScript, method: "run", input: input, origins: [],
                                          profilePath: nil, timeout: 0.25, isCurrent: { false }) { [weak self] result in
                guard let self, self.isOpen, self.actionGeneration == generation else { return }
                self.actionPending = false
                self.actionURL = (try? result.get()).flatMap(QuickActionInvocation.resultURL)
                let first = self.selectedIndex == 0 && !self.arrowed
                self.relist()
                if first {
                    self.selectedIndex = 0
                    self.render()
                }
                let commit = self.actionCommit
                self.actionCommit = nil
                if first { commit?() }
            }
        }
        if let timer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer() {
            timer.interval = WindowsFoundation.TimeSpan(duration: 75 * 10_000)
            timer.isRepeating = false
            timer.tick.addHandler { _, _ in start() }
            actionTimer = timer
            try? timer.start()
        } else {
            start()
        }
    }

    private func waitForQuickAction(_ commit: @escaping () -> Void) -> Bool {
        guard actionPending, selectedIndex == 0, !arrowed else { return false }
        actionCommit = commit
        return true
    }

    // MARK: Commit

    private func commit() {
        if waitForQuickAction({ [weak self] in self?.commit() }) { return }
        guard let (row, typed) = result.commit(at: selectedIndex, typed: query, scope: scope) else { return }
        close()
        onCommit(row, typed, mode)
    }

    private func commitInBackground() {
        if waitForQuickAction({ [weak self] in self?.commitInBackground() }) { return }
        guard let (row, typed) = result.commit(at: selectedIndex, typed: query, scope: scope) else { return }
        if onOpenInBackground(row, typed) { return }
        close()
        onCommit(row, typed, mode)
    }

    /// Alt+Return: the row opens in Split View with the current tab; rows that open no page, and
    /// no tab to split, take it as Return (CommandBarController.commitInSplit).
    private func commitInSplit() {
        if waitForQuickAction({ [weak self] in self?.commitInSplit() }) { return }
        guard let (row, typed) = result.commit(at: selectedIndex, typed: query, scope: scope) else { return }
        close()
        if !onOpenInSplit(row, typed) { onCommit(row, typed, mode) }
    }

    private func commit(row index: Int) {
        guard result.items.indices.contains(index) else { return }
        if index == 0, waitForQuickAction({ [weak self] in self?.commit(row: 0) }) { return }
        let row = result.items[index]
        close()
        onCommit(row, query, mode)
    }

    // MARK: Search-suggestions notice

    private var suggestionsOn: Bool { store.settings.searchSuggestions }
    private var noticeDismissed: Bool { store.prefs.searchSuggestionsNoticeDismissed }

    private var showsNoticeBadge: Bool {
        let offersSite = scope == nil && !previewing && result.scope != nil && result.scope != .actions
        return SearchSuggestionsNotice.showsBadge(suggestionsOn: suggestionsOn, dismissed: noticeDismissed, bannerShown: noticePressed,
                                                  scoped: scope != nil, offersSite: offersSite)
    }

    private var showsNoticeBanner: Bool {
        SearchSuggestionsNotice.showsBanner(suggestionsOn: suggestionsOn, dismissed: noticeDismissed, bannerShown: noticePressed)
    }

    /// Keep every matched row. The banner reduces the visible area by one row.
    private func listed(_ r: SuggestionResult) -> SuggestionResult {
        var r = r
        if let request = actionRequest {
            r.inlineCompletion = nil
            r.completionRowID = nil
            if !actionPending {
                r.resolveQuickAction(request, query: query, url: actionURL, engine: engine.searchEngine,
                                     limit: CommandBarRowWindow.rows(store.settings))
            }
        }
        if quietUntilTyped, !HomePage.listsRows(query: query, scoped: scope != nil) {
            r.items = []
            r.inlineCompletion = nil
            r.completionRowID = nil
            return r
        }
        return r
    }

    /// The (i): the banner takes the last row's place.
    private func showNotice() {
        guard showsNoticeBadge else { return }
        noticePressed = true
        result = listed(result)
        if selectedIndex >= result.items.count { selectedIndex = max(0, result.items.count - 1) }
        render()
        focusField()
    }

    /// Dismiss: the banner and the badge go for good, and the last row comes back.
    private func dismissNotice() {
        store.prefs.searchSuggestionsNoticeDismissed = true
        noticePressed = false
        update(query: query, allowCompletion: false)
        focusField()
    }

    // MARK: Drawing

    private var dark: Bool { space.isDark }
    private var ink: Brush { dark ? UI.brush(255, 255, 255) : UI.brush(20, 20, 24) }
    private var secondaryInk: Brush { dark ? UI.brush(255, 255, 255, alpha: 140) : UI.brush(20, 20, 24, alpha: 140) }

    /// The space's palette in the bar's own appearance (CraCore CommandBarTones, Arc 1.172.1 live).
    private var tones: CommandBarTones { CommandBarTones(theme: space, dark: dark) }

    private static func brush(_ c: RGB, alpha: Double = 1) -> Brush {
        UI.brush(UI.byte(c.r), UI.byte(c.g), UI.byte(c.b),
                 alpha: UI.byte(alpha))
    }

    /// The selected row's tint: a site's brand colour in its scope, else the palette's `focus` colour
    /// at Arc's 0.86 (CommandBarTones.selection).
    private var highlight: Brush {
        // Chromium's keyword engines have no brand colour: they take the space's.
        if case .site(let site)? = scope, let color = site.color { return UI.brush(color, alpha: 150) }
        let selection = tones.selection
        return Self.brush(selection.rgb, alpha: selection.alpha)
    }

    private func build() {
        root.rowDefinitions.append(fieldRow)
        for height in [UI.auto, UI.star, UI.auto] { root.rowDefinitions.append(UI.row(height)) }

        let top = Grid()
        for width in [UI.pixels(52), UI.auto, UI.star, UI.auto, UI.auto] { top.columnDefinitions.append(UI.column(width)) }
        glyph.fontSize = 18
        glyph.horizontalAlignment = .center
        glyph.verticalAlignment = .center
        leadingFavicon.width = 20
        leadingFavicon.height = 20
        leadingFavicon.stretch = .uniform
        leadingFavicon.horizontalAlignment = .center
        leadingFavicon.verticalAlignment = .center
        leadingFavicon.visibility = .collapsed
        top.children.append(leadingFavicon)
        // Arc's pill: 23 tall, fully round, 10.5 around the name, the field 11 after it.
        let pillRadius = CommandBarLayout.pillHeight / 2
        pill.cornerRadius = CornerRadius(topLeft: pillRadius, topRight: pillRadius, bottomRight: pillRadius, bottomLeft: pillRadius)
        pill.height = CommandBarLayout.pillHeight
        pill.padding = Thickness(left: CommandBarLayout.pillPadding, top: 0, right: CommandBarLayout.pillPadding, bottom: 0)
        pill.margin = Thickness(left: 0, top: 0, right: 11, bottom: 0)
        pillLabel.verticalAlignment = .center
        pill.verticalAlignment = .center
        pillLabel.fontSize = 13
        pillLabel.fontWeight = UWP.FontWeight(weight: 600)
        pillLabel.foreground = UI.brush(255, 255, 255)
        pill.child = pillLabel

        field.fontSize = 18
        field.verticalAlignment = .center
        field.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        field.background = UI.clear
        field.isSpellCheckEnabled = false
        field.isTextPredictionEnabled = false
        // No box around the text, focused or hovered: the bar is the box.
        for key in ["TextControlBackgroundFocused", "TextControlBackgroundPointerOver", "TextControlBorderBrushFocused",
                    "TextControlBorderBrushPointerOver", "TextControlBackground", "TextControlBorderBrush"] {
            _ = field.resources.insert(key, UI.clear)
        }
        field.textChanged.addHandler { [weak self] _, _ in self?.textChanged() }
        field.textCompositionStarted.addHandler { [weak self] _, _ in self?.composing = true }
        // The confirmed text lists, completes and counts as typed now.
        field.textCompositionEnded.addHandler { [weak self] _, _ in
            guard let self, self.composing else { return }
            self.composing = false
            self.textChanged()
        }
        field.previewKeyDown.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            self.keyDown(args)
        }

        hint.orientation = .horizontal
        // Arc's metrics, shared with the Mac (CommandBarScopeHint): 10 between the parts, 14 before the field.
        hint.spacing = Double(CommandBarScopeHint.hintToKeycapGap)
        hint.verticalAlignment = .center
        hint.margin = Thickness(left: Double(CommandBarScopeHint.leadingGap), top: 0, right: 16, bottom: 0)
        hintLabel.fontSize = 13
        hintLabel.fontWeight = UWP.FontWeight(weight: 600)
        hintLabel.verticalAlignment = .center
        orLabel.text = CommandBarScopeHint.connector
        orLabel.fontSize = 13
        orLabel.fontWeight = UWP.FontWeight(weight: 600)
        orLabel.verticalAlignment = .center
        for (cap, label, name) in [(keycap, keycapLabel, "Tab"), (spaceKeycap, spaceKeycapLabel, "Space")] {
            let r = Double(CommandBarScopeHint.keycapCornerRadius)
            cap.cornerRadius = CornerRadius(topLeft: r, topRight: r, bottomRight: r, bottomLeft: r)
            cap.height = Double(CommandBarScopeHint.keycapHeight)
            let pad = Double(CommandBarScopeHint.keycapPaddingX)
            cap.padding = Thickness(left: pad, top: 0, right: pad, bottom: 0)
            cap.verticalAlignment = .center
            label.text = name
            label.fontSize = 13
            label.fontWeight = UWP.FontWeight(weight: 600)
            label.verticalAlignment = .center
            cap.child = label
        }
        hint.children.append(hintLabel)
        hint.children.append(keycap)
        hint.children.append(orLabel)
        hint.children.append(spaceKeycap)

        // Arc's (i) at the end of the field: 13 pt, grey, it opens the notice.
        infoGlyph.glyph = "\u{E946}"  // Info
        infoGlyph.fontSize = 13
        // Arc: a 24 circle 21 from the edge, filled with the palette's backgroundExtra (CommandBarTones.badge).
        info.content = infoGlyph
        info.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        info.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        info.width = CommandBarLayout.badgeSize
        info.height = CommandBarLayout.badgeSize
        info.margin = Thickness(left: 0, top: 0, right: CommandBarLayout.badgeTrailing, bottom: 0)
        info.verticalAlignment = .center
        let badgeRadius = CommandBarLayout.badgeSize / 2
        info.cornerRadius = CornerRadius(topLeft: badgeRadius, topRight: badgeRadius, bottomRight: badgeRadius, bottomLeft: badgeRadius)
        info.isTabStop = false
        info.click.addHandler { [weak self] _, _ in self?.showNotice() }

        let parts: [FrameworkElement] = [glyph, pill, field, hint, info]
        for (i, part) in parts.enumerated() {
            top.children.append(part)
            try? Grid.setColumn(part, Int32(i))
        }

        divider.height = 1
        rowsPanel.orientation = .vertical
        rowsPanel.spacing = CommandBarLayout.rowGap
        rowsPanel.padding = Thickness(left: CommandBarLayout.rowInset, top: CommandBarLayout.rowsTop,
                                      right: CommandBarLayout.rowInset, bottom: CommandBarLayout.rowsBottom)
        rowsPanel.pointerWheelChanged.addHandler { [weak self] _, args in
            guard let self, let args, let point = try? args.getCurrentPoint(nil), let properties = point.properties,
                  !properties.isHorizontalMouseWheel else { return }
            let count = self.wheel.rows(deltaY: Double(properties.mouseWheelDelta), precise: true, pitch: 120)
            self.firstVisible = CommandBarRowWindow.scrolled(first: self.firstVisible, by: count,
                                                             count: self.result.items.count, shown: self.visibleCount)
            self.render()
            args.handled = true
        }
        for i in 0..<SuggestionEngine.maxRows {
            let row = Row()
            // On release, once XAML is done with the press: committing on the press left the
            // hidden bar's window in front, with the keyboard.
            row.root.pointerReleased.addHandler { [weak self] _, args in
                args?.handled = true
                guard let self else { return }
                self.commit(row: self.firstVisible + i)
            }
            row.root.pointerMoved.addHandler { [weak self] _, args in
                guard let self, let args, let point = try? args.getCurrentPoint(nil) else { return }
                let at = (x: Double(point.position.x), y: Double(point.position.y))
                guard at != self.lastPointer else { return }
                self.lastPointer = at
                let index = self.firstVisible + i
                guard self.selectedIndex != index, self.result.items.indices.contains(index) else { return }
                self.selectedIndex = index
                self.render()
            }
            rows.append(row)
            rowsPanel.children.append(row.root)
        }

        buildBanner()

        // Under everything else, over the bar's fill: the site's colour after Tab.
        splash.isHitTestVisible = false
        splash.opacity = 0
        root.children.append(splash)
        try? Grid.setRowSpan(splash, 4)
        root.renderTransform = bounceTransform

        let sections: [FrameworkElement] = [top, divider, rowsPanel, banner]
        for (i, part) in sections.enumerated() {
            root.children.append(part)
            try? Grid.setRow(part, Int32(i))
        }
    }

    /// Arc's banner (CommandBar.SearchSuggestionsPrivacyView): black, 60 tall, the (i) 24 in, "We talk to
    /// your search engine…" in 13 pt bold over "Learn more about your data on Cra here." in 12 pt grey,
    /// then Search Settings… and Dismiss, 37 tall, 10 apart and 10 from the edge.
    private func buildBanner() {
        banner.height = SearchSuggestionsNotice.bannerHeight
        banner.background = UI.brush(0, 0, 0)
        banner.visibility = .collapsed
        let grid = Grid()
        for width in [UI.pixels(46), UI.star, UI.auto, UI.auto] { grid.columnDefinitions.append(UI.column(width)) }
        let icon = FontIcon()
        icon.glyph = "\u{E946}"
        icon.fontSize = 13
        icon.foreground = UI.brush(115, 115, 115)
        icon.horizontalAlignment = .center
        icon.verticalAlignment = .center
        let texts = StackPanel()
        texts.verticalAlignment = .center
        texts.spacing = 1
        let title = UI.text(L10n.tr("We talk to your search engine to help us suggest results."), size: 13, color: UI.brush(237, 237, 237))
        title.fontWeight = UWP.FontWeight(weight: 700)
        let more = StackPanel()
        more.orientation = .horizontal
        let grey = UI.brush(126, 126, 126)
        more.children.append(UI.text("Learn more about your data on Cra ", size: 12, color: grey, trimmed: false))
        // "here", underlined by a 1 px border under it.
        let here = Border()
        here.child = UI.text(L10n.tr("here"), size: 12, color: grey, trimmed: false)
        here.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 1)
        here.borderBrush = grey
        here.background = UI.clear
        // On release, as the rows: the bar's window goes before the tab opens.
        here.pointerReleased.addHandler { [weak self] _, args in
            args?.handled = true
            self?.close()
            self?.onNoticeLearnMore()
        }
        more.children.append(here)
        more.children.append(UI.text(".", size: 12, color: grey, trimmed: false))
        texts.children.append(title)
        texts.children.append(more)
        for (button, title, width) in [(noticeSettings, "Search Settings…", 130.5), (noticeDismiss, "Dismiss", 71.0)] {
            button.content = UI.text(title, size: 13, color: UI.brush(235, 235, 239), trimmed: false)
            button.width = width
            button.height = 37
            button.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
            button.cornerRadius = CornerRadius(topLeft: 5, topRight: 5, bottomRight: 5, bottomLeft: 5)
            button.verticalAlignment = .center
            button.horizontalContentAlignment = .center
            button.isTabStop = false
        }
        noticeSettings.margin = Thickness(left: 12, top: 0, right: 10, bottom: 0)
        noticeDismiss.margin = Thickness(left: 0, top: 0, right: 10, bottom: 0)
        noticeSettings.click.addHandler { [weak self] _, _ in
            self?.close()
            self?.onNoticeSettings()
        }
        noticeDismiss.click.addHandler { [weak self] _, _ in self?.dismissNotice() }
        let parts: [FrameworkElement] = [icon, texts, noticeSettings, noticeDismiss]
        for (i, part) in parts.enumerated() {
            grid.children.append(part)
            try? Grid.setColumn(part, Int32(i))
        }
        banner.child = grid
    }

    /// The full bar's sizes, or the address panel's (the Mac's CommandBarView with `compact`).
    private func applyCompact() {
        fieldRow.height = UI.pixels(compact ? SidebarAddressPanel.inputHeight : Self.fieldHeight)
        field.fontSize = compact ? SidebarAddressPanel.fontSize : 18
        field.fontWeight = compact ? UWP.FontWeight(weight: 500) : commandBarWeight(CommandBarType.fieldWeight)
        rowsPanel.padding = Thickness(left: CommandBarLayout.rowInset, top: CommandBarLayout.rowsTop, right: CommandBarLayout.rowInset,
                                      bottom: compact ? SidebarAddressPanel.bottomPadding : CommandBarLayout.rowsBottom)
    }

    /// The address panel's width for `address` (13 pt medium, as the sidebar shows it), in a window
    /// leaving `available` DIPs right of the address (SidebarAddressPanel.width).
    static func addressPanelWidth(for address: String, available: Double) -> Double {
        let text = TextBlock()
        text.text = address
        text.fontSize = SidebarAddressPanel.fontSize
        text.fontWeight = UWP.FontWeight(weight: 500)
        try? text.measure(WindowsFoundation.Size(width: .infinity, height: .infinity))
        let measured = Double(text.desiredSize.width)
        return SidebarAddressPanel.width(textWidth: address.isEmpty ? 0 : measured, available: available)
    }

    private func applyTheme() {
        root.requestedTheme = dark ? .dark : .light
        root.background = barFill
        field.foreground = ink
        glyph.foreground = secondaryInk
        divider.background = dark ? UI.brush(255, 255, 255, alpha: 20) : UI.brush(0, 0, 0, alpha: 20)
        hintLabel.foreground = dark ? UI.brush(255, 255, 255, alpha: 85) : UI.brush(0, 0, 0, alpha: 85)
        orLabel.foreground = hintLabel.foreground
        for label in [keycapLabel, spaceKeycapLabel] {
            label.foreground = dark ? UI.brush(255, 255, 255, alpha: 170) : UI.brush(0, 0, 0, alpha: 170)
        }
        for cap in [keycap, spaceKeycap] { cap.background = dark ? UI.brush(255, 255, 255, alpha: 12) : UI.brush(0, 0, 0, alpha: 10) }
        infoGlyph.foreground = dark ? UI.brush(148, 146, 140) : UI.brush(0, 0, 0, alpha: 140)
        let tones = self.tones
        info.background = Self.brush(tones.badge)
        // The banner's buttons in the space's focus colour over black (CommandBarTones).
        for button in [noticeSettings, noticeDismiss] {
            button.background = Self.brush(tones.noticeButtonFill)
            button.borderBrush = Self.brush(tones.noticeButtonOutline)
        }
    }

    /// The bar's own fill, or (#457, Settings ▸ Advanced, off by default) the site's colour while its
    /// Tab search is on (CraCore ScopedSearchFill, as the Mac's bar).
    private var barFill: Brush {
        if case .site(let site)? = scope {
            let spaceRGB = HexColor.components(space.accent ?? space.colors.first ?? "#5C6BC0").map { RGB($0.r, $0.g, $0.b) } ?? RGB(0.36, 0.42, 0.75)
            if let fill = ScopedSearchFill.fill(enabled: store.settings.commandBarSiteColor, siteColor: site.color, space: spaceRGB, dark: dark) {
                return UI.brush(UI.byte(fill.r), UI.byte(fill.g), UI.byte(fill.b))
            }
        }
        return dark ? UI.brush(32, 32, 36) : UI.brush(249, 249, 251)
    }

    private func render() {
        root.background = barFill
        let scoped = scope != nil
        if isOpen, CommandBarScopeMotion.bounces(from: shownScopeActive, to: scoped) {
            let color: String? = if case .site(let site)? = scope { site.color } else { nil }
            startScopeMotion(color: color)
        }
        shownScopeActive = isOpen && scoped
        let items = result.items
        // A site's scope reads "Search…", ChatGPT's "Send a Message…" (SiteSearch.placeholder, #828).
        let scopedPlaceholder: String
        if case .site(let site)? = scope { scopedPlaceholder = site.placeholder } else { scopedPlaceholder = L10n.tr("Search…") }
        field.placeholderText = scope != nil ? scopedPlaceholder : mode == .newTab ? L10n.tr("Search or Enter URL…") : L10n.tr("Edit URL or search…")
        pill.visibility = scope == nil ? .collapsed : .visible
        if let scope {
            pillLabel.text = scope.name
            if case .site(let site) = scope, let color = site.color { pill.background = UI.brush(color) } else {
                pill.background = Self.brush(tones.selection.rgb)
            }
        }
        // Arc shows no hint for the actions Tab offers on the empty field.
        let offered = scope == nil && !previewing && result.scope != .actions ? result.scope : nil
        let offeredHint = offered.map { CommandBarScopeHint(text: $0.hint, acceptsSpace: result.scopeAcceptsSpace) }
        hint.visibility = offeredHint == nil ? .collapsed : .visible
        if let offeredHint {
            hintLabel.text = offeredHint.text  // "Search YouTube", "Ask ChatGPT" (#828)
            orLabel.visibility = offeredHint.showsSpace ? .visible : .collapsed
            spaceKeycap.visibility = offeredHint.showsSpace ? .visible : .collapsed
        }
        showLeading(leadingGlyph())
        let showsBanner = showsNoticeBanner
        info.visibility = showsNoticeBadge ? .visible : .collapsed
        banner.visibility = showsBanner ? .visible : .collapsed
        divider.visibility = compact || (items.isEmpty && !showsBanner) ? .collapsed : .visible
        rowsPanel.visibility = items.isEmpty ? .collapsed : .visible
        let tint = highlight
        let count = visibleCount
        firstVisible = CommandBarRowWindow.scrolled(first: firstVisible, by: 0, count: items.count, shown: count)
        for (slot, row) in rows.enumerated() {
            let i = firstVisible + slot
            guard slot < count, i < items.count else {
                row.root.visibility = .collapsed
                continue
            }
            row.root.visibility = .visible
            let icon = items[i].faviconKey.flatMap { favicons.bitmap(forKey: $0, onDark: dark) }
            let space: Space?
            switch items[i].kind {
            case .switchSpace(let id), .moveToSpace(let id): space = store.space(id)
            default: space = nil
            }
            row.show(items[i], favicon: icon, space: space, selected: i == selectedIndex, tint: tint, ink: ink, secondary: secondaryInk,
                     compact: compact)
        }
        let rowsHeight = compact ? SidebarAddressPanel.height(rows: count) : Self.height(forRows: count)
        onResize(rowsHeight + (showsBanner ? SearchSuggestionsNotice.bannerHeight + (items.isEmpty ? 1 : 0) : 0))
    }

    // MARK: Entering a scope (Arc's CommandBarContainer, 1.171)

    /// The bar bounces, and a site's colour (`color`) washes through it (CommandBarScopeMotion).
    private func startScopeMotion(color: String?) {
        if let color {
            splash.background = UI.brush(color)
            splash.cornerRadius = root.cornerRadius
        }
        splash.opacity = 0
        splashing = color != nil
        bounceTransform.centerX = root.actualWidth / 2
        bounceTransform.centerY = root.actualHeight / 2
        motionStart = Date()
        if motionTimer == nil {
            guard let timer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer() else { return }
            timer.interval = WindowsFoundation.TimeSpan(duration: 16 * 10_000)
            timer.isRepeating = true
            timer.tick.addHandler { [weak self] _, _ in self?.scopeMotionFrame() }
            motionTimer = timer
        }
        try? motionTimer?.start()
        scopeMotionFrame()
    }

    private var splashing = false

    private func scopeMotionFrame() {
        guard let motionStart else { return stopScopeMotion() }
        let t = Date().timeIntervalSince(motionStart)
        let scale = CommandBarScopeMotion.scale(at: t)
        bounceTransform.scaleX = scale
        bounceTransform.scaleY = scale
        splash.opacity = splashing ? CommandBarScopeMotion.splash(at: t) : 0
        if t >= max(2 * CommandBarScopeMotion.bounceDuration, splashing ? CommandBarScopeMotion.splashDuration : 0) { stopScopeMotion() }
    }

    private func stopScopeMotion() {
        try? motionTimer?.stop()
        motionStart = nil
        bounceTransform.scaleX = 1
        bounceTransform.scaleY = 1
        splash.opacity = 0
    }

    /// The glyph before the text (CommandBarGlyph): what Return does, the highlighted row's
    /// favicon or symbol; a magnifier before anything is typed, the page's favicon on Ctrl+L.
    private func leadingGlyph() -> CommandBarGlyph {
        let untouched = !previewing && (query.isEmpty || query == openedPrefill)
        let row = result.items.indices.contains(selectedIndex) ? result.items[selectedIndex] : nil
        return CommandBarGlyph.resolve(
            editingURL: mode == .editURL && openedPrefill != nil && scope == nil, untouched: untouched,
            // Actions run the row, not a search: Arc shows the row's glyph once something is typed.
            scoped: scope != nil && scope != .actions,
            pageFaviconKey: openedPrefill.flatMap(FaviconKey.sectionKey(for:)),
            row: row.map { (faviconKey: $0.faviconKey, symbol: WinGlyph.symbol(for: $0)) },
            hasFavicon: { [favicons] in favicons.has($0) })
    }

    private func showLeading(_ leading: CommandBarGlyph) {
        if case .favicon(let key) = leading, let bitmap = favicons.bitmap(forKey: key, onDark: dark) {
            leadingFavicon.source = bitmap
            leadingFavicon.visibility = .visible
            glyph.visibility = .collapsed
            return
        }
        if case .symbol(let symbol) = leading { glyph.glyph = WinGlyph.code(symbol) } else { glyph.glyph = WinGlyph.code("globe") }
        leadingFavicon.visibility = .collapsed
        glyph.visibility = .visible
    }

    /// One row: glyph, title, " — " and the subtitle, and what Return does at the end.
    @MainActor
    final class Row {
        let root = Border()
        private let grid = Grid()
        private let icon = FontIcon()
        private let favicon = WinUI.Image()
        private let title = TextBlock()
        private let subtitle = TextBlock()
        private let trailing = TextBlock()
        /// Arc's "Focus on <space>": the space in a pill after the title, its icon then its name (CraCore
        /// CommandBarSpaceRow).
        private let pill = Border()
        private let pillIcon = SpaceMark()
        private let pillName = TextBlock()
        private let pillRow = StackPanel()
        private let pillTail = TextBlock()
        /// A Move Tab to <space> row's space icon, before what Return does.
        private let trailingMark = SpaceMark()
        private let trailingStack = StackPanel()

        init() {
            root.height = CommandBarView.rowHeight
            root.cornerRadius = CornerRadius(topLeft: 8, topRight: 8, bottomRight: 8, bottomLeft: 8)
            root.padding = Thickness(left: 12, top: 0, right: 14, bottom: 0)
            root.background = UI.clear
            for width in [UI.pixels(32), UI.auto, UI.star, UI.auto] { grid.columnDefinitions.append(UI.column(width)) }
            icon.fontSize = 16
            icon.verticalAlignment = .center
            icon.horizontalAlignment = .left
            favicon.width = 16
            favicon.height = 16
            favicon.stretch = .uniform
            favicon.verticalAlignment = .center
            favicon.horizontalAlignment = .left
            grid.children.append(favicon)
            // Arc's type (CraCore CommandBarType, #1759): 13 pt medium titles, pill names and trailing words.
            title.fontSize = Double(CommandBarType.titleSize)
            title.fontWeight = commandBarWeight(CommandBarType.titleWeight)
            title.textTrimming = .characterEllipsis
            title.verticalAlignment = .center
            title.maxWidth = 420
            subtitle.fontSize = 13
            subtitle.textTrimming = .characterEllipsis
            subtitle.verticalAlignment = .center
            trailing.fontSize = Double(CommandBarType.trailingSize)
            trailing.fontWeight = commandBarWeight(CommandBarType.trailingWeight)
            trailing.verticalAlignment = .center
            trailing.margin = Thickness(left: 6, top: 0, right: 0, bottom: 0)
            trailingStack.orientation = .horizontal
            trailingStack.verticalAlignment = .center
            trailingStack.margin = Thickness(left: 12, top: 0, right: 0, bottom: 0)
            trailingStack.children.append(trailingMark.root)
            trailingStack.children.append(trailing)
            let corner = Double(CommandBarSpaceRow.pillCorner)
            pill.cornerRadius = CornerRadius(topLeft: corner, topRight: corner, bottomRight: corner, bottomLeft: corner)
            pill.height = Double(CommandBarSpaceRow.pillHeight)
            pill.padding = Thickness(left: Double(CommandBarSpaceRow.iconInset), top: 0, right: Double(CommandBarSpaceRow.nameInset), bottom: 0)
            pill.margin = Thickness(left: Double(CommandBarSpaceRow.pillGap), top: 0, right: 0, bottom: 0)
            pill.horizontalAlignment = .left
            pill.verticalAlignment = .center
            pillName.fontSize = Double(CommandBarType.titleSize)
            pillName.fontWeight = commandBarWeight(CommandBarType.titleWeight)
            pillName.textTrimming = .characterEllipsis
            pillName.verticalAlignment = .center
            let inPill = StackPanel()
            inPill.orientation = .horizontal
            inPill.verticalAlignment = .center
            inPill.children.append(pillIcon.root)
            inPill.children.append(pillName)
            pill.child = inPill
            pillTail.fontSize = Double(CommandBarType.titleSize)
            pillTail.fontWeight = commandBarWeight(CommandBarType.titleWeight)
            pillTail.verticalAlignment = .center
            pillRow.orientation = .horizontal
            pillRow.children.append(pill)
            pillRow.children.append(pillTail)
            grid.children.append(pillRow)
            try? Grid.setColumn(pillRow, 2)
            let parts: [FrameworkElement] = [icon, title, subtitle, trailingStack]
            for (i, part) in parts.enumerated() {
                grid.children.append(part)
                try? Grid.setColumn(part, Int32(i))
            }
            root.child = grid
        }

        /// `favicon`: the row's site icon when there is one (CommandBarRowView), else its glyph.
        /// `compact`: the address panel's row, its title in 13 pt without its address (#663).
        func show(_ s: Suggestion, favicon image: WriteableBitmap?, space: Space?, selected: Bool, tint: Brush, ink: Brush, secondary: Brush,
                  compact: Bool = false) {
            root.background = selected ? tint : UI.clear
            favicon.source = image
            favicon.visibility = image == nil ? .collapsed : .visible
            icon.visibility = image == nil ? .visible : .collapsed
            icon.glyph = WinGlyph.code(WinGlyph.symbol(for: s))
            icon.foreground = selected ? ink : secondary
            let pillName = s.pillName
            let words = pillName == nil ? (lead: s.title, tail: "") : CommandBarSpaceRow.words
            title.text = words.lead
            pillTail.text = words.tail
            pillTail.foreground = ink
            let gap = Double(CommandBarSpaceRow.pillGap)
            pill.margin = Thickness(left: words.lead.isEmpty ? 0 : gap, top: 0, right: words.tail.isEmpty ? 0 : gap, bottom: 0)
            title.foreground = ink
            subtitle.text = s.subtitle.isEmpty || pillName != nil ? "" : "  —  \(s.subtitle)"
            subtitle.visibility = pillName == nil && !compact ? .visible : .collapsed
            title.fontSize = compact ? SidebarAddressPanel.fontSize : Double(CommandBarType.titleSize)
            // The panel is as narrow as 350: its titles take the star column (the subtitle's, which it
            // doesn't show) and trim there, so what Return does stays in sight.
            try? Grid.setColumn(title, compact && pillName == nil ? 2 : 1)
            title.maxWidth = compact && pillName == nil ? .infinity : 420
            subtitle.foreground = secondary
            pillRow.visibility = pillName == nil ? .collapsed : .visible
            if let pillName {
                // White at 13 % on the selected row (measured on Arc); unselected, a faint fill of the ink.
                pill.background = selected ? UI.brush(255, 255, 255, alpha: UI.byte(CommandBarSpaceRow.selectedPillWhite))
                    : UI.brush(128, 128, 128, alpha: 18)
                self.pillName.text = pillName
                self.pillName.foreground = ink
                pillIcon.show(space, size: 11, ink: ink)
                self.pillName.margin = Thickness(left: pillIcon.isShown ? Double(CommandBarSpaceRow.iconToName) : 0, top: 0, right: 0, bottom: 0)
            }
            trailingMark.show(pillName == nil ? space : nil, size: 13, ink: selected ? ink : secondary)
            trailing.text = s.trailing.map { s.tabID != nil ? "\($0)  →" : $0 } ?? ""
            trailing.margin = Thickness(left: trailingMark.isShown && !trailing.text.isEmpty ? 6 : 0, top: 0, right: 0, bottom: 0)
            trailing.foreground = selected ? ink : secondary
        }
    }

    /// A space's icon as the bar draws it: its symbol as a Segoe Fluent Icons glyph when Windows has one, else its
    /// emoji, else nothing (the Mac's SpaceMenuIcon).
    @MainActor
    final class SpaceMark {
        let root = Grid()
        private let glyph = FontIcon()
        private let emoji = TextBlock()
        private(set) var isShown = false

        init() {
            root.verticalAlignment = .center
            glyph.verticalAlignment = .center
            emoji.verticalAlignment = .center
            root.children.append(glyph)
            root.children.append(emoji)
            root.visibility = .collapsed
        }

        func show(_ space: Space?, size: Double, ink: Brush) {
            let icon = space?.icon
            let symbol = icon?.symbol.flatMap(WinGlyph.known)
            let text = icon?.emoji ?? ""
            glyph.visibility = symbol == nil ? .collapsed : .visible
            emoji.visibility = symbol == nil && !text.isEmpty ? .visible : .collapsed
            if let symbol {
                glyph.glyph = symbol
                glyph.fontSize = size
                glyph.foreground = ink
            } else {
                emoji.text = text
                emoji.fontSize = size
            }
            isShown = symbol != nil || !text.isEmpty
            root.visibility = isShown ? .visible : .collapsed
        }
    }
}

/// CraCore's CommandBarType weights as WinUI's.
private func commandBarWeight(_ weight: CommandBarType.Weight) -> UWP.FontWeight {
    switch weight {
    case .regular: UWP.FontWeight(weight: 400)
    case .medium: UWP.FontWeight(weight: 500)
    case .semibold: UWP.FontWeight(weight: 600)
    }
}
