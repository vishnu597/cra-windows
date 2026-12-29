import CraCEFWin
import CraCore
import Foundation
import WinAppSDK

/// A key press on a page, as Chromium reports it (CraKeyEvent).
struct KeyPress: Equatable, Sendable {
    /// The Windows virtual-key code ('A'...'Z' and '0'...'9' are their ASCII values).
    var keyCode: Int32
    var control: Bool
    var shift: Bool
    var alt: Bool
    var isRepeat: Bool

    init(keyCode: Int32, control: Bool, shift: Bool, alt: Bool, isRepeat: Bool = false) {
        self.keyCode = keyCode
        self.control = control
        self.shift = shift
        self.alt = alt
        self.isRepeat = isRepeat
    }

    init(_ event: CraKeyEvent) {
        keyCode = Int32(event.key_code)
        control = event.modifiers & UInt32(CraKeyModifierControl) != 0
        shift = event.modifiers & UInt32(CraKeyModifierShift) != 0
        alt = event.modifiers & UInt32(CraKeyModifierAlt) != 0
        isRepeat = event.is_repeat != 0
    }
}

struct DownloadInfo: Sendable {
    enum State: Sendable { case inProgress, complete, cancelled, interrupted }
    var identifier: UInt32
    var url: String
    var fullPath: String
    var suggestedName: String
    var receivedBytes: Int64
    var totalBytes: Int64
    var percent: Int
    var state: State
    /// Paused from its row's menu.
    var paused = false
}

struct PermissionKinds: OptionSet, Sendable {
    let rawValue: UInt32
    static let camera = PermissionKinds(rawValue: 1)
    static let microphone = PermissionKinds(rawValue: 2)
    static let location = PermissionKinds(rawValue: 4)
    static let notifications = PermissionKinds(rawValue: 8)
    static let other = PermissionKinds(rawValue: 16)
}

/// What a page tells the shell: CraBrowserDelegate on macOS (Sources/CraCEF/include/CraCEF.h),
/// with the same method names so code ported from the Mac reads the same. Every method has an
/// empty default. Everything runs on the main thread (CraCEFWin.h), the main actor's.
@MainActor
protocol WebPageDelegate: AnyObject {
    func rendererEnded(_ page: WebPage)
    func page(_ page: WebPage, didChangeTitle title: String)
    func page(_ page: WebPage, didChangeURL url: String)
    func page(_ page: WebPage, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool)
    /// The main frame committed, or a new navigation waits for its answer (said at each one, also while the last still waits).
    func page(_ page: WebPage, didChangeCommittedLoad committed: Bool)
    func page(_ page: WebPage, didChangeProgress progress: Double)
    func page(_ page: WebPage, didFinishLoadingURL url: String, statusCode: Int)
    /// PNG bytes.
    func page(_ page: WebPage, didLoadFavicon png: Data, forURL iconURL: String)
    func page(_ page: WebPage, didChangeStatusMessage message: String)
    func page(_ page: WebPage, didReportThemeColor hex: String)
    func page(_ page: WebPage, didReportBackgroundColor hex: String)
    func page(_ page: WebPage, didChangeFullscreen fullscreen: Bool)
    /// Ctrl-click, middle-click and similar: open a plain new tab.
    func page(_ page: WebPage, requestsNewTabWithURL url: String, inBackground background: Bool)
    /// window.open / target=_blank: a popup host (`WebPage(popupHostIn:)`) keeps the opener;
    /// nil blocks the popup.
    func page(_ page: WebPage, popupHostForURL url: String, inBackground background: Bool) -> WebPage?
    /// A link the user clicked that may open in a Peek (PeekTrigger): one the page goes to
    /// (`newTab` and `shiftClick` false), a target=_blank one, a Shift-click. True when Cra
    /// opened it, and the page doesn't.
    func page(_ page: WebPage, opensPeekForURL url: String, shiftClick: Bool, newTab: Bool) -> Bool
    /// Reserved shortcuts, before the page sees the key. Return true to consume it.
    func page(_ page: WebPage, handleKey key: KeyPress) -> Bool
    /// A key press while the page's DevTools have the keyboard. Return true to consume it.
    func page(_ page: WebPage, handleDevToolsKey key: KeyPress) -> Bool
    /// Keys the page did not handle. Return true to consume it.
    func page(_ page: WebPage, handleUnhandledKey key: KeyPress) -> Bool
    func page(_ page: WebPage, didUpdateDownload download: DownloadInfo)
    /// Ask the user, then call `answer`.
    func page(_ page: WebPage, requestsPermissionForOrigin origin: String, kinds: PermissionKinds,
              answer: @escaping (Bool) -> Void)
    func page(_ page: WebPage, didFindMatches count: Int, activeMatch: Int)
    func page(_ page: WebPage, didChangeMediaCapture capturing: Bool)
    /// What the page's link menu adds under Open Link in New Window (LinkMenuExtra.offered).
    func linkMenuExtras(for page: WebPage) -> [LinkMenuExtra]
    /// One of them, picked for the link at `url`, from inside Chromium's menu callback: a pane or
    /// a window that makes a page waits a turn.
    func page(_ page: WebPage, opensLink url: String, in extra: LinkMenuExtra)
    /// A download Chromium wants to start a moment after a click in the page (an Alt-click is its download), with the
    /// click's keys (`windowsKeys`: 1 Shift, 2 Ctrl, 4 Alt, 8 the middle button) and age in seconds (-1: none). True when
    /// Cra opened the link instead (a Peek's or a Little Window's Alt-click, WindowLinkClick, #1771); false leaves it to
    /// the page's Split View (LinkSplitClick), then to Chromium.
    func page(_ page: WebPage, takesClickedDownloadOf url: String, windowsKeys: Int, clickAge: Double) -> Bool
    func pageDidReceiveFocus(_ page: WebPage)
    func pageDidClose(_ page: WebPage)
}

extension WebPageDelegate {
    func rendererEnded(_ page: WebPage) {}
    func page(_ page: WebPage, didChangeTitle title: String) {}
    func page(_ page: WebPage, didChangeURL url: String) {}
    func page(_ page: WebPage, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {}
    func page(_ page: WebPage, didChangeCommittedLoad committed: Bool) {}
    func page(_ page: WebPage, didChangeProgress progress: Double) {}
    func page(_ page: WebPage, didFinishLoadingURL url: String, statusCode: Int) {}
    func page(_ page: WebPage, didLoadFavicon png: Data, forURL iconURL: String) {}
    func page(_ page: WebPage, didChangeStatusMessage message: String) {}
    func page(_ page: WebPage, didReportThemeColor hex: String) {}
    func page(_ page: WebPage, didReportBackgroundColor hex: String) {}
    func page(_ page: WebPage, didChangeFullscreen fullscreen: Bool) {}
    func page(_ page: WebPage, requestsNewTabWithURL url: String, inBackground background: Bool) {}
    func page(_ page: WebPage, popupHostForURL url: String, inBackground background: Bool) -> WebPage? { nil }
    func page(_ page: WebPage, opensPeekForURL url: String, shiftClick: Bool, newTab: Bool) -> Bool { false }
    func page(_ page: WebPage, handleKey key: KeyPress) -> Bool { false }
    func page(_ page: WebPage, handleDevToolsKey key: KeyPress) -> Bool { false }
    func page(_ page: WebPage, handleUnhandledKey key: KeyPress) -> Bool { false }
    func page(_ page: WebPage, didUpdateDownload download: DownloadInfo) {}
    func page(_ page: WebPage, requestsPermissionForOrigin origin: String, kinds: PermissionKinds,
              answer: @escaping (Bool) -> Void) { answer(false) }
    func page(_ page: WebPage, didFindMatches count: Int, activeMatch: Int) {}
    func page(_ page: WebPage, didChangeMediaCapture capturing: Bool) {}
    func linkMenuExtras(for page: WebPage) -> [LinkMenuExtra] { [] }
    func page(_ page: WebPage, opensLink url: String, in extra: LinkMenuExtra) {}
    func page(_ page: WebPage, takesClickedDownloadOf url: String, windowsKeys: Int, clickAge: Double) -> Bool { false }
    func pageDidReceiveFocus(_ page: WebPage) {}
    func pageDidClose(_ page: WebPage) {}
}

/// A rectangle in physical pixels, relative to the parent window's client area.
struct PixelRect: Equatable {
    var x: Int32, y: Int32, width: Int32, height: Int32
}

/// One Chromium page in a Win32 child window: CraBrowser on macOS. Chromium holds the page
/// until `pageDidClose`; a WebPage stays alive until then even when the shell lets go of it.
/// Main thread only, like every call into CraCEFWin (hence the unchecked Sendable: it is only
/// ever handed to the main actor, on the main thread).
final class WebPage: @unchecked Sendable {
    weak var delegate: WebPageDelegate?
    /// Anything the shell wants to hang on the page (the tab id).
    var userInfo: AnyHashable?
    private(set) var isClosed = false
    /// A page in the background gets its notice when next shown. A new navigation
    /// invalidates the old button, even if it lands on the very same URL.
    private(set) var rendererExit: (id: UUID, code: Int, shown: Bool)?

    @MainActor
    func crashNotice() -> (String, ToastView.Action)? {
        guard let exit = rendererExit, !exit.shown, !isClosed else { return nil }
        rendererExit?.shown = true
        let line = CrashedPage.line
        let text = line.before + line.link + line.after + " " + CrashedPage.codeText(exit.code)
        let action = ToastView.Action(title: L10n.tr("Reload")) { [weak self] in
            guard let self, self.rendererExit?.id == exit.id, !self.isClosed else { return }
            self.reload()
        }
        return (text, action)
    }

    /// The page's background ("#RRGGBB") as it last reported it; nil before it did.
    fileprivate(set) var backgroundColor: String?
    private var handle: OpaquePointer?
    /// The Boosts' and the kept-light stylesheet its document has now (PageStyle), empty without one.
    var boostCSS = ""
    var pendingBoostZoom: (host: String, size: Double?, id: UUID)?
    var keptLightCSS = ""

    /// The profile folder the page loads in (SidebarStore.profilePath); nil is Default, and
    /// always for an incognito page. A page can't change profile: one in the wrong one is closed
    /// and made again (BrowserManager.pruneMissingTabs on the Mac).
    let profilePath: String?
    let isIncognito: Bool
    /// The page uses the camera or microphone (a call): a Peek's close asks first (PeekCloseHold).
    private(set) var isCapturingMedia = false

    /// A page loading `url` now; `incognito` in the off-the-record profile private windows share,
    /// else in `profilePath`'s profile.
    /// `startScript`: JavaScript of its own that each new document runs before its scripts (an
    /// extension popup's chrome.tabs shim, CraCore ExtensionPopupTabs).
    /// `canvas`: a tab's, Peek's or Little Window's page, whose place shows Arc's canvas until it draws (PageCanvas).
    /// `behind`: made hidden, for a tab opened behind the page in front, so it never shows over that page and its videos
    /// wait until the tab is shown (#552).
    init(parent: UInt, frame: PixelRect, url: String, incognito: Bool = false, profilePath: String? = nil,
         startScript: String? = nil, canvas: Bool = false, behind: Bool = false, delegate: WebPageDelegate?) {
        self.delegate = delegate
        self.frame = frame
        self.isIncognito = incognito
        self.profilePath = incognito ? nil : profilePath
        let profile = self.profilePath ?? ""
        handle = url.withCString { url in
            profile.withCString { profile in
                guard let startScript else {
                    if behind {
                        return cra_browser_create_hidden_in(UInt(parent), frame.x, frame.y, frame.width, frame.height, url, incognito ? 1 : 0,
                                                            profile, callbacks())
                    }
                    return cra_browser_create_in(UInt(parent), frame.x, frame.y, frame.width, frame.height, url, incognito ? 1 : 0, profile,
                                                 callbacks())
                }
                return startScript.withCString { script in
                    cra_browser_create_with_start_script(UInt(parent), frame.x, frame.y, frame.width, frame.height, url, incognito ? 1 : 0,
                                                         profile, script, callbacks())
                }
            }
        }
        if behind {
            isVisible = false
            // Observers don't run in an initializer: Chromium already has it hidden.
            drawsNow = false
        }
        if canvas { layCanvas(loading: url) }
    }

    /// A spare (SparePagesWin): a page in `profilePath`'s profile with nothing loaded, hidden in
    /// `parent`, for the next tab that needs a page to take (`adopt`). No URL, so the address a
    /// tab loads into it is the first entry of its history.
    init(spareIn parent: UInt, frame: PixelRect, profilePath: String?) {
        self.frame = frame
        self.isIncognito = false
        self.profilePath = profilePath
        handle = (profilePath ?? "").withCString { profile in
            cra_browser_create_hidden_in(UInt(parent), frame.x, frame.y, frame.width, frame.height, "", 0, profile, callbacks())
        }
        // Made hidden, out of sight until a tab takes it: made visible, the spare's blank page sat
        // on top of the window's page and toolbar (the newest child window is topmost) until the
        // next tab switch (PC test, 24 Nov 2026). Hiding it afterwards didn't reach Chromium's
        // window. The window's layout shows it once a tab adopts it (isVisible = true).
        isVisible = false
        // Observers don't run in an initializer: Chromium already has it hidden.
        drawsNow = false
    }

    /// A spare taken by a tab: it moves into the tab's window and loads the tab's address.
    func adopt(delegate: WebPageDelegate, parent: UInt, frame: PixelRect, url: String) {
        self.delegate = delegate
        move(toParent: parent, frame: frame)
        layCanvas(loading: url)
        loadURL(url)
    }

    /// A popup host: return it from `page(_:popupHostForURL:inBackground:)` and the popup
    /// opens in it, in its opener's profile (which `incognito` and `profilePath` record).
    /// `url`: where the popup goes, for its canvas (PageCanvas).
    init(popupHostIn parent: UInt, frame: PixelRect, url: String, incognito: Bool = false, profilePath: String? = nil,
         delegate: WebPageDelegate?) {
        self.delegate = delegate
        self.frame = frame
        self.isIncognito = incognito
        self.profilePath = incognito ? nil : profilePath
        handle = cra_browser_create(UInt(parent), frame.x, frame.y, frame.width, frame.height, nil, callbacks())
        layCanvas(loading: url)
    }

    var currentURL: String { handle.map { String(cString: cra_browser_current_url($0)) } ?? "" }
    var currentTitle: String { handle.map { String(cString: cra_browser_current_title($0)) } ?? "" }
    var isLoading: Bool { handle.map { cra_browser_is_loading($0) != 0 } ?? false }
    /// The main frame's current navigation has its answer; false while it waits (the loading
    /// bar's waiting phase, LoadingIndicator.Phase).
    var hasCommittedLoad: Bool { handle.map { cra_browser_has_committed_load($0) != 0 } ?? false }
    /// The page's last left or middle press, while it is the last press in any page (WindowLinkClick, #1771): its keys
    /// in the Mac's terms (WindowLinkClick.modifiers(windowsKeys:)) and its age in seconds, -1 for none.
    var lastClick: (modifiers: UInt, age: Double) {
        guard let handle else { return (0, -1) }
        var keys: Int32 = 0
        let age = cra_browser_last_click(handle, &keys)
        return (WindowLinkClick.modifiers(windowsKeys: Int(keys)), age)
    }

    /// The last click is used up: a later request reads none.
    func takeClick() { if let handle { cra_browser_take_click(handle) } }
    /// The main-frame navigations the page started, redirects not counted (SlowResponseNotice).
    var navigationStarts: Int { handle.map { Int(cra_browser_navigation_starts($0)) } ?? 0 }
    /// When the last of them started.
    var navigationStartedAt: Date? {
        guard let age = handle.map({ cra_browser_navigation_age($0) }), age >= 0 else { return nil }
        return Date().addingTimeInterval(-age)
    }
    /// Where the main frame is going, before the address changes.
    var navigatingURL: String { handle.map { String(cString: cra_browser_navigating_url($0)) } ?? "" }
    var canGoBack: Bool { handle.map { cra_browser_can_go_back($0) != 0 } ?? false }
    var canGoForward: Bool { handle.map { cra_browser_can_go_forward($0) != 0 } ?? false }
    var isCreated: Bool { handle.map { cra_browser_is_created($0) != 0 } ?? false }
    /// False while the page has shown nothing: its only navigation became a download.
    var hasDocument: Bool { handle.map { cra_browser_has_document($0) != 0 } ?? false }
    /// The page closed itself (window.close()). Set before `pageDidClose`, by when the handle that knows has gone.
    private(set) var closedByPage = false

    var frame: PixelRect = PixelRect(x: 0, y: 0, width: 0, height: 0) {
        didSet { if let handle, frame != oldValue { cra_browser_set_frame(handle, frame.x, frame.y, frame.width, frame.height) } }
    }
    var isVisible = true { didSet { applyVisibility() } }
    /// The window showing the page is minimized: the page goes out of sight as a background tab's does, so it draws
    /// nothing and its document is hidden, until the window is back (AppHiddenPages, #1912).
    var windowMinimized = false { didSet { applyVisibility() } }
    /// What Chromium was last told.
    private var drawsNow = true

    private func applyVisibility() {
        let draws = isVisible && !AppHiddenPages.viewHidden(appHidden: windowMinimized, inOwnSpace: false)
        guard let handle, draws != drawsNow else { return }
        drawsNow = draws
        cra_browser_set_visible(handle, draws ? 1 : 0)
        if draws, canvas != nil { onMain { canvasStep(.shown) } }
    }

    /// Moves the live page into another window (a Little Window's page going into a browser
    /// window, as BrowserManager.adopt on the Mac): history, scroll position and sign-ins go with it.
    func move(toParent parent: UInt, frame: PixelRect) {
        guard let handle, !isClosed else { return }
        cra_browser_set_parent(handle, UInt(parent))
        self.frame = frame
        cra_browser_set_frame(handle, frame.x, frame.y, frame.width, frame.height)
    }

    func loadURL(_ url: String) { if let handle { url.withCString { cra_browser_load_url(handle, $0) } } }
    func goBack() { if let handle { cra_browser_go_back(handle) } }
    func goForward() { if let handle { cra_browser_go_forward(handle) } }
    func reload() { if let handle { cra_browser_reload(handle) } }
    func reloadIgnoringCache() { if let handle { cra_browser_reload_ignoring_cache(handle) } }

    func performReload(_ action: ReloadControl.Action) {
        switch action {
        case .stop: stopLoading()
        case .reload(let ignoresCache): if ignoresCache { reloadIgnoringCache() } else { reload() }
        }
    }

    func refresh(settings: AppSettings, ignoringCache force: Bool = false) {
        performReload(ReloadControl.command(ignoringCache: force, remembered: settings.refreshesIgnoringCache(url: currentURL)))
    }

    func clickReload(settings: AppSettings) {
        performReload(ReloadControl(isLoading: isLoading, ignoresCache: settings.refreshesIgnoringCache(url: currentURL)).buttonAction)
    }

    /// All callers have already retained the menu's original, still-live page and checked its address.
    func performReloadMenuAction(_ id: String, settings: AppSettings) {
        switch id {
        case "reload": refresh(settings: settings)
        case "hardReload": refresh(settings: settings, ignoringCache: true)
        case "clearCookies": clearSiteDataAndReload(cookies: true)
        case "clearCache": clearSiteDataAndReload(cookies: false)
        case "clearSiteData": clearSiteDataAndReload(.siteData)
        case "viewSource": viewSource()
        case "devTools": runDevTools(.toggle)
        default: break
        }
    }
    func stopLoading() { if let handle { cra_browser_stop_loading(handle) } }
    func exitFullscreen() { if let handle { cra_browser_exit_fullscreen(handle) } }
    func setFocused(_ focused: Bool) { if let handle { cra_browser_set_focused(handle, focused ? 1 : 0) } }
    var zoomLevel: Double {
        get { handle.map { cra_browser_zoom_level($0) } ?? 0 }
        set { if let handle { cra_browser_set_zoom_level(handle, newValue) } }
    }
    func find(_ text: String, forward: Bool, matchCase: Bool, findNext: Bool) {
        if let handle { text.withCString { cra_browser_find(handle, $0, forward ? 1 : 0, matchCase ? 1 : 0, findNext ? 1 : 0) } }
    }
    func stopFinding(clearSelection: Bool) { if let handle { cra_browser_stop_finding(handle, clearSelection ? 1 : 0) } }
    func setAudioMuted(_ muted: Bool) { if let handle { cra_browser_set_audio_muted(handle, muted ? 1 : 0) } }
    /// Picture in Picture for the page's video (BrowserManager.requestPictureInPicture on the Mac):
    /// a look first, then the request as a user gesture. A player in a frame of another site
    /// isn't reached (the Mac's engine request has no stock CEF counterpart). `done` gets the answer.
    func requestPictureInPicture(automatic: Bool, done: @escaping @MainActor (PictureInPictureRequest.Answer) -> Void = { _ in }) {
        let look = PictureInPictureRequest.script(engine: .chromium, automatic: automatic, request: false)
        sendDevToolsMethod("Runtime.evaluate", params: PictureInPictureRequest.evaluateParams(look, userGesture: false)) { [weak self] reply, _ in
            let answer = PictureInPictureRequest.Answer(PictureInPictureRequest.value(fromReply: reply))
            guard let self, !self.isClosed, PictureInPictureRequest.step(after: answer) == .request else { return done(answer) }
            let ask = PictureInPictureRequest.script(engine: .chromium, automatic: automatic, request: true)
            self.sendDevToolsMethod("Runtime.evaluate", params: PictureInPictureRequest.evaluateParams(ask, userGesture: true)) { reply, _ in
                let answer = PictureInPictureRequest.Answer(PictureInPictureRequest.value(fromReply: reply))
                if let line = PictureInPictureRequest.logLine(answer, automatic: automatic) { print("Cra: page \(line)") }
                done(answer)
            }
        }
    }

    /// The command bar's Picture in Picture and its shortcut: the video goes back into the page
    /// when it is out, and is asked out otherwise (the Mac's menu item reads Exit Picture in
    /// Picture then).
    func togglePictureInPicture() {
        sendDevToolsMethod("Runtime.evaluate", params: PictureInPictureRequest.evaluateParams(PictureInPictureRequest.exitScript, userGesture: false)) { [weak self] reply, _ in
            guard let self, !self.isClosed, PictureInPictureRequest.requestsAfterExit(PictureInPictureRequest.value(fromReply: reply)) else { return }
            self.requestPictureInPicture(automatic: false)
        }
    }

    /// The video Picture in Picture took goes back into the page.
    func exitPictureInPicture() {
        sendDevToolsMethod("Runtime.evaluate", params: PictureInPictureRequest.evaluateParams(PictureInPictureRequest.exitScript, userGesture: false)) { _, _ in }
    }

    /// Another app's link (zoommtg:, slack:) that asked for a new tab or window opens no tab (#207):
    /// this page loads it, and Chrome asks "Open <app>?" over it as for a link followed in place;
    /// a scheme Chrome never hands to Windows (or cra:) does nothing. True when it was one.
    func opensAppLinkHere(_ url: String) -> Bool {
        if BoostOffer.isLink(url) {
            offerBoost(url)
            return true
        }
        switch AppLinks.kind(of: url) {
        case .page: return false
        case .refused: return true
        case .asksFirst, .opens:
            loadURL(url)
            return true
        }
    }

    /// Asks about a shared boost whose link was clicked here (WindowList.offerBoost).
    static var boostLinkClicked: (String, WebPage) -> Void = { _, _ in }

    private func offerBoost(_ url: String) {
        // A turn later: this runs inside Chromium's navigation.
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [weak self] in
            guard let self, !self.isClosed else { return }
            Self.boostLinkClicked(url, self)
        }
    }

    func executeJavaScript(_ script: String) { if let handle { script.withCString { cra_browser_execute_javascript(handle, $0) } } }
    /// Every frame but the main one, other sites' included (Pause All Media).
    func executeJavaScriptInSubframes(_ script: String) {
        if let handle, !isClosed { script.withCString { cra_browser_execute_javascript_in_subframes(handle, $0) } }
    }
    /// Whether the page's DevTools are open, closing or asked for (the Mac's TabRuntime.devTools).
    private(set) var devTools = DevToolsToggle()

    /// Arc's handle between the page and docked DevTools (#1762): the split last laid out (from
    /// the top left of the page's place, `frontend` its size), DevTools' size when a drag started,
    /// and the appearance its look was last set for.
    private var devToolsSplit: (split: DevToolsHandle.Split, frontend: CGSize)?
    private var handleDragStart: CGFloat?
    private var handleLookDark: Bool?

    /// The page and the handle in the room the frontend left the page; nil for no handle.
    fileprivate func devToolsHandleSplit(room: CGRect, frontend: CGSize) -> DevToolsHandle.Split? {
        guard let split = DevToolsHandle.split(topLeftRoom: room, frontend: frontend) else {
            devToolsSplit = nil
            return nil
        }
        devToolsSplit = (split, frontend)
        setHandleLook()
        return split
    }

    /// Arc's greys for the app's appearance (DevToolsHandle.stops), set when it changes.
    private func setHandleLook() {
        let dark = WinAppearance.isDark
        guard let handle, dark != handleLookDark else { return }
        handleLookDark = dark
        let stops = DevToolsHandle.stops(dark: dark), dot = DevToolsHandle.dot(dark: dark)
        cra_browser_set_dev_tools_handle_look(handle, stops.map(\.location), stops.map(\.white), Int32(stops.count),
                                              Double(DevToolsHandle.dotDiameter), dot.white, dot.alpha)
    }

    /// A drag of the handle sets DevTools' size in the frontend, as a drag of its own divider does:
    /// it keeps the size within its limits, remembers it, and lays the page out again.
    fileprivate func dragDevToolsHandle(phase: Int32, by drag: CGVector) {
        guard let handle, let laid = devToolsSplit else { return }
        if phase == 0 { handleDragStart = DevToolsHandle.devToolsSize(topLeftSplit: laid.split, frontend: laid.frontend) }
        guard let start = handleDragStart else { return }
        if phase != 0, drag != .zero || phase == 2 {
            let size = DevToolsHandle.size(from: start, side: laid.split.side, dragDown: drag)
            DevToolsHandle.resizeScript(size).withCString { cra_browser_execute_javascript_in_dev_tools(handle, $0) }
        }
        if phase == 2 { handleDragStart = nil }
    }
    var hasDevTools: Bool { handle.map { cra_browser_has_dev_tools($0) != 0 } ?? false }

    /// Ctrl+Shift+I, Ctrl+Shift+J, Inspect Elements (BrowserManager.runDevTools on the Mac).
    /// DevTools open docked in the page's place, Chrome's frontend laying the page out beside them.
    func runDevTools(_ command: DevToolsToggle.Command) {
        guard let handle, !isClosed else { return }
        let (effect, frontend) = devTools.run(command)
        // A press made while DevTools close is done when they reopen (DevToolsToggle.didClose),
        // one made while they open once the frontend is up.
        if let frontend { frontend.withCString { cra_browser_set_dev_tools_action(handle, $0) } } else { cra_browser_set_dev_tools_action(handle, nil) }
        performDevTools(effect)
    }

    private func performDevTools(_ effect: DevToolsToggle.Effect) {
        guard let handle, !isClosed else { return }
        switch effect {
        case .show: cra_browser_show_dev_tools(handle)
        case .close: cra_browser_close_dev_tools(handle)
        case .frontend: cra_browser_apply_dev_tools_action(handle)
        case .none: break
        }
    }

    func printPage() { if let handle { cra_browser_print(handle) } }
    func viewSource() { if let handle { cra_browser_view_source(handle) } }

    /// One of Chrome's own commands by its IDC_ name; false when Chrome can't run it here.
    func runChromeCommand(_ name: String) -> Bool {
        guard let handle else { return false }
        return cra_browser_run_chrome_command(handle, name) != 0
    }

    /// CEF's ViewSource opens a temporary text file through Windows. The app command and the
    /// page/frame menu instead use the same shared address policy as the Mac, in a Cra tab.
    @MainActor
    private func viewSource(of address: String) {
        guard !isClosed, let source = ViewSource.address(for: address) else { return }
        delegate?.page(self, requestsNewTabWithURL: source, inBackground: false)
    }

    /// A DevTools protocol method (CraBrowser.sendDevToolsMethod on the Mac): `completion` gets
    /// the answer's JSON, or nil and the error. Always called, on the main thread.
    func sendDevToolsMethod(_ method: String, params: String = "{}", completion: @escaping @MainActor (String?, String?) -> Void) {
        let box = Unmanaged.passRetained(DevToolsCall(completion)).toOpaque()
        let done: CraDevToolsResult = { context, success, json, length in
            guard let context else { return }
            let call = Unmanaged<DevToolsCall>.fromOpaque(context).takeRetainedValue()
            let text = json.map { String(decoding: UnsafeRawBufferPointer(start: $0, count: length), as: UTF8.self) } ?? ""
            onMain { success != 0 ? call.completion(text, nil) : call.completion(nil, text) }
        }
        guard let handle, !isClosed else {
            done(box, 0, nil, 0)
            return
        }
        method.withCString { m in params.withCString { p in cra_browser_send_dev_tools_method(handle, m, p, box, done) } }
    }

    // MARK: What was on screen stays there

    /// The page has shown something a navigation would leave (PageHandover.leavesPage).
    fileprivate var showsPage = false
    /// The colour a navigation would leave (PageHandover.colour).
    private var handoverColor: String?
    /// Which cover is up: an answer or a time limit of an earlier one takes nothing away.
    private var coverGeneration = 0
    /// The cover's time limit and the next question to the page, held: a timer let go doesn't fire.
    private var coverTimer: WinScheduler?
    private var coverLimit: ScheduledWork?
    private var coverAsk: ScheduledWork?

    /// The page's background, or "" as the next document commits: the page left then stays on screen until the new one
    /// has drawn, not Chromium's white (PageHandover, #2070). Chromium has no frame of the new one yet at that point.
    @MainActor
    fileprivate func reportedBackground(_ hex: String) {
        if hex.isEmpty { canvasStep(.committed) }
        handoverColor = PageHandover.colour(after: hex, leaving: handoverColor)
        guard hex.isEmpty, showsPage, let handle, !isClosed,
              cra_browser_cover(handle, PageHandover.rgb(handoverColor).map { Int32($0) } ?? -1) != 0 else { return }
        coverGeneration += 1
        uncover(coverGeneration, after: PageHandover.holdLimit)
        uncoverWhenPainted(coverGeneration, since: ProcessInfo.processInfo.systemUptime)
    }

    @MainActor
    private func uncoverWhenPainted(_ generation: Int, since start: Double) {
        sendDevToolsMethod("Runtime.evaluate", params: PageHandover.handoverParams) { [weak self] reply, _ in
            guard let self, generation == self.coverGeneration, !self.isClosed else { return }
            let waited = ProcessInfo.processInfo.systemUptime - start
            if PageHandover.capturesNow(painted: PageHandover.painted(reply: reply), waited: waited) {
                self.showsPage = true
                self.uncover(generation)
                return
            }
            self.coverAsk?.cancel()
            self.coverAsk = self.coverTimer?.after(PageHandover.paintCheckInterval) { [weak self] in
                guard let self, generation == self.coverGeneration else { return }
                self.uncoverWhenPainted(generation, since: start)
            }
        }
    }

    @MainActor
    private func uncover(_ generation: Int) {
        guard generation == coverGeneration, let handle else { return }
        coverGeneration += 1
        coverLimit?.cancel()
        coverAsk?.cancel()
        (coverLimit, coverAsk) = (nil, nil)
        cra_browser_uncover(handle)
    }

    @MainActor
    private func uncover(_ generation: Int, after seconds: Double) {
        guard let timer = pageTimer() else { return uncover(generation) }
        coverLimit?.cancel()
        coverLimit = timer.after(seconds) { [weak self] in self?.uncover(generation) }
    }

    @MainActor
    private func pageTimer() -> WinScheduler? {
        if coverTimer == nil, let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil {
            coverTimer = WinScheduler(queue: queue)
        }
        return coverTimer
    }

    // MARK: Arc's canvas until the first page draws

    /// Non-nil while the canvas is in the page's place.
    private var canvas: PageCanvas?
    /// Which document was asked last: an earlier one's answer takes nothing away.
    private var canvasDocument = 0
    private var canvasLimit: ScheduledWork?
    private var canvasAsk: ScheduledWork?

    private func layCanvas(loading url: String) {
        guard let handle, let rgb = PageCanvas.rgb(loading: url, websitesDark: WinAppearance.isDark) else { return }
        canvas = PageCanvas()
        cra_browser_set_canvas(handle, Int32(rgb))
    }

    @MainActor
    fileprivate func canvasStep(_ event: PageCanvas.Event) {
        guard let step = canvas?.step(after: event) else { return }
        switch step {
        case .keep: break
        case .watch:
            canvasDocument += 1
            limitCanvas(PageHandover.holdLimit)
            endCanvasWhenPainted(canvasDocument)
        case .limit(let seconds): limitCanvas(seconds)
        case .wait:
            canvasLimit?.cancel()
            canvasLimit = nil
        case .end:
            canvas = nil
            canvasLimit?.cancel()
            canvasAsk?.cancel()
            (canvasLimit, canvasAsk) = (nil, nil)
            if let handle { cra_browser_set_canvas(handle, -1) }
        }
    }

    @MainActor
    private func limitCanvas(_ seconds: TimeInterval) {
        guard let timer = pageTimer() else { return canvasStep(.painted) }
        canvasLimit?.cancel()
        canvasLimit = timer.after(seconds) { [weak self] in
            guard let self else { return }
            self.canvasStep(.limitReached(onScreen: self.drawsNow))
        }
    }

    @MainActor
    private func endCanvasWhenPainted(_ document: Int) {
        sendDevToolsMethod("Runtime.evaluate", params: PageHandover.paintParams) { [weak self] reply, _ in
            guard let self, document == self.canvasDocument, self.canvas != nil, !self.isClosed else { return }
            if PageHandover.painted(reply: reply) { return self.canvasStep(.painted) }
            self.canvasAsk?.cancel()
            self.canvasAsk = self.pageTimer()?.after(PageHandover.paintCheckInterval) { [weak self] in
                guard let self, document == self.canvasDocument, self.canvas != nil else { return }
                self.endCanvasWhenPainted(document)
            }
        }
    }

    /// Page.captureScreenshot. One past the viewport (Capture Full Page) has Chromium lay the live page out at the
    /// capture's size: a picture of the page covers it until Chromium has drawn it at its own size again
    /// (PageCaptureFreeze, #1834). `completion` doesn't wait for that.
    @MainActor
    func captureScreenshot(params: String, completion: @escaping @MainActor (String?, String?) -> Void) {
        guard PageCaptureFreeze.capturesBeyondViewport(paramsJSON: params), let handle, !isClosed, cra_browser_cover(handle, -1) != 0 else {
            return sendDevToolsMethod("Page.captureScreenshot", params: params, completion: completion)
        }
        coverGeneration += 1
        let generation = coverGeneration
        uncover(generation, after: PageCaptureFreeze.maxFreezeDuration)
        sendDevToolsMethod("Page.captureScreenshot", params: params) { [weak self] shot, error in
            completion(shot, error)
            guard let self, generation == self.coverGeneration else { return }
            self.uncover(generation, after: PageCaptureFreeze.restoreBarrierTimeout)
            self.sendDevToolsMethod("Page.captureScreenshot", params: PageCaptureFreeze.restoreBarrierParams) { [weak self] _, _ in
                self?.uncover(generation)
            }
        }
    }

    /// File ▸ Save Page As (the Mac's PageCommands.savePageAs): Windows' Save dialog with
    /// Chrome's two kinds, then the file from DevTools (SavePage). `report` gets the toast.
    @MainActor func savePageAs(owner: UInt, title: String, report: @escaping @MainActor (String) -> Void) {
        let formats = SavePage.Format.allCases
        guard !isClosed,
              let chosen = WinShell.save(owner: owner, title: "Save Page As", fileName: SavePage.suggestedFileName(title: title),
                                         types: formats.map { (name: $0.typeName, fileExtension: $0.fileExtension) }) else { return }
        let format = SavePage.format(forPath: chosen.path, chosenType: formats[max(0, min(chosen.type, formats.count - 1))])
        let request = format.request
        sendDevToolsMethod(request.method, params: request.params) { reply, error in
            guard let text = format.contents(fromReply: reply),
                  (try? Data(text.utf8).write(to: URL(fileURLWithPath: chosen.path), options: .atomic)) != nil else {
                print("Cra: saving the page failed: \(error ?? "no data")")
                return report("Couldn’t Save the Page")
            }
            report("Page Saved")
        }
    }

    /// Edit ▸ Find ▸ Jump to Selection: the page scrolls its selection into view.
    func jumpToSelection() { executeJavaScript(FindSelection.jumpScript) }

    /// The connection of the page on screen (the Mac's sslStatus); nil before anything committed.
    var sslStatus: (status: ConnectionSecurity.Status, hasCertificate: Bool)? {
        guard let handle else { return nil }
        var out = CraSSLStatus()
        guard cra_browser_ssl_status(handle, &out) != 0 else { return nil }
        return (ConnectionSecurity.Status(secureConnection: out.secure_connection != 0, certStatus: UInt(out.cert_status),
                                          contentStatus: UInt(out.content_status)), out.has_certificate != 0)
    }

    /// Windows' certificate dialog for the page's certificate, over `owner`. Modal.
    @discardableResult
    func showCertificate(owner: UInt) -> Bool {
        guard let handle else { return false }
        return cra_browser_show_certificate(handle, owner) != 0
    }

    /// Arc's "Clear Cookies and Refresh" and "Clear Cache and Refresh" (SiteData on the Mac).
    func clearSiteDataAndReload(cookies: Bool) {
        guard let request = SiteDataClearing.request(url: currentURL, cookies: cookies) else { return }
        sendDevToolsMethod(request.method, params: request.params) { [weak self] _, error in
            if let error { print("Cra: clearing site data failed: \(error)") }
            self?.reload()
        }
    }

    /// The shared plan names the origin and Chromium storage types, then the required reload mode.
    func clearSiteDataAndReload(_ kind: SiteDataClearing.Kind) {
        let address = currentURL
        guard let request = SiteDataClearing.request(kind, url: address) else { return }
        sendDevToolsMethod(request.method, params: request.params) { [weak self] _, error in
            guard let self, !self.isClosed, self.currentURL == address else { return }
            if let error { print("Cra: clearing site data failed: \(error)") }
            switch request.reload {
            case .normal: self.reload()
            case .ignoringCache: self.reloadIgnoringCache()
            }
        }
    }

    /// Asynchronous: `pageDidClose` follows once Chromium is done.
    func close() {
        guard let handle, !isClosed else { return }
        isClosed = true
        cra_browser_close(handle)
    }

    fileprivate func answerPermission(_ id: UInt64, _ allowed: Bool) {
        if let handle, !isClosed { cra_browser_answer_permission(handle, id, allowed ? 1 : 0) }
    }

    fileprivate func didClose() {
        isClosed = true
        closedByPage = handle.map { cra_browser_closed_by_page($0) != 0 } ?? false
        handle = nil
        onMain { delegate?.pageDidClose(self) }
    }

    fileprivate var opaque: OpaquePointer? { handle }

    // MARK: Chromium → Swift

    /// Chromium calls back on the main thread (CraCEFWin.h). The context holds a retain on
    /// the page, released when it closes.
    private func callbacks() -> CraBrowserCallbacks {
        var cb = CraBrowserCallbacks()
        cb.context = Unmanaged.passRetained(self).toOpaque()
        cb.title_changed = { ctx, title in
            WebPage.with(ctx) { $0.delegate?.page($0, didChangeTitle: string(title)) }
        }
        cb.address_changed = { ctx, url in
            WebPage.with(ctx) { $0.delegate?.page($0, didChangeURL: string(url)) }
        }
        cb.renderer_terminated = { ctx, code in
            WebPage.with(ctx) {
                $0.rendererExit = (UUID(), Int(code), false)
                $0.delegate?.rendererEnded($0)
            }
        }
        cb.loading_changed = { ctx, loading, back, forward in
            WebPage.with(ctx) {
                if loading != 0 { $0.rendererExit = nil }
                $0.canvasStep(loading != 0 ? .loadingStarted : .loadingEnded)
                $0.delegate?.page($0, didChangeLoading: loading != 0, canGoBack: back != 0, canGoForward: forward != 0)
            }
        }
        cb.apply_page_rules = { ctx, url in
            WebPage.with(ctx) { WinBlockLists.apply(to: $0, url: string(url)) }
        }
        cb.committed_load_changed = { ctx, committed in
            WebPage.with(ctx) { $0.delegate?.page($0, didChangeCommittedLoad: committed != 0) }
        }
        cb.progress_changed = { ctx, progress in
            WebPage.with(ctx) { $0.delegate?.page($0, didChangeProgress: progress) }
        }
        cb.load_finished = { ctx, url, status in
            WebPage.with(ctx) {
                $0.showsPage = PageHandover.leavesPage(loaded: string(url))
                $0.delegate?.page($0, didFinishLoadingURL: string(url), statusCode: Int(status))
            }
        }
        cb.favicon_loaded = { ctx, iconURL, png, length in
            guard let png else { return }
            let data = Data(bytes: png, count: length)
            WebPage.with(ctx) { $0.delegate?.page($0, didLoadFavicon: data, forURL: string(iconURL)) }
        }
        cb.status_message_changed = { ctx, message in
            WebPage.with(ctx) { $0.delegate?.page($0, didChangeStatusMessage: string(message)) }
        }
        cb.theme_color_reported = { ctx, hex in
            WebPage.with(ctx) { $0.delegate?.page($0, didReportThemeColor: string(hex)) }
        }
        cb.background_color_reported = { ctx, hex in
            WebPage.with(ctx) {
                $0.reportedBackground(string(hex))
                $0.backgroundColor = string(hex)
                $0.delegate?.page($0, didReportBackgroundColor: string(hex))
            }
        }
        cb.fullscreen_changed = { ctx, fullscreen in
            WebPage.with(ctx) { $0.delegate?.page($0, didChangeFullscreen: fullscreen != 0) }
        }
        cb.new_tab_requested = { ctx, url, background in
            let url = string(url)
            WebPage.with(ctx) { page in
                guard !page.opensAppLinkHere(url) else { return }
                page.delegate?.page(page, requestsNewTabWithURL: url, inBackground: background != 0)
            }
        }
        cb.link_menu_items = { ctx in
            WebPage.with(ctx, Int32(0)) { page in LinkMenuExtra.mask(page.delegate?.linkMenuExtras(for: page) ?? []) }
        }
        cb.link_menu_chosen = { ctx, url, item in
            let url = string(url)
            guard let extra = LinkMenuExtra(rawValue: Int(item)) else { return }
            WebPage.with(ctx) { $0.delegate?.page($0, opensLink: url, in: extra) }
        }
        // An Alt-clicked link, which Chromium downloads, opens in Split View as in Arc (#298), where
        // the page offers Open Link in Split View (BrowserManager's opensSplitForDownloadURL).
        cb.download_opens_split = { ctx, url, keys, age in
            let url = string(url)
            return WebPage.with(ctx, Int32(0)) { page in
                if page.delegate?.page(page, takesClickedDownloadOf: url, windowsKeys: Int(keys), clickAge: age) == true { return 1 }
                guard LinkSplitClick.opensSplit(downloadOf: url, clickModifiers: LinkSplitClick.modifiers(windowsKeys: Int(keys)), clickAge: age),
                      page.delegate?.linkMenuExtras(for: page).contains(.splitView) == true else { return 0 }
                page.delegate?.page(page, opensLink: url, in: .splitView)
                return 1
            }
        }
        cb.view_source_requested = { ctx, url in
            WebPage.with(ctx) { $0.viewSource(of: string(url)) }
        }
        cb.popup_host_requested = { ctx, url, background in
            let url = string(url)
            let host = WebPage.with(ctx, UInt(0)) { page in
                // An ad the page opens in a new tab, often on a click anywhere on it, which Chromium's pop-up
                // blocker lets through (BrowserManager's popupHostForURL).
                if WinPopupRules.stops(url: url, opener: page.currentURL) { return 0 }
                // A boost's link is offered on a click (opens_peek), never for a page that opens one by itself.
                if BoostOffer.isLink(url) || page.opensAppLinkHere(url) { return 0 }
                return page.delegate?.page(page, popupHostForURL: url, inBackground: background != 0)?.opaque.map { UInt(bitPattern: $0) } ?? 0
            }
            return OpaquePointer(bitPattern: host)
        }
        cb.opens_peek = { ctx, url, shift, newTab in
            let url = string(url)
            return WebPage.with(ctx, false) { page in
                // Asked before popup_host_requested: a page's ad tab opens in no Peek either, and that call stops it.
                if BoostOffer.isLink(url) {
                    page.offerBoost(url)
                    return true
                }
                if newTab != 0, WinPopupRules.stops(url: url, opener: page.currentURL) { return false }
                return page.delegate?.page(page, opensPeekForURL: url, shiftClick: shift != 0, newTab: newTab != 0) ?? false
            } ? 1 : 0
        }
        cb.key_event = { ctx, event in
            guard let event else { return 0 }
            let key = KeyPress(event.pointee)
            return WebPage.with(ctx, false) { $0.delegate?.page($0, handleKey: key) ?? false } ? 1 : 0
        }
        cb.unhandled_key_event = { ctx, event in
            guard let event else { return 0 }
            let key = KeyPress(event.pointee)
            return WebPage.with(ctx, false) { $0.delegate?.page($0, handleUnhandledKey: key) ?? false } ? 1 : 0
        }
        cb.download_updated = { ctx, info in
            guard let d = info?.pointee else { return }
            let state: DownloadInfo.State = switch d.state {
            case CraDownloadStateComplete: .complete
            case CraDownloadStateCancelled: .cancelled
            case CraDownloadStateInterrupted: .interrupted
            default: .inProgress
            }
            let download = DownloadInfo(identifier: d.identifier, url: string(d.url), fullPath: string(d.full_path),
                                        suggestedName: string(d.suggested_name), receivedBytes: d.received_bytes,
                                        totalBytes: d.total_bytes, percent: Int(d.percent), state: state,
                                        paused: d.paused != 0)
            WebPage.with(ctx) { $0.delegate?.page($0, didUpdateDownload: download) }
        }
        cb.permission_requested = { ctx, id, origin, kinds in
            let origin = string(origin)
            WebPage.with(ctx) { page in
                guard let delegate = page.delegate else {
                    page.answerPermission(id, false)
                    return
                }
                delegate.page(page, requestsPermissionForOrigin: origin, kinds: PermissionKinds(rawValue: kinds)) {
                    [weak page] allowed in page?.answerPermission(id, allowed)
                }
            }
        }
        cb.find_result = { ctx, count, active in
            WebPage.with(ctx) { $0.delegate?.page($0, didFindMatches: Int(count), activeMatch: Int(active)) }
        }
        cb.media_capture_changed = { ctx, capturing in
            WebPage.with(ctx) { page in
                page.isCapturingMedia = capturing != 0
                page.delegate?.page(page, didChangeMediaCapture: capturing != 0)
            }
        }
        cb.focus_received = { ctx in
            WebPage.with(ctx) { $0.delegate?.pageDidReceiveFocus($0) }
        }
        cb.dev_tools_opened = { ctx in
            WebPage.with(ctx) { page in
                page.devTools.didOpen()
                BoostEditorWin.shared.devToolsChanged(page)
            }
        }
        cb.dev_tools_closed = { ctx in
            WebPage.with(ctx) { page in
                page.performDevTools(page.devTools.didClose())
                BoostEditorWin.shared.devToolsChanged(page)
            }
        }
        cb.dev_tools_panel = { ctx, panel in
            let panel = string(panel)
            WebPage.with(ctx) { $0.devTools.didShowPanel(panel) }
        }
        cb.dev_tools_key_event = { ctx, event in
            guard let event else { return 0 }
            let key = KeyPress(event.pointee)
            return WebPage.with(ctx, false) { $0.delegate?.page($0, handleDevToolsKey: key) ?? false } ? 1 : 0
        }
        cb.dev_tools_handle_split = { ctx, room, width, height, page, strip in
            guard let room, let page, let strip else { return 0 }
            let r = room.pointee
            let split = WebPage.with(ctx, DevToolsHandle.Split?.none) {
                $0.devToolsHandleSplit(room: CGRect(x: r.x, y: r.y, width: r.width, height: r.height),
                                       frontend: CGSize(width: width, height: height))
            }
            guard let split else { return 0 }
            func rect(_ c: CGRect) -> CraRectD { CraRectD(x: Double(c.minX), y: Double(c.minY), width: Double(c.width), height: Double(c.height)) }
            page.pointee = rect(split.page)
            strip.pointee = rect(split.handle)
            return DevToolsHandle.bridgeCode(split.side)
        }
        cb.dev_tools_handle_drag = { ctx, phase, dx, dy in
            WebPage.with(ctx) { $0.dragDevToolsHandle(phase: phase, by: CGVector(dx: dx, dy: dy)) }
        }
        cb.closed = { ctx in
            guard let ctx else { return }
            Unmanaged<WebPage>.fromOpaque(ctx).takeRetainedValue().didClose()
        }
        return cb
    }

    /// The page a callback's context stands for, on the main actor (the callback is on the
    /// main thread already).
    private static func with<T>(_ context: UnsafeMutableRawPointer?, _ fallback: T, _ body: @MainActor (WebPage) -> T) -> T {
        guard let context else { return fallback }
        let page = Unmanaged<WebPage>.fromOpaque(context).takeUnretainedValue()
        return onMain { body(page) }
    }

    private static func with(_ context: UnsafeMutableRawPointer?, _ body: @MainActor (WebPage) -> Void) {
        with(context, (), body)
    }
}

/// A DevTools call's completion, held across the C callback.
private final class DevToolsCall {
    let completion: @MainActor (String?, String?) -> Void
    init(_ completion: @escaping @MainActor (String?, String?) -> Void) { self.completion = completion }
}

private func string(_ cString: UnsafePointer<CChar>?) -> String {
    cString.map { String(cString: $0) } ?? ""
}
