import CraCEFWin
import CraCore
import Foundation
import WinAppSDK
import WinSDK

/// What a BrowserWindow asks of the app: another window, and its own going.
@MainActor
protocol BrowserWindowHost: AnyObject {
    /// Every browser window, for what acts on a tab's pages wherever they are (Unload Tab).
    var browserWindows: [BrowserWindow] { get }
    /// Arc's New Window (Ctrl+N) or New Incognito Window (Ctrl+Shift+N).
    func openNewWindow(incognito: Bool)
    /// Arc's Blank Window (the command bar's Blank Window): a window with a sidebar of its own.
    func openBlankWindow()
    /// A Blank Window's "Move to…": its tabs to the top of the space's Today, the one it had open
    /// shown with its page in the space's window, and the Blank Window closed.
    func moveBlankWindow(_ window: BrowserWindow, toSpace space: UUID)
    /// A tab dragged out of every Cra window (#219): it moves into a new Blank Window the size of
    /// `source`, centred where it was let go, its page as it was.
    func tearOffTab(_ id: UUID, atScreenX x: Int, y: Int, from source: BrowserWindow)
    /// New Little Window (Ctrl+Alt+N): an empty one asking for an address.
    func newLittleWindow()
    /// Close Little Windows: each archives its page.
    func closeLittleWindows()
    /// A page's Open Link in Little Window: one for `url`, in front, its links going to `space`.
    @discardableResult func openLinkInLittleWindow(_ url: String, space: UUID?, fromTab: UUID?) -> Bool
    func windowDidClose(_ window: BrowserWindow)
    /// Arc's Peek over `window`, from its tab `fromTab`: one at a time over a window.
    @discardableResult func openPeek(url: String, over window: BrowserWindow, fromTab: UUID?) -> LittleWindow?
    /// Pause All Media in every window, Little Window and Peek; `report` gets the toast's text
    /// and, when a page kept playing, its Show.
    func pauseAllMedia(report: @escaping (String, ToastView.Action?) -> Void)
    /// Closing `window` may go on now. Closing the last browser window with no Little Window
    /// open quits Cra, which may ask first (QuitPrompt): then false, and the window is asked to
    /// close again once the user says Quit.
    func confirmQuit(closing window: BrowserWindow) -> Bool
    /// A chrome:// or extension page as a tab (the Mac's openExtensionPage): in `window`, or the
    /// normal window used last when that's incognito or a Blank Window; `singleton` selects a tab
    /// already showing it instead of opening another.
    func openExtensionPage(_ url: String, profile: String, from window: BrowserWindow?, singleton: Bool)
    /// A page in a new tab in tab container `container` (#1535): in the window's space when it is on Default, else
    /// one on Default (a new one when every space is on a profile), as the Mac's useContainerSpace picks.
    func openInContainer(_ url: String, container: UUID)
    func closePeeks(over window: BrowserWindow)
    func hasPeek(over window: BrowserWindow) -> Bool
    /// A Peek over `window` is on screen and not on its way out (closing, or its page moved
    /// into a tab).
    func hasShowingPeek(over window: BrowserWindow) -> Bool
    /// That Peek takes the keyboard back.
    func focusPeek(over window: BrowserWindow)
    /// The window moved or changed size: its Peek follows.
    func repositionPeeks(over window: BrowserWindow)
}

/// The app's browser windows, one per window session in the store (AppDelegate's mainWindows
/// and openNewWindow on the Mac), and its Little Windows (littleWindows). Closing one of several
/// browser windows ends its session; closing the last quits and keeps it, so the next launch
/// opens the same windows where they were. Cra waits for its Little Windows to close first.
@MainActor
final class WindowList: BrowserWindowHost {
    private let store: SidebarStore
    private let dispatcher: WinAppSDK.DispatcherQueue
    private(set) var windows: [BrowserWindow] = []
    var browserWindows: [BrowserWindow] { windows }
    private(set) var littleWindows: [LittleWindow] = []
    private lazy var clock = WinScheduler(queue: dispatcher)
    /// One quit question at a time (#426): another Alt+F4 while it's open asks nothing.
    private var quitRequests = QuitRequests()
    /// Arc cascades a new window this far right and down from the one in use (22 pt on the
    /// Mac), in DIPs.
    private static let cascadeStep = 22.0

    init(store: SidebarStore, dispatcher: WinAppSDK.DispatcherQueue) {
        self.store = store
        self.dispatcher = dispatcher
        // Whether a tab has a page in any window (the store asks before it unloads or sleeps one).
        store.hasPage = { [weak self] id in self?.windows.contains { $0.hasPage(id) } ?? false }
        // The copy starts at its address: stock CEF can't copy the page's own history and session storage.
        store.duplicatePage = { [weak self] source, copy in
            self?.windows.first { $0.hasPage(source) }?.loadBehind(copy)
        }
        WebPage.boostLinkClicked = { [weak self] url, page in self?.offerBoost(url, from: page) }
        // A tip over a browser window takes its space's tones; Little Windows keep Little Arc's navy.
        ArcTip.tones = { [weak self] hwnd in self?.windows.first { $0.nativeHandle == hwnd }?.tooltipTones }
    }

    /// The saved windows, each where it was if that's still on a monitor. Incognito sessions are
    /// never saved, so none come back.
    func restore(onboarding: Bool) {
        let areas = HostWindow.workAreas
        for session in store.prefs.windows where !session.isIncognito {
            let frame = session.frame.flatMap(WindowFrame.init(string:)).flatMap { $0.isReachable(in: areas) ? $0 : nil }
            open(session, frame: frame, newWindow: false)
        }
        if windows.isEmpty, let first = store.prefs.windows.first {
            open(first, frame: nil, newWindow: false)
        }
        windows.first?.activate()
        for window in windows { window.playLaunchShimmer(onboarding: onboarding) }
        loadPinnedTabs()
    }

    /// Settings ▸ Tabs ▸ "Load pinned tabs when Cra opens" (AppDelegate.loadPinnedTabsAtLaunch on the Mac, #1283): every
    /// Favorite and pinned tab loads behind the open tab, in the window in use (PinnedLaunchLoad).
    private func loadPinnedTabs() {
        guard store.settings.loadPinnedTabsOnLaunch else { return }
        let containers = store.orderedSpaces.flatMap { [$0.favoritesContainerID, $0.pinnedContainerID] }
        for (i, id) in PinnedLaunchLoad.tabs(in: containers, item: { [store] in store.item($0) }).enumerated() {
            _ = clock.after(BackgroundTabLoad.pinnedDelay(index: i)) { [weak self] in
                guard let self, self.store.settings.loadPinnedTabsOnLaunch else { return }
                let normal = self.windows.filter { !$0.isStandalone }
                (normal.first { $0.windowID == self.store.lastNormalWindowID } ?? normal.last)?.loadBehind(id)
            }
        }
    }

    /// The browser window in use last, which `restore` brings to the front.
    var windowInUse: BrowserWindow? {
        windows.first { $0.windowID == store.activeWindowID } ?? windows.first
    }

    func openNewWindow(incognito: Bool) {
        openNewWindow(incognito: incognito, blank: false)
    }

    /// A Shift-clicked link from a Peek or a Little Window (WindowLinkClick.newWindow, #1771): a new browser window in
    /// front on `space`, cascaded off the one in use, with the link as its tab (AppDelegate.openLink(in: .new) on the
    /// Mac). A private page's opens a private window.
    func openLinkInNewWindow(_ url: String, space: UUID, incognito: Bool) {
        let current = windows.first { $0.windowID == store.activeWindowID } ?? windows.last
        var frame: WindowFrame?
        if let current, let area = current.workArea {
            frame = current.frame.cascaded(step: Self.cascadeStep * current.scale, within: area)
        }
        let target = store.space(space) != nil && !store.isStandalone(space: space) ? space : store.focusedSpaceID(window: store.lastNormalWindowID)
        let session = incognito ? store.addIncognitoWindow(frame: frame?.string) : store.addWindow(spaceID: target, frame: frame?.string)
        _ = store.createTab(url: url, in: incognito ? nil : target, window: session.id)
        open(session, frame: frame, newWindow: false)?.activate()
    }

    func openBlankWindow() {
        openNewWindow(incognito: false, blank: true)
    }

    private func openNewWindow(incognito: Bool, blank: Bool) {
        let current = windows.first { $0.windowID == store.activeWindowID } ?? windows.last
        var frame: WindowFrame?
        if let current, let area = current.workArea {
            frame = current.frame.cascaded(step: Self.cascadeStep * current.scale, within: area)
        }
        let fromSpace = current.map { store.focusedSpaceID(window: $0.windowID) }
            ?? store.focusedSpaceID(window: store.lastNormalWindowID)
        let session = incognito ? store.addIncognitoWindow(frame: frame?.string)
            : blank ? store.addBlankWindow(frame: frame?.string, profileID: store.profileID(space: fromSpace))
            : store.addWindow(spaceID: store.focusedSpaceID(window: store.lastNormalWindowID), frame: frame?.string)
        open(session, frame: frame, newWindow: true)?.activate()
    }

    func tearOffTab(_ id: UUID, atScreenX x: Int, y: Int, from source: BrowserWindow) {
        guard store.item(id)?.isTab == true, !store.isIncognito(item: id) else { return }
        let size = source.frame
        let area = HostWindow.workArea(atX: x, y: y) ?? source.workArea ?? size
        let frame = TabTearOff.frame(width: size.width, height: size.height, droppedAtX: Double(x), y: Double(y),
                                     workArea: area, scale: source.scale)
        let session = store.addBlankWindow(frame: frame.string)
        // Pinned tabs (favorites included) stay in their space with their live page. Arc and the
        // Mac open a copy in the new Blank Window; only a Today tab moves (upstream #219).
        if TabTearOff.copiesTab(pinned: store.isPinned(id)) {
            store.copyToBlankWindow(id, window: session.id)
            open(session, frame: frame, newWindow: false)?.activate()
            return
        }
        store.moveToBlankWindow(id, window: session.id)
        // Handed over before the new window makes a page of its own for the tab.
        let page = source.releasePage(id)
        guard let window = open(session, frame: frame, newWindow: false) else { page?.close(); return }
        store.activeWindowID = window.windowID
        if let page { window.adopt(page, for: id) }
        window.activate()
    }

    func moveBlankWindow(_ window: BrowserWindow, toSpace space: UUID) {
        guard window.isBlank, store.space(space) != nil, !store.isStandalone(space: space) else { return }
        let open = store.moveBlankWindowTabs(window.windowID, toSpace: space)
        guard let target = normalWindow(forSpace: space, excluding: window) else { return }
        store.activeWindowID = target.windowID
        if let open {
            store.selectTab(open, window: target.windowID)
            if let page = window.releasePage(open) {
                if page.profilePath == store.profilePath(item: open) { target.adopt(page, for: open) }
                else { page.close() }
            }
        } else {
            store.focusSpace(space, window: target.windowID)
        }
        window.requestClose()
        target.activate()
    }

    func windowDidClose(_ window: BrowserWindow) {
        windows.removeAll { $0 === window }
        // Standalone sessions always end, even when this was the last on-screen window. A normal
        // session may still be kept in the store while Cra has no browser window open.
        if window.isStandalone { store.removeWindow(window.windowID) }
        guard !windows.isEmpty else {
            if window.isIncognito {
                WinBoosts.shared.endPrivateSession()
                cra_cef_end_incognito_session()
            }
            // The last window: Cra quits and the session stays for the next launch, once no
            // Little Window is open either (a page moved out of one reopens the window).
            if littleWindows.isEmpty { noWindowsLeft() }
            return
        }
        // The last normal window keeps its session while private ones stay open, so the next
        // launch still has it; any other ends (an incognito one's tabs go with it).
        // A Blank Window's session goes with it, its space too (SidebarStore.removeWindow).
        if !window.isStandalone, windows.contains(where: { !$0.isStandalone }) {
            store.removeWindow(window.windowID)
        }
        if window.isIncognito, !windows.contains(where: \.isIncognito) {
            // The last private window: its cookies and storage go too.
            WinBoosts.shared.endPrivateSession()
            cra_cef_end_incognito_session()
        }
        if !windows.contains(where: { $0.windowID == store.activeWindowID }), let next = windows.last {
            store.activeWindowID = next.windowID
        }
    }

    /// Every window's frame into its session, before the store saves at quit.
    func saveFrames() {
        for w in windows { w.saveFrame() }
    }

    // MARK: Little Windows

    func newLittleWindow() {
        openLittleWindow(url: "", opener: nil, activate: true)
    }

    @discardableResult func openLinkInLittleWindow(_ url: String, space: UUID?, fromTab: UUID?) -> Bool {
        openLittleWindow(url: url, opener: nil, activate: true, space: space, fromTab: fromTab) != nil
    }

    /// A Little Window on `url` ("" asks for an address; nil hosts `opener`'s window.open),
    /// cascaded off the ones already open (AppDelegate.openLittleWindow on the Mac). `space`: the
    /// space a cra://open named, which its "Open in" names.
    @discardableResult
    func openLittleWindow(url: String?, opener: WebPage?, activate: Bool, space: UUID? = nil, popupURL: String = "", fromTab: UUID? = nil) -> LittleWindow? {
        do {
            // Peeks and windows out of sight don't push it off the middle (#1871).
            let cascade = LittleWindowPlacement.cascade(littleWindows.map(\.placement))
            let w = try LittleWindow(store: store, url: url, opener: opener, index: cascade, scale: scaleUnderPointer(),
                                     dispatcher: dispatcher, list: self, fromTab: fromTab, space: space, popupURL: popupURL)
            littleWindows.append(w)
            if activate { w.activate() }
            return w
        } catch {
            print("The Little Window could not be made: \(error)")
            return nil
        }
    }

    func closeLittleWindows() {
        for w in littleWindows { w.requestClose() }
    }

    func littleWindowDidClose(_ window: LittleWindow) {
        littleWindows.removeAll { $0 === window }
        if let parent = window.peekParent { parent.peekDidClose() }
        if windows.isEmpty, littleWindows.isEmpty { noWindowsLeft() }
    }

    /// Nothing of Cra is on screen: it quits, or with Settings ▸ Advanced ▸ "Keep Cra in the
    /// notification area" (#231) keeps running behind the icon, the last window's session kept
    /// as a quit keeps it, so a click on the icon or Ctrl+Alt+N opens a window at once.
    private func noWindowsLeft() {
        guard MenuBarMode.lastWindowCloses(enabled: store.settings.keepInMenuBar) == .stayInMenuBar else { return PostQuitMessage(0) }
        store.saveAll()
        print("Cra: last window closed, Cra stays in the notification area")
    }

    /// Whether Cra is running with no window, behind its notification-area icon.
    var isEmpty: Bool { windows.isEmpty && littleWindows.isEmpty }

    /// The notification-area icon's Quit Cra: a real quit, asked as closing the last window asks
    /// (over the window in use, or the last one opened again to ask). Every window's session
    /// stays for the next launch.
    func quitFromNotificationArea() {
        switch quitRequests.begin() {
        case .quitting: return PostQuitMessage(0)
        case .asking: return
        case .new: break
        }
        let prompt = QuitPrompt.on(source: .menuBarItem, downloadsRunning: DownloadHistory.shared.hasRunningDownloads,
                                   warnBeforeQuitting: store.settings.warnBeforeQuitting)
        guard let dialog = QuitDialog.asking(prompt), let window = windowInUse ?? lastNormalWindow() else {
            quitRequests.answered(quit: true)
            return PostQuitMessage(0)
        }
        window.activate()
        window.askToQuit(dialog) { [weak self] answer in
            guard let self else { return }
            var warn = self.store.settings.warnBeforeQuitting
            let quits = QuitDialog.apply(answer, warnBeforeQuitting: &warn)
            if warn != self.store.settings.warnBeforeQuitting { self.store.settings.warnBeforeQuitting = warn }
            self.quitRequests.answered(quit: quits)
            if quits { PostQuitMessage(0) }
        }
    }

    // MARK: Peek

    /// AppDelegate.openPeek on the Mac: the Peek before it over that window closes first, and the
    /// tab it came from wears the peeked page's favicon.
    @discardableResult func openPeek(url: String, over parent: BrowserWindow, fromTab: UUID?) -> LittleWindow? {
        closePeeks(over: parent)
        do {
            let w = try LittleWindow(store: store, url: url, opener: nil, index: 0, scale: parent.scale, dispatcher: dispatcher, list: self,
                                     peekOver: parent, fromTab: fromTab)
            littleWindows.append(w)
            parent.showPeekBadge(tab: fromTab, url: url)
            w.showPeek()
            return w
        } catch {
            print("The Peek could not be made: \(error)")
            return nil
        }
    }

    func closePeeks(over parent: BrowserWindow) {
        for w in littleWindows where w.peekParent === parent { w.requestClose() }
    }

    func hasPeek(over parent: BrowserWindow) -> Bool {
        littleWindows.contains { $0.peekParent === parent }
    }

    func hasShowingPeek(over parent: BrowserWindow) -> Bool {
        littleWindows.contains { $0.peekParent === parent && $0.isShowingPeek }
    }

    func focusPeek(over parent: BrowserWindow) {
        littleWindows.first { $0.peekParent === parent && $0.isShowingPeek }?.focusPeek()
    }

    func repositionPeeks(over parent: BrowserWindow) {
        for w in littleWindows where w.peekParent === parent { w.repositionPeek() }
    }

    /// Every Little Window's page into the Library, at quit.
    func archiveLittleWindows() {
        for w in littleWindows { w.archivePage() }
    }

    /// A Little Window's page into `space` as its selected tab, in the browser window already
    /// showing that space, else the one used last (SpaceWindow), which switches to it. The live
    /// page moves, history and sign-ins included (BrowserManager.adopt on the Mac).
    /// `into`: that window (a Peek's Expand, into the window under it).
    func adopt(_ page: WebPage, url: String, title: String, space: UUID, into: BrowserWindow? = nil) {
        if let into {
            store.activeWindowID = into.windowID
            let tab = store.createTab(url: url, title: title, in: space, select: true, window: into.windowID)
            into.adopt(page, for: tab.id)
            into.activate()
            return
        }
        if !windows.contains(where: { !$0.isStandalone }) {
            // Every browser window closed: the last one's session opens again with the page's tab
            // already selected, so it never makes a page for the tab it showed before.
            let session = closedNormalSession()
            store.activeWindowID = session.id
            let tab = store.createTab(url: url, title: title, in: space, select: true, window: session.id)
            guard let target = reopen(session) else { return page.close() }
            target.adopt(page, for: tab.id)
            target.activate()
            return
        }
        guard let target = normalWindow(forSpace: space) else { return page.close() }
        store.activeWindowID = target.windowID
        let tab = store.createTab(url: url, title: title, in: space, select: true, window: target.windowID)
        target.adopt(page, for: tab.id)
        target.activate()
    }

    /// A link another app opened Cra with (Cra as the default browser, an .html file from
    /// Explorer), where Air Traffic Control sends it (ExternalLink, AppDelegate.openExternalURL
    /// on the Mac). Never in a private window, as in Chrome. Of Cra's own cra:// links, other apps
    /// reach only ExternalLink.isUserFacing's, unless Cra started with CRA_SCRIPTING_URLS=1 (the
    /// Mac's scriptingURLs default).
    func openExternal(_ url: String) {
        // An `ext+container:` link (#1716) names its own container; it never loads as a page.
        if ContainerLink.isLink(url) { return offerContainerLink(url) }
        if BoostOffer.isLink(url) { return offerBoost(url, from: nil) }
        let target = ExternalLink.target(for: url, settings: store.settings, allowsScripting: Self.allowsScripting,
                                         spaceExists: { [store] in store.space($0) != nil })
        switch target {
        case .internalURL, .ignored: break
        case .littleWindow, .space, .mostRecentSpace: useNormalWindowOnCurrentDesktop()
        }
        switch target {
        case .internalURL:
            if let link = CraLink(url) { openCraLink(link) }
        case .ignored:
            print("Cra: ignored \(url) from another app (CRA_SCRIPTING_URLS=1 allows it)")
        case .littleWindow(let space):
            openLittleWindow(url: url, opener: nil, activate: true, space: space)
        case .space(let id):
            guard let target = normalWindow(forSpace: id) else { return }
            if store.settings.startOnNewTab { target.closeNewTabBar() }
            store.activeWindowID = target.windowID
            let tab = store.createTab(url: url, in: id, select: true, window: target.windowID, fresh: true)
            // Its first page may still redirect to a routed address (#868).
            target.beginRedirectRouting(for: tab.id, space: id)
            target.activate()
        case .mostRecentSpace:
            guard let target = lastNormalWindow() else { return }
            if store.settings.startOnNewTab { target.closeNewTabBar() }
            store.activeWindowID = target.windowID
            let tab = store.createTab(url: url, select: true, window: target.windowID, fresh: true)
            target.beginRedirectRouting(for: tab.id, space: store.focusedSpaceID(window: target.windowID))
            target.activate()
        }
    }

    func openInContainer(_ url: String, container: UUID) {
        guard let last = lastNormalWindow() else { return }
        let space = store.spaceForContainerTab(window: last.windowID) ?? store.focusedSpaceID(window: last.windowID)
        guard let target = normalWindow(forSpace: space) else { return }
        if store.settings.startOnNewTab { target.closeNewTabBar() }
        store.activeWindowID = target.windowID
        store.createTab(url: url, in: space, select: true, window: target.windowID, container: container)
        target.activate()
    }

    /// `ext+container:` links from other apps, scripts and the command line (#1716, the Mac's ContainerLinkOpen): a page
    /// in a new tab in the named container, made first when there is none by that name. The format is the Firefox
    /// extension's (ContainerLink). Asked about first, as that extension asks: a link could otherwise put a page in the
    /// container that holds the person's sign-ins, or fill the list with containers.
    private func offerContainerLink(_ link: String) {
        guard let window = lastNormalWindow() else { return }
        window.activate()
        guard let parsed = ContainerLink.parse(link) else {
            print("Cra: container link refused: no name, or not an http or https page")
            AppDialog(title: "Cra Can’t Open This Container Link",
                      message: "It needs a container name and a web page (http or https).").present(over: window.window) { _ in }
            return
        }
        let existing = parsed.existing(in: store.tabContainers)
        let site = URL(string: parsed.url)?.host ?? parsed.url
        let message = existing.map { "Another app asked to open \(parsed.url) in the “\($0.name)” container, with its sign-ins." }
            ?? "Another app asked to open \(parsed.url) in a new container named “\(parsed.name)”. Cra makes it for this page."
        print("Cra: container link offers \(site) in \(existing == nil ? "new" : "existing") container")
        AppDialog(title: "Open \(site) in “\(existing?.name ?? parsed.name)”?", message: message,
                  actions: [DialogAction(L10n.tr("Open")), .cancel]).present(over: window.window) { [weak self] picked in
            guard let self, picked == 0 else { return }
            // The list may have changed while the question was up.
            let container = parsed.existing(in: self.store.tabContainers)
                ?? self.store.addContainer(name: parsed.name, color: parsed.colorForNew(among: self.store.tabContainers))
            self.openInContainer(parsed.url, container: container.id)
            print("Cra: container link opened \(site) in \(container.name), \(self.store.tabContainers.count) containers")
        }
    }

    /// A shared boost (the gallery's Open in Cra button, #704; BoostOffer, the Mac's BoostInstall), from a page here or
    /// another app: asked about over the page's window, and nothing is added without a yes.
    private func offerBoost(_ link: String, from page: WebPage?) {
        let little = page?.delegate as? LittleWindow
        let browser = page?.delegate as? BrowserWindow
        guard let owner = little?.window ?? browser?.window ?? lastNormalWindow()?.window else { return }
        // One question at a time: a page asking again while it is up gets nothing.
        guard !AppDialog.isShowing(over: owner) else { return }
        if page == nil { lastNormalWindow()?.activate() }
        let offer = BoostOffer(link: link, boosts: WinBoosts.shared.boosts, enabled: store.settings.boostsEnabled)
        let from = page.map { URL(string: $0.currentURL)?.host ?? "a page" } ?? "another app"
        print("Cra: boost link from \(from) \(offer.boost.map { "offers \($0.host)" } ?? "refused: \(offer.prompt.title)")")
        AppDialog(offer.prompt).present(over: owner) { [weak self] picked in
            guard let self, picked == 0, let boost = offer.boost else { return }
            WinBoosts.shared.add(boost)
            self.store.settings.boostsEnabled = true
            print("Cra: boost added for \(boost.host)")
            (browser ?? self.lastNormalWindow())?.showToast(L10n.tr("Boost Added"))
        }
    }

    /// A page Chromium opened in a window of its own (an extension's options page from
    /// chrome://extensions, its chrome.tabs.create, its welcome page after an install): a tab in
    /// the browser window used last, in a space on the profile it came from, and an options page
    /// already open there is selected instead (ExtensionPagePlacement, the Mac's openExtensionPage).
    /// A command from `window` (Open Passwords) opens it there unless that window is incognito
    /// or a Blank Window, where Chrome's pages for the normal profile can't load (#107).
    func openExtensionPage(_ url: String, profile: String, from window: BrowserWindow? = nil, singleton: Bool = false) {
        guard let target = window.flatMap({ $0.isStandalone ? nil : $0 }) ?? lastNormalWindow() else { return }
        let page = { (u: String) in u.split(separator: "#", maxSplits: 1).first.map(String.init) ?? u }
        let space = { [store] (id: UUID) in ExtensionPagePlacement.Space(id: id, profile: store.profileDirectoryName(space: id)) }
        let open = store.allTabs().compactMap { [store] t -> (tab: UUID, space: UUID)? in
            guard t.tab.map({ page($0.url) == page(url) }) == true, let sid = store.spaceID(ofItem: t.id) else { return nil }
            return (t.id, sid)
        }
        let profilePath = store.profiles.first { $0.directoryName == profile }.flatMap { store.profilePath(profile: $0.id) }
        let options = ExtensionList.shared.entries(profilePath: profilePath, chromiumCache: store.chromiumCache).contains { e in
            e.manifest.optionsPath.map { page(url) == "chrome-extension://\(e.id)/\($0)" } ?? false
        }
        let placement = ExtensionPagePlacement.target(
            focused: space(store.focusedSpaceID(window: target.windowID)),
            spaces: store.orderedSpaces.filter { !store.isIncognito(space: $0.id) }.map { space($0.id) },
            profile: profile, openTabs: open, singleton: singleton || options)
        store.activeWindowID = target.windowID
        switch placement {
        case .select(let tab): store.selectTab(tab, window: target.windowID)
        case .create(let sid): store.createTab(url: url, in: sid, select: true, window: target.windowID)
        }
        target.activate()
    }

    /// Scripting and tests: every cra:// link, from any app.
    private static let allowsScripting = ProcessInfo.processInfo.environment["CRA_SCRIPTING_URLS"] == "1"

    /// A cra:// link (AppDelegate.handleInternalURL on the Mac). Background opens leave the
    /// app in use in front; other links bring the browser window used last forward.
    func openCraLink(_ link: CraLink) {
        switch link {
        case .commandBar(let query, let editURL):
            guard let target = lastNormalWindow() else { return }
            target.activate()
            target.openCommandBar(editURL ? .editURL : .newTab, query: query)
        case .dismiss:
            for w in windows { w.dismissTransientUI() }
            lastNormalWindow()?.activate()
        case .open(let url, let requested, let background, let little):
            // Web pages only from other apps (ExternalLink.isUserFacing); a space that is gone or
            // a private window's opens in the space in use, as on the Mac (#168).
            let space = requested.flatMap { store.space($0) != nil && !store.isIncognito(space: $0) ? $0 : nil }
            if little {
                openLittleWindow(url: url, opener: nil, activate: true, space: space)
                return
            }
            guard let target = space.flatMap({ normalWindow(forSpace: $0) }) ?? lastNormalWindow() else { return }
            store.activeWindowID = target.windowID
            // background=1: unread in the sidebar, the page in front staying.
            let tab = store.createTab(url: url, in: space, select: !background, window: target.windowID, fresh: true)
            if background { target.loadBehind(tab.id) }
            if InternalURLRaise.raises(host: "open", little: little, background: background, littleWindowIsKey: false) {
                target.activate()
            }
        case .action(let id):
            guard let target = lastNormalWindow() else { return }
            target.activate()
            if !target.perform(id) { print("Cra: cra://action/\(id) is not performed on Windows yet") }
        case .navigate(let url):
            guard let target = lastNormalWindow() else { return }
            target.activate()
            target.loadInSelectedTab(url)
        case .other(let host):
            print("Cra: cra://\(host) is not handled on Windows")
        }
    }

    /// The browser window used last, in front (reopened when only Little Windows were left).
    func showLastWindow() {
        lastNormalWindow()?.activate()
    }

    /// An open tab picked in a Little Window's command bar: shown in the browser window used last.
    func showTab(_ id: UUID) {
        guard let target = lastNormalWindow() else { return }
        store.activeWindowID = target.windowID
        store.selectTab(id, window: target.windowID)
        target.activate()
    }

    /// An archived tab picked in a Little Window's command bar: back in the browser window used last.
    func restoreArchived(_ id: UUID) {
        guard let target = lastNormalWindow() else { return }
        store.activeWindowID = target.windowID
        _ = store.restoreArchived(id)
        target.activate()
    }

    /// `url` in a new tab of the browser window used last, in front (a Little Window's notice link).
    func openInLastWindow(_ url: String) {
        guard let target = lastNormalWindow() else { return }
        store.activeWindowID = target.windowID
        store.createTab(url: url, select: true, window: target.windowID)
        target.activate()
    }

    /// Settings on `pane`, over the browser window used last.
    func openSettings(pane: DiaSettingsPane) {
        lastNormalWindow()?.openSettings(pane: pane)
    }

    /// An action a Little Window leaves to the browser window used last (Ctrl+N, Ctrl+, …).
    func confirmQuit(closing window: BrowserWindow) -> Bool {
        guard windows.count == 1, windows.first === window, littleWindows.isEmpty else { return true }
        // Kept in the notification area: the window closes and Cra stays, so nothing to ask.
        guard MenuBarMode.lastWindowCloses(enabled: store.settings.keepInMenuBar) == .quit else { return true }
        switch quitRequests.begin() {
        case .quitting: return true
        case .asking: return false
        case .new: break
        }
        let prompt = QuitPrompt.on(source: .appMenu, downloadsRunning: DownloadHistory.shared.hasRunningDownloads,
                                   warnBeforeQuitting: store.settings.warnBeforeQuitting)
        guard let dialog = QuitDialog.asking(prompt) else {
            quitRequests.answered(quit: true)
            return true
        }
        print("Cra: quit asks: \(dialog.title)")
        window.askToQuit(dialog) { [weak self, weak window] answer in
            guard let self else { return }
            var warn = self.store.settings.warnBeforeQuitting
            let quits = QuitDialog.apply(answer, warnBeforeQuitting: &warn)
            if warn != self.store.settings.warnBeforeQuitting { self.store.settings.warnBeforeQuitting = warn }
            self.quitRequests.answered(quit: quits)
            if quits { window?.requestClose() }
        }
        return false
    }

    func pauseAllMedia(report: @escaping (String, ToastView.Action?) -> Void) {
        let all = (windows.flatMap { $0.mediaPauseTargets() } + littleWindows.compactMap(\.mediaPauseTarget))
            .filter { MediaPause.isTarget($0.page, in: .everything) }
        PauseAllMedia.run(all, clock: clock) { result in
            print("Cra: pause all media: \(all.count) pages, paused \(result.paused.count), kept playing \(result.keptPlaying.map { all[$0].title })")
            let show = result.keptPlaying.first.map { i in ToastView.Action(title: "Show") { all[i].show() } }
            report(result.toast, show)
        }
    }

    func perform(_ id: String) -> Bool {
        lastNormalWindow()?.perform(id) ?? false
    }

    /// A Little Window's download, in the browser window used last's downloads list.
    func recordDownload(_ download: DownloadInfo, from page: WebPage) {
        lastNormalWindow()?.page(page, didUpdateDownload: download)
    }

    /// The normal browser window in use last; with none open, the last normal window's session
    /// opens again (it stayed while Little Windows were open).
    private func lastNormalWindow() -> BrowserWindow? {
        if let w = windows.first(where: { !$0.isStandalone && $0.windowID == store.lastNormalWindowID })
            ?? windows.last(where: { !$0.isStandalone }) {
            return w
        }
        return reopen(closedNormalSession())
    }

    /// A link from another app (#1930): the normal window in use, unless it is on a virtual desktop the user has left
    /// and another is on the one they're on (LinkWindow), so Windows doesn't switch desktops for it. A window Windows
    /// can't place counts as on this desktop: the link then goes where it always went.
    private func useNormalWindowOnCurrentDesktop() {
        let normal = normalWindowsFrontToBack()
        guard normal.count > 1, let inUse = lastNormalWindow() else { return }
        let candidates = normal.map {
            LinkWindow.Candidate(id: $0.windowID, onShowingDesktop: cra_window_on_current_desktop(UInt($0.nativeHandle)) != 0)
        }
        let chosen = LinkWindow.choose(inUse: inUse.windowID, windows: candidates)
        guard chosen != inUse.windowID else { return }
        print("Cra: link opens in the window on this desktop")
        store.activeWindowID = chosen
    }

    /// The normal browser windows, front to back.
    private func normalWindowsFrontToBack(excluding: BrowserWindow? = nil) -> [BrowserWindow] {
        let order = Self.zOrder()
        return windows.filter { !$0.isStandalone && $0 !== excluding }
            .sorted { (order.firstIndex(of: $0.window.hwnd) ?? .max) < (order.firstIndex(of: $1.window.hwnd) ?? .max) }
    }

    /// The session the last normal window left (kept while Little Windows stayed open).
    private func closedNormalSession() -> WindowSession {
        store.prefs.windows.first { !store.isStandalone(window: $0.id) && $0.id == store.lastNormalWindowID }
            ?? store.prefs.windows.first { !store.isStandalone(window: $0.id) }
            ?? store.addWindow(spaceID: store.focusedSpaceID(window: store.lastNormalWindowID), frame: nil)
    }

    private func reopen(_ session: WindowSession) -> BrowserWindow? {
        let areas = HostWindow.workAreas
        let frame = session.frame.flatMap(WindowFrame.init(string:)).flatMap { $0.isReachable(in: areas) ? $0 : nil }
        return open(session, frame: frame, newWindow: false)
    }

    private func normalWindow(forSpace space: UUID, excluding: BrowserWindow? = nil) -> BrowserWindow? {
        guard let last = lastNormalWindow() else { return nil }
        let normal = normalWindowsFrontToBack(excluding: excluding)
        let id = SpaceWindow.window(for: space, windows: normal.map { (id: $0.windowID, space: store.focusedSpaceID(window: $0.windowID)) },
                                    lastUsed: last.windowID)
        return normal.first { $0.windowID == id } ?? last
    }

    /// The browser window a Little Window's "Open in" would move its page to is in full screen (F11). Found without
    /// opening a window: with none open there is nothing in full screen (LittleWindowGreenButton, #1849).
    func openInTargetIsFullscreen(space: UUID) -> Bool {
        guard windows.contains(where: { !$0.isStandalone }) else { return false }
        return normalWindow(forSpace: space)?.window.isFullscreen == true
    }

    /// Top-level windows front to back (EnumWindows' order).
    private static func zOrder() -> [UInt] {
        var list: [UInt] = []
        let collect: WNDENUMPROC = { hwnd, context in
            guard let hwnd, let list = UnsafeMutablePointer<[UInt]>(bitPattern: Int(context)) else { return true }
            list.pointee.append(UInt(bitPattern: hwnd))
            return true
        }
        withUnsafeMutablePointer(to: &list) { pointer in
            _ = EnumWindows(collect, LPARAM(Int(bitPattern: pointer)))
        }
        return list
    }

    /// The scale of the monitor under the pointer, from a browser window on it (a guess the new
    /// Little Window corrects once it knows its own).
    private func scaleUnderPointer() -> Double {
        var p = POINT()
        if GetCursorPos(&p), let monitor = MonitorFromPoint(p, DWORD(MONITOR_DEFAULTTONEAREST)),
           let w = windows.first(where: { MonitorFromWindow(HWND(bitPattern: $0.window.hwnd), DWORD(MONITOR_DEFAULTTONEAREST)) == monitor }) {
            return w.scale
        }
        let dpi = GetDpiForSystem()
        return dpi > 0 ? Double(dpi) / 96 : 1
    }

    @discardableResult
    private func open(_ session: WindowSession, frame: WindowFrame?, newWindow: Bool) -> BrowserWindow? {
        do {
            let w = try BrowserWindow(store: store, session: session, frame: frame, newWindow: newWindow, dispatcher: dispatcher, host: self)
            windows.append(w)
            return w
        } catch {
            print("The window could not be made: \(error)")
            return nil
        }
    }
}
