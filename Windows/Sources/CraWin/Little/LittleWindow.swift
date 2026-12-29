import CraCore
import Foundation
import Observation
import UWP
import WinAppSDK
import WindowsFoundation
import WinSDK
import WinUI

/// Arc's Little Arc, Cra's Little Window (the Mac's LittleWindowController): one page in a small
/// window of its own, the navy strip over it (LittleStripView), opened with Ctrl+Alt+N from any
/// app and by links a Little Window's page opens in a new tab. "Open in <Space>" (Ctrl+O) moves the
/// live page into a browser window as a Today tab, history and sign-ins included; closing archives
/// it to the Library. Little Windows are normal browsing: never in a private window's profile.
///
/// The window keeps Windows' own title bar, in the strip's colour (the Mac hides its title bar
/// behind the strip, beside the traffic lights).
///
/// Arc's Peek is this window in peek mode (the Mac's LittleWindowController too): a card owned by
/// a browser window, over its page, with PeekBarView for a strip and PeekOverlays for the veil, the
/// click catcher and the round buttons beside it. Its page uses the profile of the tab it came
/// from; it is never archived, and Ctrl+Shift+T brings back the last one closed.
@MainActor
final class LittleWindow {
    let store: SidebarStore
    private weak var list: WindowList?
    private let dispatcher: WinAppSDK.DispatcherQueue
    private(set) var window: HostWindow!
    private let strip = LittleStripView()
    /// The page on screen; nil once it has moved into a browser window or closed.
    private(set) var page: WebPage?
    private(set) var zapShelf: ZapShelfWin?
    /// Pause All Media's view of the page (the Mac's mediaPauseTargets for a Little Window or Peek).
    private let mediaPauseID = UUID()
    var mediaPauseTarget: PauseAllMedia.Target? {
        guard let page, hasPage, !closing, !promoted else { return nil }
        return PauseAllMedia.Target(page: MediaPause.Page(id: mediaPauseID, window: peekParent?.windowID, space: targetSpaceID,
                                                          profile: profileID, loaded: true),
                                    web: page, title: title, show: { [weak self] in self?.activate() })
    }
    /// Every page this window made that Chromium hasn't finished closing (a profile change makes
    /// a new one): the window waits for them before it goes (CEF's DoClose order).
    private var livePages: Set<ObjectIdentifier> = []
    /// Hosts a page's window.open (a sign-in popup); its address arrives after it shows.
    private let isPopupHost: Bool
    private var url = ""
    private var title = ""
    /// The space "Open in" names.
    private var targetSpaceID: UUID
    /// The space a link asked for (cra://open?little=1&space=…, #168): "Open in" stays on it
    /// until the user switches spaces from this window's command bar.
    private var requestedSpaceID: UUID?
    /// The page's profile; nil is Default.
    private var profileID: UUID?
    /// Archived or moved into a browser window: a later close must not archive it again.
    private var promoted = false
    /// A Peek over this browser window, from its tab `peekSourceTab`.
    let isPeek: Bool
    private(set) weak var peekParent: BrowserWindow?
    let peekSourceTab: UUID?
    private var peekBar: PeekBarView?
    private var overlays: PeekOverlays?
    /// The page's colour, which the Peek's bar takes: its background, then its top right corner as drawn.
    private var stripColor = LittleStripColor()
    /// Whether Cra darkened the page when its colour was read last.
    private var pageDarkened: Bool?
    private var closing = false
    private var readyToClose = false
    private var closeTimer: WinAppSDK.DispatcherQueueTimer?
    private var refreshQueued = false
    private var reloadMenu: ReloadMenuController?
    /// The window's size when it was last saved or opened (a move alone isn't a resize).
    private var savedSize: (Double, Double) = (0, 0)

    private var engine: SuggestionEngine!
    private var commandBar: CommandBarView!
    private var commandWindow: FloatingWindow?
    private var commandBarHeight = CommandBarView.height(forRows: 0)
    private var commandBarDeactivated = false
    private var toast: ToastView!
    private var captureEditor: CaptureEditorWin?
    private var takingCapture = false
    /// Arc's link preview at the page's bottom left (#1771), with a Peek's or a Little Window's click words.
    private var linkPreview: LinkPreviewView?
    /// Little Arc's download card over the page's bottom left corner (#1928); never in a Peek.
    private var downloadCard: LittleDownloadCardView?
    /// The page's wait for its first response, as in a browser window (SlowResponseNotice).
    private var slowResponse = SlowResponseNotice()
    private var slowResponseShown = false
    private var slowResponseCheck: ScheduledWork?
    /// Use Both's check that the page kept a press (watchUseBoth).
    private var useBothWatch: ScheduledWork?
    /// A Peek's close waiting for a second one, with Close as the Confirm pill (attemptPeekClose).
    private var closeHold: PeekCloseHold?
    private var closeHoldReset: ScheduledWork?
    private lazy var clock = WinScheduler(queue: dispatcher)
    private var permissionQueue: [(page: WeakPage, origin: String, kinds: PermissionKinds, answer: (Bool) -> Void)] = []
    private let permissionPrompt = PermissionPromptView()
    private var permissionWindow: FloatingWindow?
    private var permissionHeight = 120.0

    var currentURL: String {
        let live = page?.currentURL ?? ""
        return live.isEmpty ? url : live
    }

    var hasPage: Bool { !currentURL.isEmpty && currentURL != "about:blank" }

    /// `url` nil makes a popup host for `opener`'s window.open; "" an empty window that asks for an
    /// address. `index`: Little Windows already open, for the cascade. `scale`: the DIP scale to
    /// place it with (the window corrects it once it knows its monitor's). `peekOver`: a Peek over
    /// that browser window, from its tab `fromTab`; `showPeek()` puts it on screen. `space`: the
    /// space a link named, which "Open in" then names. `popupURL`: where a popup host's popup goes.
    init(store: SidebarStore, url: String?, opener: WebPage?, index: Int, scale: Double,
         dispatcher: WinAppSDK.DispatcherQueue, list: WindowList, peekOver parent: BrowserWindow? = nil, fromTab: UUID? = nil,
         space: UUID? = nil, popupURL: String = "") throws {
        self.store = store
        self.list = list
        self.dispatcher = dispatcher
        isPopupHost = url == nil
        isPeek = parent != nil
        peekParent = parent
        peekSourceTab = parent == nil ? nil : fromTab
        // A Peek names the space of the window it covers.
        targetSpaceID = parent.map { store.focusedSpaceID(window: $0.windowID) } ?? store.littleWindowTarget(requested: space)
        requestedSpaceID = parent == nil ? space : nil
        // The page's sign-ins (#172): a link or popup from a Little Window stays in its page's
        // profile (Chromium hosts a popup in its opener's); a Peek or tab opened in a Little Window takes its tab’s, so a shared
        // favorite peeks in its list's profile; otherwise the target space's.
        if let opener {
            profileID = store.profileID(path: opener.profilePath)
        } else if let fromTab, store.item(fromTab) != nil, !store.isIncognito(item: fromTab) {
            profileID = store.profileID(item: fromTab)
        } else {
            profileID = store.littleWindowProfile(forSpace: targetSpaceID)
        }
        engine = SuggestionEngine(store: store) { WinKeyBindings.shared.barCommands(display: \.windowsDisplay) }
        commandBar = CommandBarView(engine: engine, store: store, windowID: parent?.windowID ?? store.lastNormalWindowID)
        commandBar.littleWindowSpace = { [weak self] in self?.targetSpaceID }
        commandBar.currentPageURL = { [weak self] in self?.currentURL }

        if let parent {
            let bar = PeekBarView()
            peekBar = bar
            window = try HostWindow(content: Grid(), topBar: bar.root, sidebarWidth: 0, owner: parent.window)
            window.topBarHeight = Double(PeekLayout.barHeight)
            window.background = HostColor(r: 255, g: 255, b: 255)
            window.title = "Peek"
        } else {
            let size = LittleWindowLayout.size(saved: store.prefs.littleWindowSize)
            window = try HostWindow(content: Grid(), topBar: strip.root, sidebarWidth: 0,
                                    frame: Self.placement(size: size, index: index, scale: scale))
            window.topBarHeight = Double(LittleWindowLayout.barHeight)
            if abs(window.scale - scale) > 0.01 {
                // Opened on a monitor with another scale than guessed: placed again in its DIPs.
                let frame = Self.placement(size: size, index: index, scale: window.scale)
                try? window.appWindow.moveAndResize(RectInt32(x: Int32(frame.x), y: Int32(frame.y),
                                                              width: Int32(frame.width), height: Int32(frame.height)))
            }
            savedSize = (window.frame.width, window.frame.height)
            styleTitleBar()
            window.title = "Little Window"
        }

        window.onLayout = { [weak self] frame in
            self?.layoutBoostPage(frame)
            self?.downloadCard?.refit()
            self?.placeCommandBar()
            self?.placePermissionPrompt()
        }
        window.onMove = { [weak self] in
            self?.placeCommandBar()
            self?.placePermissionPrompt()
            if let self, self.zapShelf != nil { self.layoutBoostPage(self.window.contentFrame) }
            self?.toast?.ownerMoved()
            self?.linkPreview?.place()
            self?.downloadCard?.refit()
        }
        window.onFocus = { [weak self] in
            guard let self, !self.closing, !self.commandBar.isOpen else { return }
            self.focusPage()
        }
        window.onActivate = { [weak self] in self?.refresh() }
        window.onMoveEnded = { [weak self] in self?.saveSize() }
        window.onMinimizedChanged = { [weak self] in
            guard let self, !self.closing else { return }
            self.page?.windowMinimized = self.window.isMinimized
        }
        window.shouldMaximize = { [weak self] in self?.maximizes() ?? true }
        window.shouldClose = { [weak self] in
            guard let self, !self.readyToClose else { return true }
            self.beginClosing()
            return self.readyToClose
        }
        window.onClose = { [weak self] in
            guard let self else { return }
            self.list?.littleWindowDidClose(self)
        }

        strip.onOpenCommandBar = { [weak self] in self?.openCommandBar() }
        strip.onCopyURL = { [weak self] in self?.copyURL(markdown: false) }
        strip.onPromote = { [weak self] in self?.promote(to: nil) }
        strip.onMoreSpaces = { [weak self] in self?.showSpacesMenu() }
        strip.onProfileMenu = { [weak self] in self?.showProfileMenu() }
        strip.onKey = { [weak self] key in self?.handleShortcut(key) ?? false }
        peekBar?.onBack = { [weak self] in self?.page?.goBack() }
        peekBar?.onForward = { [weak self] in self?.page?.goForward() }
        peekBar?.onReload = { [weak self] in
            guard let self else { return }
            self.page?.clickReload(settings: self.store.settings)
        }
        reloadMenu = ReloadMenuController(page: { [weak self] in self?.page }, settings: { [weak self] in self?.store.settings },
                                          choose: { [weak self] on, url in self?.store.settings.setRefreshIgnoresCache(on, url: url) })
        peekBar?.reloadMenu = reloadMenu?.menu
        peekBar?.onEditURL = { [weak self] in self?.openCommandBar() }
        peekBar?.onCopy = { [weak self] in self?.copyURL(markdown: false) }
        peekBar?.siteMenu.opening.addHandler { [weak self] _, _ in self?.buildPeekSiteMenu() }
        peekBar?.siteMenu.closed.addHandler { [weak self] _, _ in
            guard let self, self.isShowingPeek, !self.commandBar.isOpen, UInt(bitPattern: GetForegroundWindow()) == self.window.hwnd else { return }
            self.focusPage()
        }
        peekBar?.onKey = { [weak self] key in
            guard let self else { return false }
            return self.exitPeek(on: key) || self.handleShortcut(key)
        }
        makeCommandBar()
        makePermissionPrompt()
        toast = ToastView(owner: window) { [weak self] in self?.pageOnScreen() }
        makeLinkPreview()
        if !isPeek {
            downloadCard = LittleDownloadCardView(owner: window, clock: clock, page: { [weak self] in self?.pageArea() })
        }

        let frame = window.contentFrame
        let made: WebPage
        if let opener, url == nil {
            made = WebPage(popupHostIn: window.hwnd, frame: frame, url: popupURL, profilePath: opener.profilePath, delegate: self)
        } else {
            let address = url ?? ""
            self.url = address
            made = WebPage(parent: window.hwnd, frame: frame, url: address.isEmpty ? "about:blank" : address,
                           profilePath: store.profilePath(profile: profileID), canvas: true, delegate: self)
        }
        livePages.insert(ObjectIdentifier(made))
        page = made
        if isPeek, darkensPage, let c = HexColor.components(stripColor.shown(darkened: true)) {
            // Under the bar until XAML has drawn it.
            func byte(_ v: Double) -> UInt8 { UInt8((v * 255).rounded()) }
            window.background = HostColor(r: byte(Double(c.r)), g: byte(Double(c.g)), b: byte(Double(c.b)))
        }
        refresh()
    }

    /// Where a new Little Window opens (LittleWindowLayout.frame): on the monitor under the
    /// pointer, as the Mac opens it on the screen under the mouse, in physical pixels.
    private static func placement(size: CGSize, index: Int, scale: Double) -> WindowFrame {
        let area = HostWindow.workAreaUnderPointer ?? WindowFrame(x: 0, y: 0, width: 1280 * scale, height: 800 * scale)
        let dips = CGRect(x: area.x / scale, y: area.y / scale, width: area.width / scale, height: area.height / scale)
        let f = LittleWindowLayout.frame(size: size, in: dips, index: index)
        return WindowFrame(x: (Double(f.minX) * scale).rounded(), y: (Double(f.minY) * scale).rounded(),
                           width: (Double(f.width) * scale).rounded(), height: (Double(f.height) * scale).rounded())
    }

    /// Windows' title bar in the strip's navy, so window and strip read as one bar.
    private func styleTitleBar() {
        let (r, g, b) = LittleWindowLayout.Palette.bar
        window.background = HostColor(r: r, g: g, b: b)
        let titleBar: AppWindowTitleBar? = window.appWindow.titleBar
        guard let bar = titleBar else { return }
        let fill = UWP.Color(a: 255, r: r, g: g, b: b)
        let (tr, tg, tb) = LittleWindowLayout.Palette.text
        let ink = UWP.Color(a: 255, r: tr, g: tg, b: tb)
        let (hr, hg, hb) = LittleWindowLayout.Palette.pillHover
        bar.backgroundColor = fill
        bar.inactiveBackgroundColor = fill
        bar.buttonBackgroundColor = fill
        bar.buttonInactiveBackgroundColor = fill
        bar.buttonHoverBackgroundColor = UWP.Color(a: 255, r: hr, g: hg, b: hb)
        bar.foregroundColor = ink
        bar.buttonForegroundColor = ink
        bar.buttonHoverForegroundColor = ink
    }

    /// Brings the window to the front with the keyboard: the page, or the command bar for an
    /// empty window.
    func activate() {
        if isPeek {
            repositionPeek()
            return
        }
        window.activate()
        // A popup host has no address until Chromium navigates it, but it is a page all the
        // same: the command bar would cover a sign-in popup.
        if hasPage || isPopupHost { focusPage() } else { openCommandBar() }
    }

    private func focusPage() {
        // A Peek's bar holds the keyboard until Chromium has made the page (Escape, Cra's
        // shortcuts); the page takes it once it is made (focus_pending in CraCEFWin).
        if let peekBar, let page, !page.isCreated {
            window.focusTopBar()
            peekBar.takeKeyboard()
        }
        page?.setFocused(true)
    }

    // MARK: Strip

    /// The strip, then waits for the next change to what it reads: the space "Open in" names
    /// follows the browser window used last (Arc 1.171, #92) and the profiles.
    private func refresh() {
        refreshQueued = false
        guard !closing else { return }
        withObservationTracking {
            if let r = requestedSpaceID, store.space(r) == nil { requestedSpaceID = nil }
            if let parent = peekParent {
                targetSpaceID = store.focusedSpaceID(window: parent.windowID)
            } else {
                targetSpaceID = store.littleWindowTarget(requested: requestedSpaceID)
            }
            drawStrip()
            page?.applyStyles(store.settings)
            if isPeek, darkensPage != pageDarkened {
                // Darkened or lightened in place: its corner is read again once Chromium has drawn it so.
                if pageDarkened != nil {
                    stripColor.committed()
                    _ = clock.after(0.5) { [weak self] in self?.readPeekColor() }
                }
                pageDarkened = darkensPage
            }
        } onChange: { [weak self] in
            onMain { self?.queueRefresh() }
        }
    }

    private func queueRefresh() {
        guard !refreshQueued else { return }
        refreshQueued = true
        _ = try? dispatcher.tryEnqueue { [weak self] in self?.refresh() }
    }

    private func drawStrip() {
        if let peekBar {
            peekBar.show(url: hasPage ? currentURL : "", themeColor: stripColor.shown(darkened: darkensPage), canGoBack: page?.canGoBack ?? false,
                         canGoForward: page?.canGoForward ?? false, isLoading: page?.isLoading ?? false,
                         ignoresCache: store.settings.refreshesIgnoringCache(url: currentURL))
            return
        }
        let space = store.space(targetSpaceID) ?? store.focusedSpace(window: store.lastNormalWindowID)
        // Arc's shouldShowProfileIndicators: only once there is a profile besides Default.
        let profile: String? = store.profiles.isEmpty ? nil : store.profileName(profileID)
        strip.show(url: hasPage ? currentURL : "", space: space, profile: profile)
        // An empty window's about:blank is no title.
        window.title = title.isEmpty || !hasPage ? "Little Window" : "\(title) - Little Window"
    }

    // MARK: Command bar

    private func makeCommandBar() {
        commandBar.onCommit = { [weak self] row, typed, mode in self?.handleCommit(row, typed: typed, mode: mode) }
        // The search-suggestions notice, as the Mac's Little Window has it: both open in the browser window.
        commandBar.onNoticeSettings = { [weak self] in self?.list?.openSettings(pane: .profiles) }
        commandBar.onNoticeLearnMore = { [weak self] in self?.list?.openInLastWindow(SearchSuggestionsNotice.privacyPage) }
        commandBar.onResize = { [weak self] height in
            self?.commandBarHeight = height
            self?.placeCommandBar()
        }
        commandBar.onClose = { [weak self] in
            guard let self else { return }
            self.commandWindow?.hide()
            guard !self.commandBarDeactivated, !self.closing, let window = HWND(bitPattern: self.window.hwnd) else { return }
            _ = SetForegroundWindow(window)
            self.focusPage()
        }
        do {
            commandWindow = try FloatingWindow(owner: window, content: commandBar.root)
            commandWindow?.onDeactivate = { [weak self] in
                guard let self, self.commandBar.isOpen else { return }
                self.commandBarDeactivated = true
                self.commandBar.close()
            }
        } catch {
            print("The Little Window's command bar could not be made: \(error)")
        }
    }

    /// The pill, Ctrl+L, Ctrl+T: the bar on the page's address (Arc: the command bar in the
    /// window), after the event that asked for it.
    func openCommandBar() {
        _ = try? dispatcher.tryEnqueue { [weak self] in self?.presentCommandBar() }
    }

    private func presentCommandBar() {
        guard !closing, let commandWindow else { return }
        commandBarDeactivated = false
        let space = store.space(targetSpaceID) ?? store.focusedSpace(window: store.lastNormalWindowID)
        commandBar.open(mode: hasPage ? .editURL : .newTab, prefill: hasPage ? currentURL : nil, theme: space.theme)
        placeCommandBar()
        commandWindow.show { [weak self] in self?.commandBar.focusField() }
    }

    /// Arc's Little Arc puts the bar's top a third of the way down the window, 500 wide at most.
    private func placeCommandBar() {
        guard let commandWindow, commandBar.isOpen, let window else { return }
        let scale = window.scale
        let position = window.appWindow.position, size = window.appWindow.size
        let width = min(Double(LittleWindowLayout.commandBarWidth), Double(size.width) / scale - 40) * scale
        let top = Double(position.y) + Double(size.height) / 3
        let left = Double(position.x) + (Double(size.width) - width) / 2
        commandWindow.place(origin: PointInt32(x: Int32(left.rounded()), y: Int32(top.rounded())),
                            size: SizeInt32(width: Int32(width.rounded()), height: Int32((commandBarHeight * scale).rounded())))
    }

    /// What Return in the bar does (LittleWindowController.handleCommit): an address loads here;
    /// an open tab, an archived one or a command goes to the browser window used last.
    private func handleCommit(_ s: Suggestion?, typed: String, mode: CommandBarMode) {
        let query = commandBar.query
        func open(_ url: String) {
            store.recordQuerySelection(query: query, url: url)
            navigate(url)
        }
        guard let s else {
            if typed.isEmpty { return }
            open(SuggestionEngine.looksLikeURL(typed) ? SuggestionEngine.urlFromInput(typed) : engine.searchURL(typed))
            return
        }
        switch s.kind {
        case .switchToTab(let id):
            store.recordQuerySelection(query: query, url: s.url ?? "")
            list?.showTab(id)
        case .archived(let id):
            list?.restoreArchived(id)
        case .navigate:
            open(typed == query ? (s.url ?? SuggestionEngine.urlFromInput(typed)) : SuggestionEngine.urlFromInput(typed))
        case .search:
            open(s.url ?? engine.searchURL(typed))
        case .history, .topDomain:
            open(s.url ?? "")
        case .command(let id):
            if !handle(action: id) { _ = list?.perform(id) }
        case .switchSpace(let id):
            store.focusSpace(id, window: store.lastNormalWindowID)
            requestedSpaceID = nil
            refresh()
        case .moveToSpace(let id):
            promote(to: id)
        case .moveToFolder, .revealFolder:
            break
        }
    }

    private func navigate(_ url: String) {
        self.url = url
        page?.loadURL(url)
        focusPage()
        drawStrip()
    }

    // MARK: Actions

    /// Ctrl+W and the rest while this window has the keyboard (LittleWindowController.handle).
    /// False for an action the browser window used last performs instead.
    @discardableResult
    func handle(action id: String) -> Bool {
        switch id {
        case "closeTab", "closeWindow": isPeek ? attemptPeekClose(.closeShortcut) : requestClose()
        case "newTab", "editURL": openCommandBar()
        // A Little Window is a link's page: Back with nothing behind closes it (#495); a Peek
        // keeps to its page's history.
        case "goBack":
            switch LittleWindowBack.step(pageCanGoBack: page?.canGoBack ?? false, hasPage: hasPage, peek: isPeek) {
            case .history: page?.goBack()
            case .close: requestClose()
            case .none: break
            }
        case "goForward": page?.goForward()
        case "reload": page?.refresh(settings: store.settings)
        case "hardReload": page?.refresh(settings: store.settings, ignoringCache: true)
        case "stop": page?.stopLoading()
        case "clearCache": page?.clearSiteDataAndReload(cookies: false)
        case "clearCookies": page?.clearSiteDataAndReload(cookies: true)
        case "clearSiteData": page?.clearSiteDataAndReload(.siteData)
        case "zoomIn": if let page { page.zoomLevel += 0.5 }
        case "zoomOut": if let page { page.zoomLevel -= 0.5 }
        case "resetZoom": page?.zoomLevel = 0
        case "copyURL": copyURL(markdown: false)
        case "copyURLMarkdown": copyURL(markdown: true)
        // Stay On Top for the Little Window itself (the Mac's keyLittleWindow.staysOnTop); a Peek
        // is owned by its browser window and goes with it.
        case "stayOnTop": if !isPeek { window.staysOnTop.toggle() }
        // This window's site, as the Mac's keyLittleWindow answers for it (stock CEF: kept light while Dark websites is on).
        case "toggleDarkWebsiteForSite":
            if !store.settings.toggleDarkWebsiteWithoutAdaptive(url: hasPage ? currentURL : nil) {
                showToast(store.settings.darkWebsiteForSiteMiss)
            }
        case "share":
            if hasPage { share(url: currentURL, title: title) }
        case "viewSource": page?.viewSource()
        case "print": page?.printPage()
        case "capturePage", "captureFullPage": capture(fullPage: id == "captureFullPage")
        case "jumpToSelection": page?.jumpToSelection()
        case "savePageAs": page?.savePageAs(owner: window.hwnd, title: title) { [weak self] in self?.showToast($0) }
        case "devTools": page?.runDevTools(.toggle)
        case "jsConsole": page?.runDevTools(.console)
        case "inspectElement": page?.runDevTools(.inspect)
        case "networkPanel": page?.runDevTools(.network)
        case "promoteLittleWindow": promote(to: nil)
        // Every window's pages; the toast shows here, as the Mac's in the key Little Window.
        case "pictureInPicture": page?.togglePictureInPicture()
        case "pauseAllMedia": list?.pauseAllMedia { [weak self] text, action in self?.showToast(text, action: action) }
        // Move Tab to Space N sends the page there, as the spaces menu does (#86, #92).
        case let id where id.hasPrefix("moveTabToSpace"):
            if let n = Int(id.dropFirst(14)), n >= 1, n <= store.spaceOrder.count { promote(to: store.spaceOrder[n - 1]) }
        // A Little Window has no sidebar, tabs, split or find bar: these stay off the browser
        // window behind it, as on the Mac.
        case "find", "findNext", "findPrevious", "useSelectionForFind", "toggleSidebar", "pinTab", "favoriteTab", "renameTab",
             "duplicateTab", "resetTab", "muteTab", "unloadTab", "clearToday", "nextTab", "previousTab", "recentTab", "recentTabBackward",
             "toggleDeveloperMode", "addSplitView", "addRightSplit", "addBottomSplit", "closeSplitPane", "separateFromSplit",
             "flipSplitOrientation", "nextSplitPane", "previousSplitPane", "focusPaneLeft", "focusPaneRight", "focusPaneUp",
             "focusPaneDown", "changeProfile":
            break
        default:
            return false
        }
        return true
    }

    /// The user's keys (WinKeyBindings): this window's actions, else the browser window's. A
    /// Ctrl+Alt chord that types a character on the layout (AltGr) is left to type.
    private func handleShortcut(_ key: KeyPress) -> Bool {
        guard !WinKeyboard.typesCharacter(key),
              let chord = KeyChord(windowsVirtualKey: key.keyCode, control: key.control, shift: key.shift, alt: key.alt),
              let action = WinKeyBindings.shared.action(matching: chord) else { return false }
        return handle(action: action.id) || (list?.perform(action.id) ?? false)
    }

    private func share(url: String, title: String) {
        WinShell.share(url: url, title: title, owner: window.hwnd, dispatcher: dispatcher,
                       isValid: { [weak self] in self?.closing == false }, onFailure: { [weak self] in
            guard let self, !self.closing else { return }
            self.showToast(ShareRetry.failureMessage)
        })
    }

    private var toastTheme: SpaceTheme {
        (store.space(targetSpaceID) ?? store.focusedSpace(window: store.lastNormalWindowID)).theme
    }

    private func capture(fullPage: Bool) {
        guard !takingCapture, !closing, !promoted, captureEditor == nil, hasPage, let page else { return }
        takingCapture = true
        page.captureImage(fullPage: fullPage) { [weak self, weak page] png in
            guard let self, !self.closing, !self.promoted else { return }
            self.takingCapture = false
            guard let page, page === self.page, let window = self.window else { return }
            guard let png, let editor = CaptureEditorWin(host: window, png: png, store: self.store), editor.show() else {
                self.showToast(L10n.tr("Capture Failed"))
                return
            }
            self.captureEditor = editor
            editor.onClose = { [weak self] in
                guard let self else { return }
                self.captureEditor = nil
                if !self.closing && !self.promoted { self.focusPage() }
            }
        }
    }

    /// It takes the slow-response notice's place, which comes back with the next navigation.
    private func showToast(_ text: String, action: ToastView.Action? = nil) {
        slowResponseShown = false
        toast.show(text, action: action, theme: toastTheme, pageBackground: page?.backgroundColor)
    }

    /// As in a browser window (BrowserWindow.syncSlowResponse): ten seconds without the page's
    /// first response puts it in the toast, with Stop Loading.
    private func syncSlowResponse() {
        let now = clock.now
        if let page, !closing, !promoted {
            slowResponse.update(LoadingIndicator.Phase(isLoading: page.isLoading, committed: page.hasCommittedLoad),
                                navigation: page.navigationStarts, startedAt: page.navigationStartedAt, now: now)
        } else {
            slowResponse.update(.hidden, navigation: 0, now: now)
        }
        slowResponseCheck?.cancel()
        slowResponseCheck = nil
        if let due = slowResponse.showsAt, due > now {
            slowResponseCheck = clock.after(due.timeIntervalSince(now)) { [weak self] in self?.syncSlowResponse() }
        }
        if slowResponse.isShown(at: now) {
            guard !slowResponseShown, let page else { return }
            let url = page.navigatingURL.isEmpty ? currentURL : page.navigatingURL
            toast.show(SlowResponseNotice.message(for: url),
                       action: ToastView.Action(title: "Stop Loading") { [weak page] in page?.stopLoading() },
                       theme: toastTheme,
                       onClose: { [weak self] in
                           self?.slowResponse.close()
                           self?.slowResponseShown = false
                       })
            slowResponseShown = toast.isShown
        } else if slowResponseShown {
            slowResponseShown = false
            toast.hide()
        }
    }

    /// Ctrl+Shift+C and the link button: the address, and Arc's toast at the page's top right.
    private func copyURL(markdown: Bool) {
        guard hasPage else { return }
        // Without trackers, as the browser window's Copy URL.
        let url = CleanURL.withoutTrackers(currentURL), title = page?.currentTitle ?? self.title
        guard WinShell.copy(markdown ? "[\(title)](\(url))" : url) else { return }
        if markdown {
            showToast(L10n.tr("Copied URL as Markdown"))
        } else {
            showToast(L10n.tr("Copied Current URL"), action: ToastView.Action(title: "Share") { [weak self] in
                self?.share(url: url, title: title)
            })
        }
    }

    private func makeLinkPreview() {
        let preview = LinkPreviewView(owner: window.hwnd)
        preview.surface = { [weak self] in self?.isPeek == true ? .peek : .littleWindow }
        preview.peekOnShiftClick = { [weak self] in
            guard let self, let page = self.page else { return false }
            return !page.isIncognito && self.store.settings.peekOnShiftClick
        }
        preview.optionCommandOpensLittleWindow = { [weak self] in
            guard let self, let page = self.page else { return false }
            return !page.isIncognito && self.store.settings.littleWindowOnOptionCommandClick
        }
        preview.themeColor = { [weak self] in
            self?.toastTheme.resolved(systemDark: WinAppearance.isDark).paletteSource
        }
        preview.page = { [weak self] in
            guard let self, let window = self.window, let host = HWND(bitPattern: window.hwnd), !IsIconic(host) else { return nil }
            let frame = window.contentFrame
            var bottomLeft = POINT(x: frame.x, y: frame.y + frame.height)
            _ = ClientToScreen(host, &bottomLeft)
            return (bottomLeft.x, bottomLeft.y, frame.width, window.scale)
        }
        linkPreview = preview
    }

    private func pageOnScreen() -> (left: Int32, top: Int32, right: Int32, scale: Double)? {
        guard let window, let host = HWND(bitPattern: window.hwnd) else { return nil }
        let frame = window.contentFrame
        var topLeft = POINT(x: frame.x, y: frame.y)
        _ = ClientToScreen(host, &topLeft)
        return (topLeft.x, topLeft.y, topLeft.x + frame.width, window.scale)
    }

    /// The page's area on screen in physical pixels, for the download card.
    private func pageArea() -> LittleDownloadCardView.PageArea? {
        guard hasPageArea, let window, let host = HWND(bitPattern: window.hwnd), !IsIconic(host) else { return nil }
        let frame = window.contentFrame
        var bottomLeft = POINT(x: frame.x, y: frame.y + frame.height)
        _ = ClientToScreen(host, &bottomLeft)
        return LittleDownloadCardView.PageArea(left: bottomLeft.x, bottom: bottomLeft.y, width: frame.width, height: frame.height,
                                               scale: window.scale)
    }

    private var hasPageArea: Bool { page != nil && !closing && !promoted }

    /// What this window is to the next Little Window's place (LittleWindowPlacement, #1871).
    var placement: LittleWindowPlacement.Other {
        guard !closing, let window, let host = HWND(bitPattern: window.hwnd) else { return .init(isPeek: isPeek, isShown: false) }
        return .init(isPeek: isPeek, isShown: IsWindowVisible(host) && !IsIconic(host))
    }

    /// The maximize button maximizes the window, unless the browser window "Open in <Space>" uses is in full screen: then
    /// the page moves there, as the Mac's green button does (LittleWindowGreenButton, #1849).
    private func maximizes() -> Bool {
        guard !closing, !promoted, let list else { return true }
        let fullScreen = list.openInTargetIsFullscreen(space: store.littleWindowDestination(targetSpaceID))
        guard LittleWindowGreenButton.movesPage(hasPage: hasPage, isPeek: isPeek, browserWindowInFullScreen: fullScreen) else { return true }
        print("Cra: little window: maximize moves its page into the full-screen browser window")
        // Not inside the title bar's own message.
        _ = try? dispatcher.tryEnqueue { [weak self] in self?.promote(to: nil) }
        return false
    }

    // MARK: Peek

    /// Puts the Peek on screen over its window, the page behind fading (Arc's open without the
    /// card's growth out of the link, which comes later: the Mac's PeekTransition).
    func showPeek() {
        guard let parent = peekParent, !closing else { return }
        let made = PeekOverlays(owner: parent.window.hwnd, background: parent.window.background,
                                buttons: ["xmark", "arrow.up.left.and.arrow.down.right", "square.split.2x1"].map(WinGlyph.code),
                                tips: ["Close" + keyHint("closeTab"), "Expand" + keyHint("promoteLittleWindow"), "Add To Split"])
        made.onClickOutside = { [weak self] in self?.attemptPeekClose(.background) }
        made.onButton = { [weak self] index in
            switch index {
            case 0: self?.attemptPeekClose(.closeButton)
            case 1: self?.promote(to: nil)
            default: self?.promoteToSplit()
            }
        }
        overlays = made
        repositionPeek()
        made.fadeIn()
        window.activate()
        if hasPage || isPopupHost { focusPage() } else { openCommandBar() }
    }

    /// The card, the veil and the buttons where the browser window has them now (it moved or
    /// changed size, or its space changed colour).
    func repositionPeek() {
        guard let parent = peekParent, let overlays, !closing, let placement = parent.peekPlacement() else { return }
        let theme = store.focusedSpace(window: parent.windowID).theme
        let fill = TooltipTones(theme: theme).fill, ink = LittleWindowLayout.spaceNameColor(theme)
        overlays.place(placement, card: window, fill: Self.rgb(fill), ink: Self.rgb(ink), scale: parent.scale)
        placeCommandBar()
        placePermissionPrompt()
    }

    /// A Peek on screen, not on its way out (closing, or its page moved into a tab).
    var isShowingPeek: Bool { isPeek && overlays != nil && !closing && !promoted }

    /// Rebuild on each opening so a switch flipped in a different window is reflected.
    /// The Peek offers switches and Manage. New Boost and editing stay in the browser.
    private func buildPeekSiteMenu() {
        guard let menu = peekBar?.siteMenu else { return }
        menu.items.clear()
        let url = currentURL
        guard isShowingPeek, let host = AppSettings.filterHost(url) else { return }
        func heading(_ text: String) {
            let item = MenuFlyoutItem()
            item.text = text
            item.isEnabled = false
            menu.items.append(item)
        }
        let parts = SiteControlBoosts.parts(boostsOn: store.settings.boostsEnabled, website: BoostLibrary.canBoost(url), inPeek: true)
        if parts.list {
            let boosts = Boost.onSite(of: url, from: WinBoosts.shared.boosts)
            if !boosts.isEmpty {
                heading(L10n.tr("Boosts"))
                for boost in boosts {
                    let id = boost.id
                    let item = ToggleMenuFlyoutItem()
                    item.text = boost.name
                    item.isChecked = boost.enabled
                    item.click.addHandler { [weak self] _, _ in
                        guard let self, self.isShowingPeek, self.store.settings.boostsEnabled,
                              AppSettings.filterHost(self.currentURL) == host,
                              let current = WinBoosts.shared.boost(id) else { return }
                        WinBoosts.shared.setEnabled(id, !current.enabled)
                        self.page?.applyStyles(self.store.settings)
                    }
                    menu.items.append(item)
                }
            }
            menu.items.append(UI.menuItem(L10n.tr("Manage Boosts…")) { [weak self] in
                guard let self, let parent = self.peekParent else { return }
                self.requestClose()
                parent.showLibrary(.boosts)
            })
            menu.items.append(MenuFlyoutSeparator())
        }
        menu.items.append(UI.menuItem(L10n.tr("Capture a Portion of This Page")) { [weak self] in self?.capture(fullPage: false) })
        menu.items.append(UI.menuItem(L10n.tr("Capture Full Page")) { [weak self] in self?.capture(fullPage: true) })
        menu.items.append(MenuFlyoutSeparator())
        heading(host)
        for row in SiteControlCenter.settingRows(store.settings, url: url) {
            let item = ToggleMenuFlyoutItem()
            item.text = L10n.lookup(row.title)
            item.isChecked = row.isOn
            item.click.addHandler { [weak self] _, _ in
                guard let self, self.isShowingPeek, AppSettings.filterHost(self.currentURL) == host else { return }
                SiteControlCenter.toggle(row.setting, in: &self.store.settings, url: self.currentURL)
            }
            menu.items.append(item)
        }
    }

    /// The Peek takes the keyboard back from the window under it (BrowserWindow
    /// handKeyboardToPeek). The command bar over it keeps it.
    func focusPeek() {
        guard isShowingPeek, !commandBar.isOpen else { return }
        window.activate()
        focusPage()
    }

    /// The veil and buttons go as the card does; Arc's Ctrl+Shift+T can bring a Peek back that
    /// closed without its page moving into a tab (BrowserWindow.closedPeek).
    private func endPeek() {
        guard isPeek else { return }
        if hasPage, !promoted { peekParent?.closedPeek = (currentURL, peekSourceTab, store.clock.now) }
        try? window.appWindow.hide()
        overlays?.fadeOutAndDestroy()
        overlays = nil
        // Back to the window under it, unless another Peek is taking its place.
        if !promoted, let parent = peekParent, !(list?.littleWindows.contains(where: { $0 !== self && $0.peekParent === parent }) ?? false) {
            parent.activate()
        }
    }

    /// Add To Split: the peeked page becomes a tab and joins the tab under the Peek as a split
    /// pane, live as it is (Arc's openInSplit; SidebarStore.peekSplitTabs).
    private func promoteToSplit() {
        guard let page, hasPage, !closing, let parent = peekParent, let source = store.selectedTabID(window: parent.windowID) else { return }
        guard store.canAddPane(to: source) else {
            parent.showToast(L10n.tr("Cannot Add New Pane"))
            return
        }
        commandBar.close()
        let title = page.currentTitle.isEmpty ? self.title : page.currentTitle
        guard let made = store.peekSplitTabs(url: currentURLOf(page), title: title, beside: source, window: parent.windowID) else { return }
        promoted = true
        self.page = nil
        livePages.remove(ObjectIdentifier(page))
        for request in permissionQueue where request.page.page === page { request.answer(false) }
        permissionQueue.removeAll { $0.page.page === page }
        parent.adopt(page, for: made.tab)
        store.joinSplit(made.tab, with: made.partner, window: parent.windowID)
        // The window redraws on the split and takes the front before the card goes.
        parent.activate()
        requestClose()
    }

    /// Arc 1.171 (#202): a link from a Peek that asks for a new tab is a Today tab in the space,
    /// placed as a link from the tab under the Peek would be, and the Peek closes for it. A
    /// background one (Ctrl-click) leaves the Peek open.
    private func openTabFromPeek(_ url: String, inBackground background: Bool) {
        guard let parent = peekParent else { return }
        parent.openLinkTab(url, from: peekSourceTab, inBackground: background)
        // Not from inside Chromium's callback: the page closes a turn later.
        if !background { _ = try? dispatcher.tryEnqueue { [weak self] in self?.requestClose() } }
    }

    private func keyHint(_ action: String) -> String {
        WinKeyBindings.shared.action(action)?.primary.map { " (\($0.windowsDisplay))" } ?? ""
    }

    private static func rgb(_ c: RGB) -> UInt32 {
        func byte(_ v: Double) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return byte(c.r) << 16 | byte(c.g) << 8 | byte(c.b)
    }

    // MARK: Open in a space

    /// "Open in <Space>" (Ctrl+O), the spaces menu, Move Tab to Space N: the live page goes into
    /// `spaceID` (nil: the space the button names) as a Today tab, in the browser window already
    /// showing that space if there is one, and this window closes (Arc).
    func promote(to spaceID: UUID?) {
        guard let page, hasPage, !closing, let list else { return }
        commandBar.close()
        if spaceID == nil { refresh() }
        let destination = store.littleWindowDestination(spaceID ?? targetSpaceID)
        let title = page.currentTitle.isEmpty ? self.title : page.currentTitle
        promoted = true
        self.page = nil
        livePages.remove(ObjectIdentifier(page))
        for request in permissionQueue where request.page.page === page { request.answer(false) }
        permissionQueue.removeAll { $0.page.page === page }
        downloadCard?.close()
        // A Peek's Expand: into the window under it when that still shows the space.
        let into = peekParent.flatMap { store.focusedSpaceID(window: $0.windowID) == destination ? $0 : nil }
        list.adopt(page, url: currentURLOf(page), title: title, space: destination, into: into)
        requestClose()
    }

    private func currentURLOf(_ page: WebPage) -> String {
        page.currentURL.isEmpty ? url : page.currentURL
    }

    /// The chevron: every space, the page going to the one picked (Arc's LittleBrowserMoveMenu,
    /// as a menu).
    private func showSpacesMenu() {
        guard hasPage else { return }
        let spaces = store.spaceOrder.compactMap { store.space($0) }
        let items: [String?] = spaces.map { $0.emoji.isEmpty ? $0.title : "\($0.emoji)  \($0.title)" }
        WinShell.popupMenu(owner: window.hwnd, items) { [weak self] chosen in
            guard let self, !self.closing, let chosen else { return }
            self.promote(to: spaces[chosen].id)
        }
    }

    // MARK: Profile

    /// The chip's menu (Arc: showChangeProfileMenu): every profile, the page's ticked.
    private func showProfileMenu() {
        let options: [(id: UUID?, name: String)] = [(nil, store.profileName(nil))] + store.profiles.map { ($0.id, $0.name) }
        let items: [String?] = options.map { ($0.id == profileID ? "\u{2713}  " : "      ") + $0.name }
        WinShell.popupMenu(owner: window.hwnd, items) { [weak self] chosen in
            guard let self, !self.closing, let chosen else { return }
            self.changeProfile(to: options[chosen].id)
        }
    }

    /// Arc asks first (ProfileDialogUtils, changeProfileInLittleWindow), on its sheet with "Don’t
    /// ask again", which Windows keeps under HKCU\Software\Cra as the Mac keeps it in its
    /// defaults (`ProfilePrompts.littleWindowBypassKey`). A page can't move between profiles, so a
    /// new one in the other profile loads its address.
    private func changeProfile(to id: UUID?) {
        guard id != profileID, !closing else { return }
        if Self.bypassesProfileDialog { return reload(inProfile: id) }
        let dialog = AppDialog(ProfilePrompts.changeLittleWindowProfile(to: store.profileName(id)))
        dialog.present(over: window) { [weak self, dialog] picked in
            guard let self, picked == 0, !self.closing else { return }
            if dialog.isSuppressed { Self.bypassesProfileDialog = true }
            self.reload(inProfile: id)
        }
    }

    private static let preferencesKey = #"Software\Cra"#
    private static var bypassesProfileDialog: Bool {
        get { WinRegistry.string(preferencesKey, ProfilePrompts.littleWindowBypassKey) == "1" }
        set { _ = WinRegistry.setString(preferencesKey, ProfilePrompts.littleWindowBypassKey, newValue ? "1" : "0") }
    }

    private func reload(inProfile id: UUID?) {
        profileID = id
        replacePage(at: hasPage ? currentURL : "about:blank")
        drawStrip()
    }

    private func replacePage(at address: String) {
        let old = page
        let made = WebPage(parent: window.hwnd, frame: window.contentFrame, url: address,
                           profilePath: store.profilePath(profile: profileID), canvas: true, delegate: self)
        livePages.insert(ObjectIdentifier(made))
        page = made
        old?.close()
        focusPage()
    }

    // MARK: Permissions

    private func makePermissionPrompt() {
        permissionPrompt.onAnswer = { [weak self] allowed in self?.answerPermission(allowed) }
        do {
            permissionWindow = try FloatingWindow(owner: window, content: permissionPrompt.root)
            permissionWindow?.onClose = { [weak self] in self?.answerPermission(false) }
        } catch {
            print("The Little Window's permission prompt could not be made: \(error)")
        }
    }

    /// The browser window's question (the Mac asks with a sheet on the Little Window): a quiet
    /// deny would save a block for the site that its tabs then hit too (#137).
    private func showNextPermission() {
        permissionQueue.removeAll { $0.page.page == nil || $0.page.page?.isClosed == true }
        guard let request = permissionQueue.first, let permissionWindow, !closing else {
            permissionWindow?.hide()
            return
        }
        permissionHeight = permissionPrompt.show(origin: request.origin, kinds: UInt(request.kinds.rawValue), dark: true)
        placePermissionPrompt()
        permissionWindow.show { [weak self] in self?.permissionPrompt.focus() }
    }

    private func answerPermission(_ allowed: Bool) {
        guard !permissionQueue.isEmpty else { return }
        permissionQueue.removeFirst().answer(allowed)
        permissionWindow?.hide()
        if permissionQueue.isEmpty, !closing {
            if let window = HWND(bitPattern: window.hwnd) { _ = SetForegroundWindow(window) }
            focusPage()
        }
        showNextPermission()
    }

    private func placePermissionPrompt() {
        guard let permissionWindow, !permissionQueue.isEmpty, let window, let host = HWND(bitPattern: window.hwnd) else { return }
        let scale = window.scale, area = window.contentFrame
        let width = Int32((PermissionPromptView.width * scale).rounded()), height = Int32((permissionHeight * scale).rounded())
        var corner = POINT(x: area.x + (area.width - width) / 2, y: area.y + Int32((12 * scale).rounded()))
        _ = ClientToScreen(host, &corner)
        permissionWindow.place(origin: PointInt32(x: corner.x, y: corner.y), size: SizeInt32(width: width, height: height))
    }

    // MARK: Size and closing

    /// A resize by the user sets the size the next Little Window opens at, in DIPs (the Mac's
    /// windowDidEndLiveResize); a move alone doesn't.
    private func saveSize() {
        guard !closing, !isPeek, let hwnd = HWND(bitPattern: window.hwnd), !IsIconic(hwnd), !IsZoomed(hwnd) else { return }
        let frame = window.frame, scale = window.scale
        guard (frame.width, frame.height) != savedSize else { return }
        savedSize = (frame.width, frame.height)
        let size = LittleWindowLayout.sizeString(CGSize(width: (frame.width / scale).rounded(), height: (frame.height / scale).rounded()))
        if store.prefs.littleWindowSize != size { store.prefs.littleWindowSize = size }
    }

    /// Closes the window as its close button does (Ctrl+W), after the event that asked.
    func requestClose() {
        guard !closing, window.shouldClose?() ?? true else { return }
        _ = try? dispatcher.tryEnqueue { [weak self] in self?.window?.close() }
    }

    /// Archive the page to the Library (Arc keeps closed Little Arcs there too).
    func archivePage() {
        // A Peek is a look at a link, not a page to keep.
        guard hasPage, !promoted, !isPeek else { return }
        let pageTitle = page?.currentTitle ?? ""
        store.archiveLittleWindowPage(url: currentURL, title: pageTitle.isEmpty ? title : pageTitle)
        promoted = true
    }

    /// Archives and closes the page, then the window once Chromium is done with it (or after 3 s).
    private func beginClosing() {
        guard !closing else { return }
        closing = true
        commandBar.close()
        slowResponseCheck?.cancel()
        toast.hide()
        linkPreview?.close()
        linkPreview = nil
        downloadCard?.close()
        permissionWindow?.hide()
        for request in permissionQueue { request.answer(false) }
        permissionQueue.removeAll()
        try? peekBar?.siteMenu.hide()
        captureEditor?.close()
        BoostEditorWin.shared.ownerCloses(self)
        archivePage()
        endPeek()
        let open = page
        page = nil
        open?.close()
        guard !livePages.isEmpty else {
            readyToClose = true
            return
        }
        closeTimer = try? dispatcher.createTimer()
        closeTimer?.interval = TimeSpan(duration: 3 * 10_000_000)
        closeTimer?.isRepeating = false
        closeTimer?.tick.addHandler { [weak self] _, _ in self?.finishClosing() }
        try? closeTimer?.start()
    }

    private func finishClosing() {
        guard !readyToClose else { return }
        readyToClose = true
        try? closeTimer?.stop()
        closeTimer = nil
        window.close()
    }
}

// MARK: - Chromium → Little Window

extension LittleWindow: WebPageDelegate {
    func rendererEnded(_ page: WebPage) {
        _ = try? dispatcher.tryEnqueue { [weak self, weak page] in
            guard let self, !self.closing, let page, page === self.page,
                  let (text, action) = page.crashNotice() else { return }
            self.showToast(text, action: action)
        }
    }

    func page(_ page: WebPage, didChangeTitle title: String) {
        guard page === self.page else { return }
        self.title = title
        drawStrip()
    }

    func page(_ page: WebPage, didChangeStatusMessage message: String) {
        guard page === self.page, !closing else { return }
        linkPreview?.show(status: message)
    }

    func page(_ page: WebPage, didChangeURL url: String) {
        guard page === self.page else { return }
        if AppSettings.filterHost(self.url) != AppSettings.filterHost(url) { try? peekBar?.siteMenu.hide() }
        self.url = url == "about:blank" ? "" : url
        page.applyStyles(store.settings, newDocument: true)
        drawStrip()
    }

    func page(_ page: WebPage, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {
        guard page === self.page else { return }
        syncSlowResponse()
        if isPeek { drawStrip() }
        if !loading { readPeekColor() }
    }

    func page(_ page: WebPage, didChangeCommittedLoad committed: Bool) {
        guard page === self.page else { return }
        syncSlowResponse()
        if committed { stripColor.committed() }
    }

    /// The Peek's bar takes the page's background until its corner is read.
    func page(_ page: WebPage, didReportBackgroundColor hex: String) {
        guard page === self.page, isPeek else { return }
        // Of a page Cra darkens the background is the one its styles name, not the one it shows.
        guard !darkensPage else { return }
        stripColor.background(hex)
        drawStrip()
    }

    /// Whether Chromium darkens this window's page, should it have no dark look of its own.
    private var darkensPage: Bool {
        DarkWebsites.darkens(enabled: store.settings.darkenWebsites, appearance: store.settings.websiteAppearance, macDark: WinAppearance.systemDark)
            && store.settings.keptLightCSS(url: currentURL).isEmpty
    }

    /// The Peek's bar takes the colour of the page's top right corner as it is drawn, once per page (the Mac's, #629):
    /// a page Cra darkens is only dark there, not in its styles.
    private func readPeekColor() {
        guard isPeek, !closing, let page, !page.isLoading, page.hasCommittedLoad, !stripColor.isRead else { return }
        let reading = stripColor.page
        WinToolbarSampler.sample(page, scale: window.scale, darkened: { [weak self] in self?.darkensPage ?? false }) { [weak self, weak page] hex in
            guard let self, !self.closing, let hex, let page, page === self.page, !page.isLoading else { return }
            self.stripColor.sampled(hex, page: reading)
            self.drawStrip()
        }
    }

    func page(_ page: WebPage, didFinishLoadingURL url: String, statusCode: Int) {
        guard page === self.page, !url.isEmpty, url != "about:blank" else { return }
        page.applyStyles(store.settings, newDocument: true, runScript: true)
        if DeletedHistoryPages.watches(url) { page.watchDeletedPages(in: store, dispatcher: dispatcher) }
        store.recordVisit(url: url, title: page.currentTitle, profile: profileID)
    }

    /// Kept under the page's host, so its Today tab or archived row has it later.
    func page(_ page: WebPage, didLoadFavicon png: Data, forURL iconURL: String) {
        guard page === self.page, let key = FaviconKey.key(for: currentURL) else { return }
        Favicons.shared.store(png: png, forKey: key, persist: true)
    }

    /// A Shift-clicked link opens a new window from a Peek or a Little Window, as in Arc 1.178, and so does a Ctrl+Shift- or
    /// Ctrl+Alt-clicked one where its keys ask (WindowLinkClick, #1771); it loaded in the window. In a Peek, a
    /// target=_blank link leaves it for a tab (PeekTrigger.leavesPeek, #202).
    func page(_ page: WebPage, opensPeekForURL url: String, shiftClick: Bool, newTab: Bool) -> Bool {
        guard page === self.page, !url.lowercased().hasPrefix("cra:") else { return false }
        let click = page.lastClick
        if let outcome = WindowLinkClick.newTabOrWindow(url, shiftClick: shiftClick, newTab: newTab, clickModifiers: click.modifiers,
                                                        clickAge: click.age, in: linkPlace, littleWindowSwitch: littleWindowSwitch) {
            follow(outcome, to: url, from: page)
            return true
        }
        if isPeek, PeekTrigger.leavesPeek(url, shiftClick: shiftClick, newTab: newTab) {
            openTabFromPeek(url, inBackground: false)
            return true
        }
        guard shiftClick else { return false }
        // Not from inside Chromium's callback.
        _ = try? dispatcher.tryEnqueue { [weak self, weak page] in
            guard let self, let page, page === self.page else { return }
            self.navigate(url)
        }
        return true
    }

    /// Links that want a new tab open another Little Window (Arc does the same); a Peek's open as tabs in its window's
    /// space. A click's tab goes where its keys say first: a Ctrl-click or a middle click in a Little Window loads in
    /// it, a Ctrl+Alt-click opens a Little Window or the Peek's Split View (WindowLinkClick.windowsNewTab, #1771).
    func page(_ page: WebPage, requestsNewTabWithURL url: String, inBackground background: Bool) {
        // cra:// is Cra's scripting scheme; a page must not drive it.
        guard !url.lowercased().hasPrefix("cra:") else { return }
        let click = page.lastClick
        if let outcome = WindowLinkClick.windowsNewTab(url, inBackground: background, clickModifiers: click.modifiers, clickAge: click.age,
                                                       in: linkPlace, littleWindowSwitch: littleWindowSwitch) {
            return follow(outcome, to: url, from: page)
        }
        if isPeek { return openTabFromPeek(url, inBackground: background) }
        list?.openLittleWindow(url: url, opener: page, activate: !background)
        if background { window.activate() }
    }

    /// A popup that needs its opener (a sign-in window) stays a Little Window, over a Peek too:
    /// closing the Peek for a tab would close the page waiting on it. A target=_blank link a Little Window's page opens
    /// behind it (a Ctrl-click, a middle click) loads in it, as in Arc 1.178 (WindowLinkClick.tabBehind, #1771).
    func page(_ page: WebPage, popupHostForURL url: String, inBackground background: Bool) -> WebPage? {
        if background, !url.lowercased().hasPrefix("cra:"), let outcome = WindowLinkClick.tabBehind(url, in: linkPlace) {
            follow(outcome, to: url, from: page)
            return nil
        }
        if isPeek, background, !url.lowercased().hasPrefix("cra:") {
            openTabFromPeek(url, inBackground: true)
            return nil
        }
        guard !url.lowercased().hasPrefix("cra:"), let host = list?.openLittleWindow(url: nil, opener: page, activate: !background, popupURL: url) else { return nil }
        if background { window.activate() }
        return host.page
    }

    /// An Alt-clicked link, which Chromium downloads: a Peek closes into Split View with its tab, a Little Window loads
    /// it (WindowLinkClick, #1771). A page's own download stays one (LinkSplitClick.opensSplit(downloadOf:)).
    func page(_ page: WebPage, takesClickedDownloadOf url: String, windowsKeys: Int, clickAge: Double) -> Bool {
        guard page === self.page, !url.lowercased().hasPrefix("cra:") else { return false }
        let keys = WindowLinkClick.modifiers(windowsKeys: windowsKeys)
        guard LinkSplitClick.opensSplit(downloadOf: url, clickModifiers: keys, clickAge: clickAge),
              let outcome = WindowLinkClick.outcome(of: url, clickModifiers: keys, clickAge: clickAge, in: linkPlace,
                                                    littleWindowSwitch: littleWindowSwitch)
        else { return false }
        follow(outcome, to: url, from: page)
        return true
    }

    /// Where this window's links are, for WindowLinkClick.
    private var linkPlace: WindowLinkClick.Place { isPeek ? .peek : .littleWindow }

    /// Settings ▸ Tabs ▸ "Open Little Window when clicking on links with Ctrl+Alt held" takes a Ctrl+Alt-click here: not
    /// from a private page, as from its tabs.
    private var littleWindowSwitch: Bool { store.settings.littleWindowOnOptionCommandClick && page?.isIncognito != true }

    /// Opens a link where its click's keys asked (WindowLinkClick, #1771), a turn later (not inside Chromium's callback).
    /// The click is used up.
    private func follow(_ outcome: WindowLinkClick.Outcome, to url: String, from page: WebPage) {
        page.takeClick()
        let incognito = page.isIncognito, space = targetSpaceID
        _ = try? dispatcher.tryEnqueue { [weak self, weak page] in
            guard let self, !self.closing else { return }
            switch outcome {
            case .loadsHere:
                if let page, page === self.page { self.navigate(url) }
            case .newWindow: self.list?.openLinkInNewWindow(url, space: space, incognito: incognito)
            case .splitWithTab: self.closeIntoSplit(url)
            case .littleWindow: self.list?.openLittleWindow(url: url, opener: nil, activate: true, space: space)
            }
        }
    }

    /// A Peek's Alt-clicked link: the Peek closes, and the tab under it and the link open in Split View, the link
    /// focused (the Mac's closeIntoSplit); "Cannot Add New Pane" when the split is full.
    private func closeIntoSplit(_ url: String) {
        guard isPeek, let parent = peekParent,
              let source = peekSourceTab.flatMap({ store.item($0) != nil ? $0 : nil }) ?? store.selectedTabID(window: parent.windowID)
        else { return }
        requestClose()
        parent.openLinkInSplit(url, fromTab: source)
    }

    /// Before the page: the shortcuts that prefer Cra, as in a browser window (WinShortcutRouting, #374).
    func page(_ page: WebPage, handleKey key: KeyPress) -> Bool {
        guard !key.isRepeat || key.keyCode == 0x09 else { return false }
        guard let action = WinShortcutRouting.beforePage(key, watch: { [weak self] action, at in self?.watchUseBoth(action, pressedAt: at) })
        else { return false }
        return perform(shortcut: action.id)
    }

    /// Arc's "Exit the current context": Escape the page didn't use closes a Peek; a shortcut the page
    /// left alone runs now.
    func page(_ page: WebPage, handleUnhandledKey key: KeyPress) -> Bool {
        if exitPeek(on: key) { return true }
        guard !key.isRepeat || key.keyCode == 0x09, let action = WinShortcutRouting.pageLeft(key) else { return false }
        return perform(shortcut: action.id)
    }

    /// This window's action, else the browser window's.
    private func perform(shortcut id: String) -> Bool {
        handle(action: id) || (list?.perform(id) ?? false)
    }

    private func watchUseBoth(_ action: KeyAction, pressedAt: TimeInterval) {
        useBothWatch = clock.after(UseBothPresses.answerTime) { [weak self] in
            guard let self, !self.closing, let text = WinShortcutRouting.keptText(action, pressedAt: pressedAt) else { return }
            self.showToast(text)
        }
    }

    /// A Little Window's or a Peek's link menu: Open Link in Little Window only, as on the Mac
    /// (no tab to split).
    func linkMenuExtras(for page: WebPage) -> [LinkMenuExtra] {
        page === self.page ? LinkMenuExtra.offered(splits: false, incognito: page.isIncognito) : []
    }

    func page(_ page: WebPage, opensLink url: String, in extra: LinkMenuExtra) {
        guard extra == .littleWindow, !url.isEmpty, !url.lowercased().hasPrefix("cra:") else { return }
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            self.list?.openLittleWindow(url: url, opener: nil, activate: true, space: self.targetSpaceID)
        }
    }

    /// Exit (Esc unless Settings ▸ Shortcuts changed it, #1512) closes a Peek, a turn later (not inside the key's own handler).
    private func exitPeek(on key: KeyPress) -> Bool {
        guard isPeek, !key.isRepeat, WinShortcutRouting.isExit(key) else { return false }
        _ = try? dispatcher.tryEnqueue { [weak self] in self?.attemptPeekClose(.escape(prefersConfirmation: false)) }
        return true
    }

    /// The Peek's user closes (Close, Ctrl+W, Esc, a click outside) go through here. A Peek on a
    /// call holds the first one: Close becomes Arc's red Confirm pill, and the next close goes
    /// through (PeekCloseHold, #425; the Mac's attemptPeekClose).
    func attemptPeekClose(_ attempt: PeekCloseAttempt) {
        guard isPeek, !closing else { return requestClose() }
        let next = PeekCloseHold.after(attempt, holding: closeHold, capturingMedia: page?.isCapturingMedia == true)
        closeHoldReset?.cancel()
        closeHoldReset = nil
        closeHold = next
        overlays?.showHold(next)
        guard let next else { return requestClose() }
        // Arc gives up waiting after a while, and Close is round again.
        closeHoldReset = clock.after(next.timeout) { [weak self] in
            guard let self, self.closeHold != nil else { return }
            self.closeHold = nil
            self.overlays?.showHold(nil)
        }
    }

    func page(_ page: WebPage, handleDevToolsKey key: KeyPress) -> Bool {
        guard !key.isRepeat,
              let chord = KeyChord(windowsVirtualKey: key.keyCode, control: key.control, shift: key.shift, alt: key.alt),
              let action = WinKeyBindings.shared.action(matching: chord) else { return false }
        switch action.id {
        case "devTools": page.runDevTools(.toggle)
        case "jsConsole": page.runDevTools(.console)
        case "inspectElement": page.runDevTools(.inspect)
        default: return false
        }
        return true
    }

    /// Recorded by a browser window, whose downloads list shows it (the Mac's goes to app.main), then shown on this
    /// Little Window's own card (#1928). A link that only downloads closes its blank Peek as the download starts, as Arc's
    /// does (PeekDownload, #1756): the page goes to the window under the Peek, out of sight, as a tab's that only
    /// downloaded does (DownloadOnlyTabs), because Chromium reports a download only to the page it came from.
    func page(_ page: WebPage, didUpdateDownload download: DownloadInfo) {
        guard page === self.page, let parent = peekParent,
              PeekDownload.closesPeek(isPeek: isPeek, closing: closing, pageCommitted: page.hasDocument)
        else {
            list?.recordDownload(download, from: page)
            if page === self.page { downloadCard?.report(download) }
            return
        }
        promoted = true
        self.page = nil
        livePages.remove(ObjectIdentifier(page))
        for request in permissionQueue where request.page.page === page { request.answer(false) }
        permissionQueue.removeAll { $0.page.page === page }
        parent.holdForDownload(page, download: download)
        parent.activate()
        requestClose()
    }

    func page(_ page: WebPage, requestsPermissionForOrigin origin: String, kinds: PermissionKinds,
              answer: @escaping (Bool) -> Void) {
        guard !closing else { return answer(false) }
        permissionQueue.append((WeakPage(page), origin, kinds, answer))
        if permissionQueue.count == 1 { showNextPermission() }
    }

    func pageDidClose(_ page: WebPage) {
        livePages.remove(ObjectIdentifier(page))
        if closing {
            // After this callback, which comes from inside CEF's OnBeforeClose (BrowserWindow).
            if livePages.isEmpty { _ = try? dispatcher.tryEnqueue { [weak self] in self?.finishClosing() } }
            return
        }
        if permissionQueue.first?.page.page === page {
            permissionQueue.removeFirst()
            permissionWindow?.hide()
            showNextPermission()
        }
        permissionQueue.removeAll { $0.page.page === page }
        guard page === self.page else { return }
        // The page closed itself (window.close()): the window goes with it, the page archived.
        self.page = nil
        archivePage()
        requestClose()
    }
}

extension LittleWindow: BoostToolHost {
    var boostToolPage: WebPage? { closing || promoted ? nil : page }
    var boostToolWindow: UInt { window.hwnd }
    var zapShelfTones: ZapShelfTones {
        ZapShelfTones(theme: toastTheme.resolved(systemDark: WinAppearance.isDark),
                      toolbarHex: stripColor.shown(darkened: darkensPage))
    }

    func reloadShownPage() { boostToolPage?.refresh(settings: store.settings, ignoringCache: false) }

    func showZapShelf(_ shelf: ZapShelfWin?) {
        zapShelf?.close()
        zapShelf = shelf
        guard !closing else { return }
        layoutBoostPage(window.contentFrame)
    }

    private func layoutBoostPage(_ bounds: PixelRect) {
        var frame = bounds
        if let zapShelf {
            let height = min(frame.height, Int32((BoostZap.shelfHeight * window.scale).rounded()))
            frame.height -= height
            zapShelf.place(PixelRect(x: frame.x, y: frame.y + frame.height, width: frame.width, height: height), owner: window)
        }
        page?.frame = frame
    }
}
