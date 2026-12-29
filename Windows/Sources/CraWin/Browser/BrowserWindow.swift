import CraCEFWin
import CraCore
import Foundation
import Observation
import UWP
import WinAppSDK
import WindowsFoundation
import WinSDK
import WinUI

/// One browser window on the shared SidebarStore: the toolbar, address box and sidebar on
/// the left, the open tab's page on the right (or its split's panes, side by side or stacked).
/// The Windows counterpart of MainWindowController and BrowserManager, smaller for now: a
/// page made when its tab is first shown and closed when the tab leaves the sidebar or is
/// unloaded. Each window draws one of the store's window sessions (WindowSession): its focused
/// space and selected tabs; a private window's session has an incognito space of its own and
/// its pages load in the off-the-record profile.
@MainActor
final class BrowserWindow {
    let store: SidebarStore
    /// The store's window session this window shows.
    let windowID: UUID
    /// A private (incognito) window.
    let isIncognito: Bool
    /// Arc's Blank Window (#220): a normal window with a sidebar of its own, "This Window".
    var isBlank: Bool { store.isBlank(window: windowID) }
    /// A window that shows only a space of its own (incognito or Blank): not one of the normal
    /// windows a link, a Little Window's page or New Window goes to.
    var isStandalone: Bool { isIncognito || isBlank }
    /// The app's windows: new ones, and this one going.
    private weak var host: BrowserWindowHost?
    /// XAML in the sidebar column only, so the page gets real clicks (HostWindow).
    private(set) var window: HostWindow!
    private var sidebar: SidebarView!
    private let sidebarPanel = Grid()
    /// What the sidebar's gradient was last painted for (paintSidebarGradient).
    private var gradientKey: [Double] = []
    private var gradientColors: [RGB] = []
    /// A three-colour theme's third colour over the column, from the window's top down (#1581).
    private let themeOverlay = Border()
    private var overlayKey: [Double] = []
    /// The header's glyphs but ↻ (`reloadIcon`), kept for their colour (`syncHeaderLayout`).
    private let sidebarGlyph = FontIcon()
    private let backGlyph = UI.text("\u{2190}", trimmed: false), forwardGlyph = UI.text("\u{2192}", trimmed: false)
    private let selectorGlyph = UI.text("\u{2304}", trimmed: false), moreGlyph = UI.text("\u{2022}\u{2022}\u{2022}", trimmed: false)
    /// The sidebar header's buttons' hover and press (SidebarPressMotion).
    private var pressMotions: [SidebarPressMotion] = []
    /// The theme's grain over the sidebar's gradient (ThemeGrain, the Mac's ThemeNoiseView): a black or white layer,
    /// made for the widest column and tallest window so far, and what it was made for.
    private let grainImage = WinUI.Image()
    private var grainKey: (texture: ThemeOverlay, dark: Bool, opacity: Double, scale: Double, width: Int, height: Int)?
    /// The space the sidebar last drew and its colours, for the slide to the next (slideIfSwitched).
    private var slidSpace: UUID?
    private var lastDrawnColors: [RGB]?
    /// A space switch's slide under way: the colours it fades from, its side (+1 right, -1 left),
    /// when it began and how far the colours have come.
    private var slide: (from: [RGB], direction: Double, started: Double, blend: Double)?
    private var slideTimer: WinAppSDK.DispatcherQueueTimer?
    /// The header's row and the sidebar: what the Library takes the place of, with the address pill (`syncAddressPill`).
    private var sidebarParts: [FrameworkElement] = []
    /// Arc's Library in the sidebar (LibraryView): the page shown, nil while it shows the tabs.
    /// Arc keeps it per window and opens it again on the page last shown.
    private var library: LibraryView!
    private var libraryPage: LibraryPage?
    /// The hidden sidebar brought out over the page (Ctrl+S hides it); set up with the window.
    private var floatingSidebar: FloatingSidebar!
    /// What the column shows as last laid out: docked beside the pages, or hidden.
    private var sidebarDocked = true
    private var lastLibraryPage: LibraryPage = .downloads
    /// The open tab's address; a click opens the command bar on it (Arc's URL bar in the sidebar).
    private let address = TextBlock()
    private let addressGlass = FontIcon()
    private var addressButton: Button!
    /// The sidebar's toggle button, which takes the keyboard when the toolbar has the address.
    private var sidebarToggle: Button!
    /// Arc's downloads list over the bottom of the sidebar, and its button in the footer.
    private var downloads: DownloadsTray!
    private var downloadLanding: DownloadLandingWin?
    /// Downloads this window's pages started (the stall check), and the ones it has recorded.
    private var windowDownloads: Set<UInt32> = []
    /// Pages whose tab closed because they only downloaded, kept out of sight until their
    /// downloads end: Chromium reports a download only to the page it came from (`DownloadOnlyTabs`).
    private var downloadOnly = DownloadOnlyTabs<ObjectIdentifier>()
    private var downloadOnlyPages: [ObjectIdentifier: WebPage] = [:]
    /// Delete Space…'s question while it is up.
    private var deleteSpaceSheet: AppDialog?
    private var clearArchiveSheet: AppDialog?
    /// The share link's warning while it is up.
    private var shareLinkSheet: AppDialog?
    private var finishedDownloads: Set<UInt32> = []
    private var downloadWatchdog: WinAppSDK.DispatcherQueueTimer?
    private let dispatcher: WinAppSDK.DispatcherQueue
    /// The window's HWND: every page is a child window of it.
    private var hwnd: UInt = 0
    /// The window's HWND, for the hover tips' tones (ArcTip).
    var nativeHandle: UInt { hwnd }
    /// Arc paints a browser window's tips from its space's palette.
    var tooltipTones: TooltipTones { TooltipTones(theme: store.focusedSpace(window: windowID).theme) }

    /// Pages by tab id.
    private var pages: [UUID: WebPage] = [:] {
        // The sidebar's faded rows and Unload Tab read which tabs are loaded (LoadedPages).
        didSet { LoadedPages.shared.set(Set(pages.keys), window: windowID) }
    }
    /// Each tab's Reader (#1202), over its page while that page shows.
    private var readers: [UUID: ReaderOverlay] = [:]
    /// Capture in Portrait Mode's popover while it is open.
    private var portraitPopover: PortraitCapturePopover?
    /// Every page this window made that Chromium hasn't finished closing: the window waits for
    /// them before it goes (CEF's DoClose order). Other windows' pages don't count.
    private var livePages: Set<ObjectIdentifier> = []
    /// The selected tab's page: the focused pane, which takes the keyboard and the commands.
    private weak var shownPage: WebPage?
    /// The Boost editor's Zap shelf and the tab whose page ends above it.
    private(set) var zapShelf: ZapShelfWin?
    private var zapShelfTab: UUID?
    /// When each page this window made was created, until its first focus: Chromium focuses a
    /// new browser by itself once it has a window, after the redraw that showed it (a split's
    /// new pane after Add To Split), and that focus mustn't select its tab.
    private var newPages: [ObjectIdentifier: Date] = [:]
    private var shownTabID: UUID?
    /// Tabs whose video went into Picture in Picture as they were left: it comes back with them.
    private var autoPictureInPicture: Set<UUID> = []
    /// The panes on screen, in order: the selected tab, or every pane of its split. Their frames
    /// and the gaps between them, in physical pixels relative to the client area.
    private var paneIDs: [UUID] = []
    private var paneFrames: [UUID: PixelRect] = [:]
    /// A split's panes' own bars (Arc 1.171, GitHub #178), by pane position, and where each sits:
    /// over its pane's top, which the page leaves free (paneFrames are the pages').
    private var paneBars: [ToolbarView] = []
    private var paneBarFrames: [UUID: PixelRect] = [:]
    private var hoveredPaneBar: Int?
    /// The Split View Options menu, kept while it shows (a MenuFlyout made from Swift is only a wrapper).
    private var splitOptionsMenu: MenuFlyout?
    private var paneGaps: [PixelRect] = []
    /// The same layout in DIPs from the page area's top left, for hit-testing the dividers.
    private var paneLayoutResult = SplitPaneLayout.Result()
    private var paneOrientation: SplitOrientation = .horizontal
    /// A sidebar tab dragged over the panes: the split it would make, the window over the region
    /// that shows it, and the tab shown in place of the dragged one (splitDragMoved).
    private var splitDropTarget: SplitDropProposal.Target?
    private var splitDropOverlay: UInt = 0
    private var splitDropSwap: (dragged: UUID, shown: UUID)?
    /// A divider being dragged: its index among the layout's dividers, where it was pressed, and the
    /// split's arrangement then (a row, a grid or stacks, `SplitArrangement`). `current` follows the
    /// pointer and is saved to the split on release.
    private var paneDrag: (divider: Int, x: Int32, y: Int32, start: SplitArrangement, current: SplitArrangement)?
    /// The drag's starting geometry never follows the preview. Only the final release writes the split.
    private var paneMove: (split: UUID, move: SplitPaneMove, geometry: SplitArrangement.Geometry, data: SplitData)?
    private var paneSlide: SplitPaneSlide?
    private var paneSlideTimer: WinAppSDK.DispatcherQueueTimer?
    /// Ctrl+T, Ctrl+L: ranked by CraCore's SuggestionEngine, drawn in a window of its own over the page.
    private var engine: SuggestionEngine!
    private var commandBar: CommandBarView!
    private var commandWindow: FloatingWindow?
    private var commandBarHeight = CommandBarView.height(forRows: 0)
    /// New tabs Air Traffic Control may still move when their first page redirects (#868).
    private var redirectStates: [UUID: LinkRedirectState] = [:]
    /// Per tab: whether a title its page sets now goes in its history entry (HistoryTitle).
    private var historyTitles: [UUID: HistoryTitle] = [:]
    /// The address panel's width in DIPs while the bar opened from the sidebar's address shows (#663).
    private var commandBarPanelWidth = SidebarAddressPanel.fieldMin + SidebarAddressPanel.chrome
    /// The bar is the developer bar's suggestions, over the bar (#1736), and whether it committed.
    private var commandBarOverDeveloperBar = false
    private var commandBarCommitted = false
    /// The bar closed because another window came to the front: that window keeps the keyboard.
    private var commandBarDeactivated = false
    /// Cra's home page (CraCore HomePage) in the card with nothing to show, on an island of its own.
    private let homePage = HomePageView()
    /// The page is in a card now.
    private var homeShown = false
    /// The New Tab Ctrl+T made with New tab opens ▸ Home Page: it closes when left still empty, and Escape closes it.
    private var homeTabID: UUID?
    /// The bar is open on the page's box, field over field.
    private var commandBarOnHome = false
    /// The page itself (its box, a key) opened its search: Arc's bar over it doesn't apply.
    private var homeSearchFromPage = false
    /// The page just came in: its search opens on the box once the window is in use (startHomeSearch).
    private var homeSearchWaits = false
    /// The card the page is in, in physical pixels relative to the client area.
    private var homeFrame: PixelRect?
    /// How often the page has come in: the shortcut tip turns over with it (the Mac's HomeExtrasState.shows).
    private var homeShows = 0
    /// The spaces' tabs whose page has played its first-time light here (the Mac's homeIntroSeen).
    private var homeIntroSeen: Set<String> = []
    /// Waits for the search to take the keys before voice typing starts (dictateOnHome).
    private var homeDictation: WinAppSDK.DispatcherQueueTimer?
    /// Try It for a Week was pressed and Windows Settings is open on Default apps: the week starts once Cra is the
    /// default (Windows says nothing back), with the browser that had the links before. App-wide: any window sees it.
    private static var homeTrialPending: PendingTrial?
    /// The home page's pictures no space keeps are cleared once a launch (HomeBackgroundFiles.removeUnused).
    private static var homeBackgroundsTidied = false
    private struct PendingTrial { let previous: String? }
    /// Ctrl+F: find in the shown page, in a window of its own at the page's top right.
    private let findBar = FindBarView()
    /// Right-click Back or Forward: the tab's pages that way (BackForwardMenu, #416). Kept here:
    /// a MenuFlyout made from Swift is only a wrapper, freed with its last Swift reference.
    private let backMenu = MenuFlyout()
    private let forwardMenu = MenuFlyout()
    /// Context menus do one refresh; Developer Mode's selector also remembers the site's mode.
    private var reloadMenu: ReloadMenuController!
    private var reloadSelector: ReloadMenuController!
    private var paneReloadMenus: [ReloadMenuController] = []
    private let reloadIcon = ReloadIconView(size: 15)
    /// The shown page's history rows, as last read, and which page they are from.
    private var historyRows: [BackForwardMenu.Direction: [BackForwardMenu.Row]] = [:]
    private var historyPage: ObjectIdentifier?
    /// Arc's Developer Mode bar over a site's page (HostWindow's strip).
    private let developerBar = DeveloperBarView()
    private var developerTabID: UUID?
    /// Arc's toolbar over the page (View ▸ Show Toolbar), in the same strip.
    private let pageToolbar = ToolbarView()
    /// What the strip shows now.
    private var topBar: WindowTopBar = .none
    /// Automatically Hide Toolbar: the toolbar floats over the page's top (ToolbarAutoHide.floats),
    /// out while the tracker says so, from a 30 ms pointer poll (Windows sends no hover over pages).
    private var toolbarFloats = false
    private var toolbarTracker = ToolbarAutoHideTracker()
    private var toolbarPoll: WinAppSDK.DispatcherQueueTimer?
    /// The sidebar's ← → ↻, which the toolbar takes over while it shows (`toolbarHasNavigation`), with the address.
    private var sidebarNavigation: [FrameworkElement] = []
    private var toolbarHasNavigation = false
    /// The sidebar's address pill (`syncAddressPill`).
    private let addressPill = Grid()
    private var findWindow: FloatingWindow?
    private var findVisible = false
    private var refreshQueued = false
    /// The window is waiting for Chromium to close its pages; then it closes for good.
    private var closing = false
    private var readyToClose = false
    private var closeTimer: WinAppSDK.DispatcherQueueTimer?
    /// Arc's loading bar at the window's top middle, for the page in front.
    private var loadingBar: LoadingBar?
    private var launchBand: UInt = 0
    private var launchTick: ScheduledWork?
    /// The panes whose tab another window shows (PageElsewhere, #1499), and the card over them.
    private var elsewhereTabs: [UUID] = []
    private var elsewhereCard: ElsewhereCard?
    /// Arc's link preview at the bottom left of the page with the hovered link (#689, #1771).
    private var linkPreview: LinkPreviewView?
    /// The tab whose page the link preview names.
    private var linkPreviewTab: UUID?
    /// The docked sidebar's edge, which a drag resizes (`SidebarResize`).
    private var sidebarEdge: SidebarEdge?
    private var sidebarResize: SidebarResize?
    /// The drag under way hid the sidebar; dragged back, it shows again.
    private var hiddenByResize = false
    /// The tab sidebar's width in DIPs: the one saved (`WindowPrefs.sidebarWidth`, shared by
    /// every window), or the drag's while one is on.
    private var tabSidebarWidth = WindowPrefs().sidebarWidth { didSet { syncHeaderLayout(); syncPillPins(reload: false) } }
    /// The sidebar header's row (Arc's regular or narrow layout, SidebarHeaderLayout) and its parts.
    private var headerRow: StackPanel?
    private var headerButtons: (back: Button, forward: Button, reload: Button, selector: Button, more: Button)?
    /// The narrow header's ••• menu (Reload, Toggle Sidebar), kept: a Swift MenuFlyout is a wrapper.
    private let headerMoreMenu = MenuFlyout()
    /// Tries the sidebar's keyboard focus again while the XAML is still loading (focusSidebar).
    private var sidebarFocusRetry: WinAppSDK.DispatcherQueueTimer?
    /// Ctrl+,: one for the app, made the first time any window opens it, then hidden and shown
    /// again (over the window that asked).
    private static var settingsWindow: SettingsWindow?
    /// Help ▸ Essential Keyboard Shortcuts, made the first time it is asked for.
    private var essentialShortcutsCard: EssentialShortcutsCard?
    /// Use Both's check that the page kept a press (watchUseBoth).
    private var useBothWatch: ScheduledWork?
    /// Esc in the window's own full screen (F11): Arc's toast and two presses (WindowFullscreenEscape, #1398).
    private var windowFullscreenEscape = WindowFullscreenEscape()
    /// Pages holding their own (HTML) full screen, a video's: Esc there is the page's.
    private var fullscreenPages: Set<ObjectIdentifier> = []
    /// Permission requests for the user: one card at a time, and only for a page on screen; a
    /// tab behind waits until it's shown, as Chrome does (CraCore's `PermissionLine`, #286).
    private var permissions = PermissionLine<PagePermission>()
    private let permissionPrompt = PermissionPromptView()
    private var permissionWindow: FloatingWindow?
    private var permissionHeight = 120.0
    private let profileDialog = ProfileDialogView()
    /// "Quit Cra?" over this window while it asks (Arc's dialog sheet).
    private var quitSheet: AppDialog?
    /// Edit Pinned Page ▸ Edit… on a pinned tab or favorite.
    private lazy var editPinnedDialog = EditPinnedURLDialog()
    private lazy var quickActionsDialog = QuickActionsDialog(store: store)
    private var profileWindow: FloatingWindow?
    private var profileDialogHeight = 400.0
    private let importDialog = ImportDialogView()
    private var importWindow: FloatingWindow?
    private var importDialogHeight = 300.0
    private var onboarding: OnboardingView?
    private var onboardingWindow: FloatingWindow?
    /// The sliders button at the end of the address pill, and the Site Control Center it opens.
    private var sliders: Button!
    /// Arc's squircle sliders (#1742).
    private let slidersGlyph = SiteControlsGlyphView(side: 16)
    /// Page translation through Google Translate's website (#310, WebTranslate): each tab's
    /// state, the language its original page is in, and the toast its next load owes.
    private var translations: [UUID: PageTranslation] = [:]
    private var translateSource: [UUID: String] = [:]
    private var translateToast: [UUID: PageTranslation.Step] = [:]
    private let translatePopover = TranslatePopover()
    /// The address pill's second line, "Translation Available" (Arc's), while the toolbar is hidden.
    private var translateLine: Button!
    private let translateLabel = TextBlock()
    private let translateGlyph = FontIcon()
    /// The pill's pinned extensions, before the sliders (syncPillPins), and what they show.
    private let pillPins = StackPanel()
    private var pillPinsShown: [ToolbarView.Pin]?
    /// The profile's pins as last read, for a sidebar resize to fit again without reading them.
    private var pillPinsAll: [ToolbarView.Pin] = []
    /// The pill's pin buttons by extension id, kept for their popups to hang from.
    private var pillPinButtons: [String: Button] = [:]
    private let siteControl = SiteControlCenterView()
    private var siteOrigin: SiteControlCenterOrigin?
    private var siteOriginHost: String?
    private var siteControlWindow: FloatingWindow?
    /// When the Site Control Center last closed because another window took the front: a press
    /// on the sliders right then is the click that closed it, and doesn't open it again.
    private var siteControlClosed = Date.distantPast
    /// An extension's popup page (ExtensionLaunch.popupWindow), under the sliders.
    private var extensionPopup: ExtensionPopup?
    /// The popup that last started closing, and when: a click on its extension's button takes
    /// the popup's activation and closes it before the click itself runs (ExtensionPopupToggle).
    private var closedExtensionPopup: (id: String, profile: String?, at: Date)?
    private var toast: ToastView!
    /// Tab sleeping: when each page went out of sight, when a page that refused may be asked
    /// again, and the minute's pass (BrowserManager.sleepIdleTabs on the Mac).
    private var hiddenAt: [UUID: Date] = [:]
    private var sleepAskAfter: [UUID: Date] = [:]
    private var sleepTimer: WinAppSDK.DispatcherQueueTimer?
    /// Which pages make sound (AudibleProbe), asked every second: stock CEF doesn't say.
    private var audibleTimer: WinAppSDK.DispatcherQueueTimer?
    private var audible = AudibleProbe.Tracker()
    /// Arc's now-playing player at the bottom of the sidebar (#33): its cards and their view.
    private var nowPlaying = NowPlayingList()
    private var playerPages: [UUID: WinPlayerPage] = [:]
    private var playerCarded: Set<UUID> = []
    private var playerAwaitingPip: [UUID: Date] = [:]
    /// The pages that made sound at their last answer (no hold): music notes follow it.
    private var soundPlaying: Set<UUID> = []
    private let nowPlayingTray = NowPlayingTray()
    /// Arc's Ctrl+Tab switcher over the space's recent tabs.
    private var tabSwitcher: TabSwitcherWindow!
    private var switcherAllSpaces = false
    /// When each page's load started (LoadingIndicator.Clock): the bar's pill widens into the
    /// track 3 s in, as Arc's, and says what the "Still waiting" toast did (#942, #256).
    private var loadClocks: [ObjectIdentifier: LoadingIndicator.Clock] = [:]
    private var loadingBarCheck: ScheduledWork?
    private lazy var clock = WinScheduler(queue: dispatcher)
    /// A full-page capture is running.
    private var capturing = false
    private var captureEditor: CaptureEditorWin?
    /// The Peek closed last over this window and the tab it came from: Arc's Ctrl+Shift+T brings
    /// it back when nothing was archived after it.
    var closedPeek: (url: String, tabID: UUID?, at: Date)?

    /// What a new window opens when the sidebar has nothing to show.
    static let startPage = "https://crabrowser.app"

    /// `frame`: where the window opens (a restored or cascaded one); nil lets Windows place it.
    /// `newWindow`: opened by New Window, so it starts with the command bar rather than a page.
    init(store: SidebarStore, session: WindowSession, frame: WindowFrame?, newWindow: Bool = false,
         dispatcher: WinAppSDK.DispatcherQueue, host: BrowserWindowHost) throws {
        self.store = store
        windowID = session.id
        isIncognito = session.isIncognito
        self.host = host
        self.dispatcher = dispatcher
        let incognito = session.isIncognito
        engine = SuggestionEngine(store: store) {
            WinKeyBindings.shared.barCommands(display: \.windowsDisplay, inPrivateWindow: incognito)
        }
        commandBar = CommandBarView(engine: engine, store: store, windowID: session.id)
        commandBar.currentPageURL = { [weak self] in self?.shownPage?.currentURL }
        sidebar = SidebarView(store: store, windowID: session.id, actions: self)
        downloads = DownloadsTray(history: .shared, incognito: isIncognito, dispatcher: dispatcher)
        sidebar.attachNowPlaying(nowPlayingTray.root)
        sidebar.attachDownloads(button: downloads.button, list: downloads.list)
        // A private window shows only its own space: no Spaces page (Manage Spaces…).
        let spacesPage = incognito ? nil : SpacesManagerView(store: store, windowID: session.id, actions: self)
        library = LibraryView(store: store, history: .shared, incognito: isIncognito, dispatcher: dispatcher, spaces: spacesPage, actions: self)
        downloads.onClick = { [weak self] in self?.toggleLibrary() }
        let pointer: () -> (x: Double, y: Double)? = { [weak self] in
            guard let self, let window = self.window, let host = HWND(bitPattern: self.hwnd) else { return nil }
            var p = POINT(x: Int32.min, y: Int32.min)
            _ = GetCursorPos(&p)
            guard p.x != Int32.min else { return nil }
            _ = ScreenToClient(host, &p)
            // The XAML island starts at the client area's top left, or where it floats.
            let origin = window.columnOrigin
            return (Double(p.x - origin.x) / window.scale, Double(p.y - origin.y) / window.scale)
        }
        downloads.pointer = pointer
        sidebar.pointer = pointer
        sidebar.folderPreview.host = { [weak self] in self?.window }
        sidebar.tabCard.host = { [weak self] in self?.window }
        sidebar.favoritePreview.host = { [weak self] in self?.window }
        if LiveCalendarWin.shared.parent() == nil {
            LiveCalendarWin.shared.parent = { [weak self] in self.flatMap { $0.hwnd == 0 ? nil : $0.hwnd } }
        }
        // A sidebar drag holds the mouse in the window itself, so no page sees it go by.
        sidebar.captureMouse = { [weak self] in
            guard let self, let host = HWND(bitPattern: self.hwnd) else { return }
            _ = SetCapture(host)
        }
        tabSidebarWidth = SidebarResizeHandle.restored(store.prefs.sidebarWidth)
        let strip = Grid()
        strip.children.append(developerBar.root)
        strip.children.append(pageToolbar.root)
        window = try HostWindow(content: makeLayout(), topBar: strip, sidebarWidth: tabSidebarWidth, frame: frame, browser: true,
                                background: Self.paneColor(SidebarPalette(store.focusedSpace(window: session.id).theme)))
        window.title = Self.title(nil, incognito: isIncognito)
        hwnd = window.hwnd
        loadingBar = LoadingBar(owner: hwnd, dispatcher: dispatcher)
        makeLinkPreview()
        sidebarEdge = SidebarEdge(owner: hwnd)
        window.onLayout = { [weak self] _ in
            self?.paintSidebarGradient()
            self?.placeLoadingBar()
            self?.placeElsewhereCard()
            self?.placeSidebarEdge()
            self?.syncLibraryWidth()
            self?.repositionPeeks()
            self?.layoutPanes()
            self?.placeCommandBar()
            self?.placeFindBar()
            self?.placePermissionPrompt()
            self?.hideSiteControlCenter()
        }
        window.onMove = { [weak self] in
            self?.placeLoadingBar()
            self?.placeSidebarEdge()
            self?.repositionPeeks()
            self?.placeFindBar()
            self?.placeZapShelf()
            self?.syncReaders()
            self?.placePermissionPrompt()
            self?.hideSiteControlCenter()
            self?.toast?.ownerMoved()
            self?.linkPreview?.place()
            self?.placeElsewhereCard()
        }
        window.onMouse = { [weak self] event in self?.handlePaneMouse(event) }
        window.cursor = { [weak self] x, y in self?.paneCursor(x: x, y: y) }
        window.onActivate = { [weak self] in
            guard let self, !self.closing else { return }
            self.store.activeWindowID = self.windowID
            // Dia's windowFocus trigger: live folders past their interval refresh.
            LiveFolderManager.shared.refreshStale()
        }
        window.onActiveLookChanged = { [weak self] active in
            guard let self, !self.closing else { return }
            self.sidebar.windowActive = active
            self.queueRefresh()
        }
        window.onMinimizedChanged = { [weak self] in
            guard let self, !self.closing else { return }
            let minimized = self.window.isMinimized
            for page in self.pages.values { page.windowMinimized = minimized }
            for reader in self.readers.values { reader.windowMinimized = minimized }
        }
        window.onMoveEnded = { [weak self] in
            self?.saveFrame()
            // Dragging the title bar made the window under a Peek the active one: the card takes
            // the keyboard back once the move or resize is over.
            _ = self?.handKeyboardToPeek()
        }
        window.onFocus = { [weak self] in
            guard let self, !self.closing, !self.commandBar.isOpen else { return }
            // A redraw the store asked for first, so the keyboard goes to the page now selected
            // (a Peek's Add To Split selects the new pane just before the card goes and the window
            // takes the keyboard back).
            if self.refreshQueued { self.refresh() }
            if self.handKeyboardToPeek() { return }
            self.focusContent()
        }
        makeFloatingSidebar()
        wireSidebarEdge()
        makeCommandBar()
        makeHomePage()
        makeFindBar()
        makeDeveloperBar()
        makeToolbar()
        makePermissionPrompt()
        makeProfileDialog()
        makeImportDialog()
        makeSiteControlCenter()
        toast = ToastView(owner: window) { [weak self] in self?.pageOnScreen() }
        startTabSleeping()
        startAudibleProbe()
        makeTabSwitcher()
        // Chromium closes its pages before their parent window goes (CEF's DoClose order).
        window.shouldClose = { [weak self] in
            guard let self, !self.readyToClose else { return true }
            // Closing the last window quits Cra: "Quit Cra?" or "Downloads in progress" first.
            guard self.closing || self.host?.confirmQuit(closing: self) != false else { return false }
            self.saveFrame()
            guard !self.canFinishClosing else { return true }
            self.beginClosing()
            return false
        }
        window.onClose = { [weak self] in
            guard let self else { return }
            self.stopLaunchShimmer()
            self.sidebar.drag.windowPress?.cancel()
            self.host?.windowDidClose(self)
        }
        store.activeWindowID = windowID
        if newWindow {
            refresh()
            openCommandBar(.newTab)
            return
        }
        if store.selectedTab(window: windowID) == nil && store.visibleTabs(in: store.focusedSpaceID(window: windowID)).isEmpty {
            store.createTab(url: Self.startPage, window: windowID)
        }
        refresh()
        // A space with no tab selected shows no page, and show() hands the keyboard on only when
        // the page changes. The window took the front before onFocus was set (HostWindow shows
        // itself), so the sidebar takes the keys here; else Ctrl+T did nothing until a click.
        if shownPage == nil { focusContent() }
    }

    /// Only WindowList.restore calls this. The transparent owned window never takes focus,
    /// and a resize or minimization ends it immediately.
    func playLaunchShimmer(onboarding: Bool) {
        guard !closing, launchBand == 0, !window.isMinimized,
              LaunchShimmer.plays(launching: true, onboarding: onboarding, enteringFullScreen: window.isFullscreen,
                                  reduceMotion: WinAppearance.reduceMotion, showLaunchAnimation: store.settings.showLaunchAnimation) else { return }
        let size = window.appWindow.clientSize
        let height = Int(size.height)
        guard height > 0, height <= 16384, size.width > 0 else { return }
        let rows = LaunchShimmer.whiteRows(height: height)
        launchBand = rows.withUnsafeBufferPointer { UInt(cra_shimmer_create(hwnd, size.width, size.height, $0.baseAddress)) }
        guard launchBand != 0 else { return }
        let start = ProcessInfo.processInfo.systemUptime
        launchTick = clock.every(1.0 / 60) { [weak self] in
            guard let self, self.launchBand != 0 else { return }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            guard !self.closing, !self.window.isFullscreen, !self.window.isMinimized, elapsed < LaunchShimmer.duration,
                  let slice = LaunchShimmer.slice(height: height, time: elapsed),
                  cra_shimmer_draw(self.launchBand, Int32(slice.source), Int32(slice.top), Int32(slice.count)) != 0 else {
                self.stopLaunchShimmer()
                return
            }
        }
    }

    private func stopLaunchShimmer() {
        launchTick?.cancel()
        launchTick = nil
        guard launchBand != 0 else { return }
        let band = launchBand
        launchBand = 0
        cra_shimmer_destroy(band)
    }

    /// "Cra", or the tab's title before it; a private window says so, as Chrome's do.
    private static func title(_ tab: String?, incognito: Bool) -> String {
        let app = incognito ? "Cra (Incognito)" : "Cra"
        guard let tab, !tab.isEmpty else { return app }
        return "\(tab) - \(app)"
    }

    /// Brings the window to the front (another Cra launch, a link from another app, a Little
    /// Window's page moved in). A redraw the store asked for comes first: taking the front hands
    /// the keyboard to the page on screen, and a stale one taking it would select its tab again
    /// over the one just picked (pageDidReceiveFocus; seen when a Little Window's page moved in).
    func activate() {
        if refreshQueued { refresh() }
        window.activate()
    }

    /// Asks the window to close as its close button does (Ctrl+Shift+W).
    func requestClose() {
        guard !closing, window.shouldClose?() ?? true else { return }
        // After the key's event, as the close button's is: the XAML that delivered the key goes
        // with the window, and tearing it down inside its own handler traps.
        _ = try? dispatcher.tryEnqueue { [weak self] in self?.window?.close() }
    }

    /// Where the window is, for the next launch (windows.json). A minimized or maximized window
    /// keeps the frame it had before.
    func saveFrame() {
        guard !closing, let hwnd = HWND(bitPattern: hwnd), !IsIconic(hwnd), !IsZoomed(hwnd) else { return }
        let frame = window.frame.string
        guard store.window(windowID).id == windowID, store.window(windowID).frame != frame else { return }
        store.updateWindow(windowID) { $0.frame = frame }
    }

    /// The window's frame on screen, for a new window cascaded from it.
    var frame: WindowFrame { window.frame }
    var workArea: WindowFrame? { window.workArea }
    var scale: Double { window.scale }

    /// The tab has a live page in this window.
    func hasPage(_ id: UUID) -> Bool { pages[id] != nil }

    /// Unload Tab (TabUnload; Cra's own, Zen's): the tab's page closes now in every window that holds
    /// it, as tab sleeping closes it, and the tab stays on its page: opened again, it loads that page
    /// (with its saved back and forward list, PageList). A split's panes go together. The open tab
    /// first hands over to the newest tab shown before that is still loaded, else to none (the Mac's
    /// MainWindowController.unloadTab). A page that asks before it closes isn't asked.
    func unloadTab(_ id: UUID) {
        guard store.item(id)?.isTab == true, let host else { return }
        let panes = store.paneTabIDs(for: id)
        let holders = host.browserWindows.filter { w in panes.contains { w.hasPage($0) } }
        guard !holders.isEmpty else { return }
        if let selected = store.selectedTabID(window: windowID), panes.contains(selected) {
            store.selectTab(store.unloadSuccessor(of: id, window: windowID), window: windowID)
        }
        for p in panes {
            for w in holders { w.unloadPage(p) }
        }
    }

    /// Closes tab `id`'s page in this window, as the sleep pass does; its tab loads it again when shown.
    func unloadPage(_ id: UUID) {
        guard let page = pages[id] else { return }
        pages[id] = nil
        hiddenAt[id] = nil
        sleepAskAfter[id] = nil
        page.close()
        queueRefresh()
    }

    /// A Little Window's live page as tab `id`'s (its "Open in <Space>"): moved into this window,
    /// history, scroll position and sign-ins included (BrowserManager.adopt on the Mac). A page in
    /// another profile than the tab's space loads there again (syncPages).
    func adopt(_ page: WebPage, for id: UUID) {
        guard !closing else { return page.close() }
        pages[id]?.close()
        page.delegate = self
        page.userInfo = id
        page.isVisible = false
        page.move(toParent: hwnd, frame: paneFrames[id] ?? contentFrame())
        livePages.insert(ObjectIdentifier(page))
        pages[id] = page
        queueRefresh()
    }

    /// Tab `id`'s live page, let go for another window to adopt (a Blank Window's Move to…):
    /// this window no longer shows it, closes it or waits for it.
    func releasePage(_ id: UUID) -> WebPage? {
        guard !closing, let page = pages.removeValue(forKey: id) else { return nil }
        let key = ObjectIdentifier(page)
        livePages.remove(key)
        pageLists[key] = nil
        pageEntryCounts[key] = nil
        newPages[key] = nil
        if shownPage === page { shownPage = nil }
        return page
    }

    // MARK: Store → window

    /// Draws the sidebar and shows the open tab's page, then waits for the next change to
    /// anything they read (the store is Observable).
    private func refresh() {
        refreshQueued = false
        guard !closing else { return }
        if let origin = siteOrigin,
           !origin.stays(space: store.focusedSpaceID(window: windowID), tab: store.selectedTabID(window: windowID)) {
            hideSiteControlCenter()
        }
        sidebar.picks.sync(dragging: sidebar.drag.dragging)
        withObservationTracking {
            sidebar.build()
            slideIfSwitched(to: store.focusedSpaceID(window: windowID))
            lastDrawnColors = sidebar.palette.colors
            paintSidebarGradient()
            applyPaneColors(store.focusedSpace(window: windowID).theme)
            downloads.apply(sidebar.palette, fill: sidebar.fill)
            if libraryPage != nil {
                library.build(sidebar.palette, dark: sidebar.isDark)
                syncLibraryWidth()
            }
            syncSidebarMode()
            syncSidebarWidth()
            syncSidebarSide()
            placeSidebarEdge()
            syncPages()
            for page in pages.values { page.applyStyles(store.settings) }
            syncReaders()
            syncNowPlaying()
            syncTopBar()
            syncLoadingBarMotion()
            showAddress(shownAddress)
            askAboutContainerTabsSoon()
        } onChange: { [weak self] in
            // Called inside the change, on the main thread: draw once it is done.
            onMain { self?.queueRefresh() }
        }
    }

    private func queueRefresh() {
        guard !refreshQueued else { return }
        refreshQueued = true
        _ = try? dispatcher.tryEnqueue { [weak self] in self?.refresh() }
    }

    private func syncPages() {
        // A page can't change its Chromium profile: one whose tab moved to a space on another
        // profile, or whose space changed profile, closes and loads its address again there
        // (BrowserManager.pruneMissingTabs on the Mac).
        // Hidden and no longer the tab's first: after Remove on a container whose tab was shown, the old page stayed
        // drawn over every tab until a restart and still wrote its tab's history (#243, PC test 18 Dec 2026).
        for (id, page) in pages where store.item(id)?.isTab != true || !inRightProfile(page, tab: id) { retire(page, of: id) }
        // Split view: the selected tab's split decides which panes are on screen. An empty pane
        // (Arc's "Search or Enter URL…") has no page yet.
        let selected = store.selectedTab(window: windowID)
        let panes = selected.map { store.paneTabIDs(for: $0.id) } ?? []
        var shown: [UUID: WebPage] = [:]
        var standIns: [UUID] = []
        for id in panes {
            guard let tab = store.item(id)?.tab, !tab.url.isEmpty else { continue }
            // A tab's page is on screen in one window at a time (PageElsewhere, #1499): the
            // window in use has it, the others show the card.
            switch PageElsewhere.part(in: windowID, windows: elsewhereWindows(for: id), activeWindow: store.activeWindowID) {
            case .standIn:
                standIns.append(id)
                continue
            case .take(let from):
                if let other = host?.browserWindows.first(where: { $0.windowID == from }), let page = other.giveUpPage(id),
                   inRightProfile(page, tab: id) {
                    adopt(page, for: id)
                }
            case .own:
                break
            }
            shown[id] = pages[id] ?? makePage(for: id, url: tab.url)
        }
        elsewhereTabs = standIns
        if panes != paneIDs {
            if SplitPaneSlide.applies(from: paneIDs, to: panes) { startPaneSlide() } else { stopPaneSlide() }
            if paneMove != nil {
                paneMove = nil
                removeSplitDropOverlay()
            }
            paneDrag = nil
        }
        paneIDs = panes
        layoutPanes()
        for (id, page) in pages where shown[id] == nil { page.isVisible = false }
        for page in shown.values {
            page.windowMinimized = window.isMinimized
            page.isVisible = true
        }
        noteHidden(shown: Set(shown.keys))
        if !permissions.isEmpty { askNextPermission() }
        show(selected.flatMap { shown[$0.id] }, tab: selected?.id)
        window.title = Self.title(selected?.displayTitle, incognito: isIncognito)
        placeElsewhereCard()
    }

    /// Each window of this kind's part in tab `id` (PageElsewhere.Window): whether it shows it, from
    /// the store, and whether it holds its live page. Private windows keep their own pages.
    private func elsewhereWindows(for id: UUID) -> [PageElsewhere.Window] {
        let windows = (host?.browserWindows ?? [self]).filter { !$0.closing && $0.isIncognito == isIncognito }
        return windows.map { w in
            let selected = store.selectedTab(window: w.windowID)
            let shows = selected.map { store.paneTabIDs(for: $0.id).contains(id) } ?? false
            return PageElsewhere.Window(id: w.windowID, shows: shows, holdsPage: w.pages[id] != nil)
        }
    }

    /// Tab `id`'s page, given up to the window now in use (PageElsewhere): this window draws
    /// again, with the card where the page was.
    func giveUpPage(_ id: UUID) -> WebPage? {
        guard let page = releasePage(id) else { return nil }
        page.isVisible = false
        queueRefresh()
        return page
    }

    /// The card over the first pane whose page another window has, or none.
    private func placeElsewhereCard() {
        guard let id = elsewhereTabs.first, let window, let host = HWND(bitPattern: hwnd), !IsIconic(host) else {
            elsewhereCard?.hide()
            return
        }
        if elsewhereCard == nil {
            let card = ElsewhereCard(owner: window)
            // Show Here: this becomes the window in use, as a click on it does, and the page comes over.
            card.onShowHere = { [weak self] in
                guard let self, !self.closing else { return }
                if let owner = HWND(bitPattern: self.hwnd) { _ = SetForegroundWindow(owner) }
                self.store.activeWindowID = self.windowID
                self.queueRefresh()
            }
            elsewhereCard = card
        }
        let frame = paneFrames[id] ?? window.contentFrame
        var topLeft = POINT(x: frame.x, y: frame.y)
        _ = ClientToScreen(host, &topLeft)
        elsewhereCard?.show(pane: (topLeft.x, topLeft.y, frame.width, frame.height), scale: window.scale,
                            dark: store.focusedSpace(window: windowID).theme.isDark)
    }

    private func inRightProfile(_ page: WebPage, tab id: UUID) -> Bool {
        page.isIncognito || page.profilePath == store.profilePath(item: id)
    }

    private func retire(_ page: WebPage, of id: UUID) {
        page.isVisible = false
        page.userInfo = nil
        page.close()
        pages[id] = nil
    }

    /// Makes the page of tab `id`, opened behind the page in front, now rather than when the tab is shown, so its title
    /// and favicon fill in (BrowserManager.loadBehind). It stays hidden until then (BackgroundTabLoad).
    func loadBehind(_ id: UUID) {
        // A turn later: a link asks from inside one of Chromium's callbacks.
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            // Its tab moved to a space on another profile since: it loads again there.
            if let page = self.pages[id], !self.inRightProfile(page, tab: id) { self.retire(page, of: id) }
            let item = self.store.item(id)
            guard BackgroundTabLoad.makesPage(for: item, loaded: self.store.hasPage(id)), let url = item?.tab?.url else { return }
            _ = self.makePage(for: id, url: url, behind: true)
            self.queueRefresh()
        }
    }

    private func makePage(for id: UUID, url: String, behind: Bool = false) -> WebPage {
        let frame = paneFrames[id] ?? contentFrame()
        let profile = store.profilePath(item: id)
        let page: WebPage
        // The profile's spare, made ahead, when there is one ready (SparePagesWin); then the next.
        if SparePage.canTake(engine: .chromium, isEasel: false, incognito: isIncognito),
           let spare = SparePagesWin.shared.take(profilePath: profile) {
            spare.adopt(delegate: self, parent: hwnd, frame: frame, url: url)
            page = spare
        } else {
            page = WebPage(parent: hwnd, frame: frame, url: url, incognito: isIncognito, profilePath: profile, canvas: true,
                           behind: behind, delegate: self)
        }
        if !isIncognito { SparePagesWin.shared.refill(profilePath: profile, parent: hwnd, frame: contentFrame(), clock: clock) }
        livePages.insert(ObjectIdentifier(page))
        newPages[ObjectIdentifier(page)] = Date()
        page.userInfo = id
        page.isVisible = false
        if store.item(id)?.tab?.muted == true { page.setAudioMuted(true) }
        pages[id] = page
        // The tab's back and forward list from before (#273): Back and Forward step through it
        // while the page has nothing of its own that way.
        if !isIncognito, let saved = PageListStore.shared.load(id), saved.restores(at: url) {
            pageLists[ObjectIdentifier(page)] = saved
        }
        return page
    }

    // MARK: Back and forward across a relaunch

    /// The list each page started with (PageList, #273), as Back and Forward have stepped it, and
    /// how many entries the page's own list had at its last save.
    private var pageLists: [ObjectIdentifier: PageList] = [:]
    private var pageEntryCounts: [ObjectIdentifier: Int] = [:]

    /// Saves the tab's list once its page has loaded: Chromium's own list on top of the one the
    /// page started with.
    private func savePageList(_ page: WebPage) {
        guard !page.isIncognito, let id = tabID(of: page), pages[id] === page else { return }
        page.sendDevToolsMethod("Page.getNavigationHistory") { [weak self, weak page] json, _ in
            guard let self, let page, let json, let live = PageList.live(history: json) else { return }
            let key = ObjectIdentifier(page)
            self.pageEntryCounts[key] = live.entries.count
            let base = self.pageLists[key] ?? PageList(entries: [], index: 0, savedAt: Date())
            PageListStore.shared.save(base.merged(live: live.entries, liveIndex: live.index, savedAt: Date()), for: id)
            if page === self.shownPage { self.syncToolbar() } else { self.syncPaneBars() }
        }
    }

    /// Back from the saved list: the page is replaced by the one before it. False when there is
    /// none (the page has its own page behind, or the list starts here).
    private func savedBack(_ page: WebPage) -> Bool {
        let key = ObjectIdentifier(page)
        guard let step = pageLists[key]?.back(pageCanGoBack: page.canGoBack) else { return false }
        pageLists[key] = step.list
        page.executeJavaScript(PageList.replaceScript(step.url))
        return true
    }

    private func savedForward(_ page: WebPage) -> Bool {
        let key = ObjectIdentifier(page)
        guard let step = pageLists[key]?.forward(pageCanGoForward: page.canGoForward, pageEntries: pageEntryCounts[key] ?? 1)
        else { return false }
        pageLists[key] = step.list
        page.executeJavaScript(PageList.replaceScript(step.url))
        return true
    }

    private func canGoBackInSaved(_ page: WebPage) -> Bool {
        pageLists[ObjectIdentifier(page)]?.back(pageCanGoBack: page.canGoBack) != nil
    }

    private func canGoForwardInSaved(_ page: WebPage) -> Bool {
        let key = ObjectIdentifier(page)
        return pageLists[key]?.forward(pageCanGoForward: page.canGoForward, pageEntries: pageEntryCounts[key] ?? 1) != nil
    }

    private func goForward() {
        guard let page = shownPage else { return }
        if !savedForward(page) { page.goForward() }
    }

    /// Focuses the selected tab's page (the panes are already on screen, syncPages).
    private func show(_ page: WebPage?, tab id: UUID?) {
        let changed = id != shownTabID
        // A link preview of a page that's no longer on screen goes with it.
        if changed, let shown = linkPreviewTab, shown != id, !paneIDs.contains(shown) {
            linkPreviewTab = nil
            linkPreview?.hideNow()
        }
        if shownPage !== page {
            shownPage = page
            if let page, page.rendererExit != nil { rendererEnded(page) }
            if libraryPage != nil {
                // The Library keeps the keyboard: a space changed under it (Alt+1–9).
                focusContent()
            } else if let page {
                page.setFocused(true)
            } else {
                // Nothing to show (an empty space): keys would stay with the hidden page.
                focusSidebar()
            }
        }
        let left = shownTabID
        shownTabID = id
        // Another tab in front: its bar as it is, without the widening or the flash.
        syncLoadingBar(animated: false)
        guard changed else { return }
        pictureInPictureOnTabChange(from: left, to: id)
        showAddress(page.map { _ in store.item(id ?? UUID())?.tab?.url ?? "" } ?? "")
        // An empty tab (a new pane) waits for an address; on the home page its search does (startHomeSearch).
        if id != nil && page == nil && !homeShown { openCommandBar(.editURL) }
    }

    /// Arc's "Enable Picture in Picture when you leave a video tab" (Settings ▸ Advanced; the Site
    /// Control Center can turn it off for a site): a video playing aloud in the tab left goes out
    /// into Picture in Picture, and back into its page when the tab is shown again
    /// (BrowserManager.leaveTab and returnToTab on the Mac). A tab still in a split pane isn't left.
    private func pictureInPictureOnTabChange(from left: UUID?, to shown: UUID?) {
        if let shown, autoPictureInPicture.remove(shown) != nil { pages[shown]?.exitPictureInPicture() }
        guard let left, left != shown, !paneIDs.contains(left), let page = pages[left],
              store.settings.allowsAutoPictureInPicture(url: page.currentURL) else { return }
        playerAwaitingPip[left] = Date().addingTimeInterval(SidebarPlayerCards.pictureInPictureWait)
        page.requestPictureInPicture(automatic: true) { [weak self, weak page] answer in
            guard let self, let page, self.pages[left] === page else { return }
            if answer != .entered { self.playerAwaitingPip[left] = nil }
            defer { self.syncNowPlaying() }
            guard answer == .entered else { return }
            // Back on the tab before the page answered: its video comes straight back.
            if self.shownTabID == left { page.exitPictureInPicture() } else { self.autoPictureInPicture.insert(left) }
        }
    }

    /// Closes every page, then the window once Chromium is done with them (or after 3 s).
    private func beginClosing() {
        guard !closing else { return }
        closing = true
        SparePagesWin.shared.drop(parent: hwnd)
        commandBar.close()
        hideFindBar()
        hideSiteControlCenter()
        BoostEditorWin.shared.ownerCloses(self)
        for reader in readers.values { reader.close() }
        readers.removeAll()
        portraitPopover?.close()
        captureEditor?.ownerCloses()
        downloadLanding?.close()
        downloads?.stopLanding()
        stopLaunchShimmer()
        loadingBar?.close()
        loadingBar = nil
        linkPreview?.close()
        linkPreview = nil
        elsewhereCard?.close()
        elsewhereCard = nil
        sidebarEdge?.close()
        sidebarEdge = nil
        extensionPopup?.close()
        toast.hide()
        permissionWindow?.hide()
        for request in permissions.all { request.answer(false) }
        permissions = PermissionLine()
        let open = Array(pages.values) + Array(downloadOnlyPages.values)
        pages.removeAll()
        downloadOnlyPages.removeAll()
        shownPage = nil
        paneIDs = []
        paneDrag = nil
        paneMove = nil
        stopPaneSlide()
        removeSplitDropOverlay()
        for page in open { page.close() }
        // A Peek's card is owned by this window: its page closes before the window goes.
        host?.closePeeks(over: self)
        // Popup hosts and pages already on their way out count too (livePages).
        closeTimer = try? dispatcher.createTimer()
        closeTimer?.interval = TimeSpan(duration: 3 * 10_000_000)
        closeTimer?.isRepeating = false
        closeTimer?.tick.addHandler { [weak self] _, _ in self?.finishClosing() }
        try? closeTimer?.start()
        if canFinishClosing { finishClosing() }
    }

    /// No page of this window's and no Peek over it waits for Chromium.
    private var canFinishClosing: Bool { livePages.isEmpty && host?.hasPeek(over: self) != true }

    /// A Peek over this window closed: the window may be waiting for it to go.
    func peekDidClose() {
        if host?.hasPeek(over: self) != true {
            sidebar.peekBadge = nil
            queueRefresh()
        }
        if closing, canFinishClosing { _ = try? dispatcher.tryEnqueue { [weak self] in self?.finishClosing() } }
    }

    private func finishClosing() {
        guard !readyToClose else { return }
        readyToClose = true
        stopToolbarPoll()
        try? closeTimer?.stop()
        closeTimer = nil
        window.close()
    }

    private func tabID(of page: WebPage) -> UUID? { page.userInfo as? UUID }

    // MARK: Layout

    private func makeLayout() -> UIElement {
        sidebarPanel.padding = Thickness(left: 10, top: 10, right: 10, bottom: 10)
        for height in [UI.auto, UI.auto, UI.star] { sidebarPanel.rowDefinitions.append(UI.row(height)) }

        let toolbar = StackPanel()
        toolbar.orientation = .horizontal
        toolbar.spacing = 2
        // Arc's sidebar button: hides the sidebar, or docks a hidden one that is out (Ctrl+S).
        // The press motion keeps a button's padding round its glyph: the usual 8 DIPs a side left a 28 DIP ••• room for two
        // dots (PC test, 22 Dec 2026). The glyphs are centred anyway.
        let noPadding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        sidebarGlyph.glyph = WinGlyph.code("sidebar.left")
        sidebarGlyph.fontSize = 13
        let sidebarButton = UI.button(sidebarGlyph, padding: noPadding) { [weak self] in self?.toggleSidebar() }
        sidebarToggle = sidebarButton
        ArcTip.set(sidebarButton, L10n.tr("Toggle Sidebar"))
        try? AutomationProperties.setName(sidebarButton, L10n.tr("Toggle Sidebar"))
        toolbar.children.append(sidebarButton)
        // A held press lists the tab's pages too, as a right-click does (#416, PressHold).
        let back = UI.button(backGlyph, padding: noPadding) {}
        let forward = UI.button(forwardGlyph, padding: noPadding) {}
        back.click.addHandler { [weak self, weak back] _, _ in
            guard let self else { return }
            let hold: (@MainActor () -> Void)?
            if self.shownPage?.canGoBack == true {
                hold = { [weak self] in if let back { PressHoldButton.show(self?.backMenu, at: back) } }
            } else {
                hold = nil
            }
            PressHoldButton.press({ [weak self] in self?.goBack() }, hold: hold)
        }
        forward.click.addHandler { [weak self, weak forward] _, _ in
            guard let self else { return }
            let hold: (@MainActor () -> Void)?
            if self.shownPage?.canGoForward == true {
                hold = { [weak self] in if let forward { PressHoldButton.show(self?.forwardMenu, at: forward) } }
            } else {
                hold = nil
            }
            PressHoldButton.press({ [weak self] in self?.goForward() }, hold: hold)
        }
        back.contextFlyout = backMenu
        forward.contextFlyout = forwardMenu
        backMenu.opening.addHandler { [weak self] _, _ in self?.openHistoryMenu(.back) }
        forwardMenu.opening.addHandler { [weak self] _, _ in self?.openHistoryMenu(.forward) }
        toolbar.children.append(back)
        toolbar.children.append(forward)
        reloadMenu = makeReloadMenu(page: { [weak self] in self?.shownPage })
        reloadSelector = makeReloadMenu(page: { [weak self] in self?.shownPage }, remembersMode: true)
        // No padding: the press motion keeps a button's padding round its glyph, and the button's usual 8 DIPs a side
        // left a Developer Mode site's 19 DIP ↻ 3 DIPs, a "(" (PC test, 18 Dec 2026). The glyph is centred anyway.
        let duplicate: (Bool) -> Void = { [weak self] select in
            guard let self, let id = self.shownTabID else { return }
            self.duplicateFromReload(id, select: select)
        }
        let reload = UI.button(reloadIcon.root, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
            guard let self, !ReloadMenuController.duplicates(duplicate) else { return }
            self.shownPage?.clickReload(settings: self.store.settings)
        }
        ReloadMenuController.watchMiddleButton(reload, duplicate: duplicate)
        reload.contextFlyout = reloadMenu.menu
        toolbar.children.append(reload)
        let selector = UI.button(selectorGlyph) { [weak self] in
            guard let self, let button = self.headerButtons?.selector else { return }
            // Its menu's top left where the pointer pressed, as Arc's (RefreshMenuChevron, #1733).
            let at = RefreshMenuChevron.menuOrigin(click: self.pointer(in: button), height: button.actualHeight)
            try? self.reloadSelector.menu.showAt(button, WindowsFoundation.Point(x: Float(at.x), y: Float(at.y)))
        }
        ArcTip.set(selector, "Refresh Options")
        try? AutomationProperties.setName(selector, "Refresh Options")
        toolbar.children.append(selector)
        // Arc's narrow header (under 212): ← → and •••, whose menu has Reload and Toggle Sidebar.
        let more = UI.button(moreGlyph, padding: noPadding) { [weak self] in
            guard let self, let more = self.headerButtons?.more else { return }
            try? self.headerMoreMenu.showAt(more)
        }
        ArcTip.set(more, L10n.tr("More options"))
        try? AutomationProperties.setName(more, L10n.tr("More options"))
        headerMoreMenu.opening.addHandler { [weak self] _, _ in self?.buildHeaderMoreMenu() }
        toolbar.children.append(more)
        headerRow = toolbar
        headerButtons = (back, forward, reload, selector, more)
        // Arc's hover fade and press (#1750): the fill shrinks while held, Back and Forward push their arrow.
        let dark: @MainActor () -> Bool = { [weak self] in self?.sidebar.palette.isDark ?? true }
        let pressed: [(Button, SidebarButtonPress.Kind)] = [
            (sidebarButton, .other), (back, .back), (forward, .forward), (reload, .other), (more, .other),
        ]
        pressMotions = pressed.map { SidebarPressMotion($0.0, kind: $0.1, dark: dark) }

        address.fontSize = 13
        address.textTrimming = .characterEllipsis
        address.text = SidebarAddressField.placeholder
        address.verticalAlignment = .center
        // Arc's magnifier before "Search..." while no tab is open (SidebarAddressField, #1400).
        addressGlass.glyph = "\u{E721}"  // Segoe Fluent Icons' Search
        addressGlass.fontSize = SidebarAddressField.glassBox
        addressGlass.width = SidebarAddressField.glassBox
        addressGlass.horizontalAlignment = .left
        addressGlass.verticalAlignment = .center
        addressGlass.isHitTestVisible = false
        let addressContent = Grid()
        addressContent.children.append(addressGlass)
        addressContent.children.append(address)
        // The field's own insets: the glass's middle and the text from its left edge, not the button's padding.
        addressButton = UI.button(addressContent, padding: Thickness(left: 0, top: 5, right: 8, bottom: 5)) { [weak self] in
            // Arc's address panel hanging from the address (#663), not the centred bar.
            self?.openCommandBar(.editURL, fromSidebarAddress: true)
        }
        addressButton.horizontalAlignment = .stretch
        addressButton.horizontalContentAlignment = .stretch

        // Arc's URL pill: the address, then the sliders that open the Site Control Center.
        sliders = UI.button(slidersGlyph.root) { [weak self] in self?.toggleSiteControlCenter() }
        // Arc's tooltip names the popover (#1769).
        ArcTip.set(sliders, L10n.tr("Site Control Center"))
        try? AutomationProperties.setName(sliders, L10n.tr("Site Control Center"))
        let pill = addressPill
        pill.columnDefinitions.append(UI.column(UI.star))
        pill.columnDefinitions.append(UI.column(UI.auto))
        pill.columnDefinitions.append(UI.column(UI.auto))
        pill.margin = Thickness(left: 0, top: 8, right: 0, bottom: 8)
        pill.children.append(addressButton)
        try? Grid.setColumn(addressButton, 0)
        pillPins.orientation = .horizontal
        pill.children.append(pillPins)
        try? Grid.setColumn(pillPins, 1)
        pill.children.append(sliders)
        try? Grid.setColumn(sliders, 2)
        pill.rowDefinitions.append(UI.row(UI.auto))
        pill.rowDefinitions.append(UI.row(UI.auto))
        let line = StackPanel()
        line.orientation = .horizontal
        line.spacing = 5
        translateGlyph.glyph = WinGlyph.code("character.bubble")
        translateGlyph.fontSize = 11
        translateGlyph.verticalAlignment = .center
        line.children.append(translateGlyph)
        translateLabel.fontSize = 11
        translateLabel.verticalAlignment = .center
        line.children.append(translateLabel)
        translateLine = UI.button(line, padding: Thickness(left: 8, top: 1, right: 8, bottom: 3)) { [weak self] in
            guard let self, let id = self.shownPage.flatMap(self.tabID(of:)) else { return }
            self.showTranslate(id, from: self.translateLine)
        }
        translateLine.horizontalAlignment = .left
        translateLine.visibility = .collapsed
        try? AutomationProperties.setName(translateLine, L10n.tr("Translation Options"))
        pill.children.append(translateLine)
        try? Grid.setRow(translateLine, 1)
        try? Grid.setColumnSpan(translateLine, 3)

        sidebarNavigation = [back, forward, reload, selector, more]
        // The grain under everything in the column, from its top left past the padding.
        grainImage.isHitTestVisible = false
        grainImage.stretch = .fill
        grainImage.horizontalAlignment = .left
        grainImage.verticalAlignment = .top
        grainImage.margin = Thickness(left: -10, top: -10, right: 0, bottom: 0)
        grainImage.visibility = .collapsed
        // A three-colour theme's overlay over the gradient (#1581), under the grain, past the padding.
        themeOverlay.isHitTestVisible = false
        themeOverlay.margin = Thickness(left: -10, top: -10, right: -10, bottom: -10)
        themeOverlay.visibility = .collapsed
        sidebarPanel.children.append(themeOverlay)
        try? Grid.setRowSpan(themeOverlay, 3)
        sidebarPanel.children.append(grainImage)
        try? Grid.setRowSpan(grainImage, 3)
        let parts: [FrameworkElement] = [toolbar, pill, sidebar.root]
        for (i, part) in parts.enumerated() {
            sidebarPanel.children.append(part)
            try? Grid.setRow(part, Int32(i))
        }
        sidebarParts = [toolbar, sidebar.root]
        // The Library over all three, from the window's top left (its rail runs to the edge).
        library.root.visibility = .collapsed
        library.root.margin = Thickness(left: -10, top: -10, right: -10, bottom: -10)
        sidebarPanel.children.append(library.root)
        try? Grid.setRowSpan(library.root, 3)

        // ⌃Space's ring takes ↑ ↓ Return Esc first, and typing (SidebarKeyRing, #1387).
        sidebarPanel.previewKeyDown.addHandler { [weak self] _, args in
            guard let self, let args, self.sidebar.keyRing != nil else { return }
            let vk = Int32(truncatingIfNeeded: args.key.rawValue)
            guard let key = SidebarKeyRing.key(virtualKey: vk, control: Self.isDown(0x11), alt: Self.isDown(0x12)) else { return }
            if self.keyRingTakes(key) { args.handled = true }
        }
        sidebarPanel.characterReceived.addHandler { [weak self] _, args in
            guard let self, let args, self.sidebar.keyRing != nil, let key = SidebarKeyRing.key(character: args.character) else { return }
            if self.keyRingTakes(key) { args.handled = true }
        }
        // A click elsewhere (a row, the page) takes the keys from the pill: the ring ends.
        addressButton.lostFocus.addHandler { [weak self] _, _ in
            guard let self, self.sidebar.keyRing != nil else { return }
            self.endKeyRing(focusPage: false)
        }
        // Shortcuts while the sidebar has the keyboard; the page reports its own (handleKey).
        sidebarPanel.keyDown.addHandler { [weak self] _, args in
            guard let self, let args, !args.handled else { return }
            let key = KeyPress(keyCode: Int32(truncatingIfNeeded: args.key.rawValue), control: Self.isDown(0x11),
                               shift: Self.isDown(0x10), alt: Self.isDown(0x12))
            // A field being typed in (a rename, the Library's search) keeps its Esc in full screen.
            let editing = args.originalSource is TextBox
            if self.tabSwitcher?.isOpen == true ? self.switcherKey(key) : self.handleShortcut(key, editingText: editing) { args.handled = true }
        }
        return sidebarPanel
    }

    private static func isDown(_ virtualKey: Int32) -> Bool { GetKeyState(virtualKey) < 0 }

    /// The page area in physical pixels, relative to the window's client area.
    private func contentFrame() -> PixelRect {
        window?.contentFrame ?? PixelRect(x: Int32(tabSidebarWidth), y: 0, width: 800, height: 600)
    }

    // MARK: Address and command bar

    /// The open tab's address for the sidebar's URL field.
    private var shownAddress: String {
        guard let item = store.selectedTab(window: windowID) else { return "" }
        let page = pages[item.id]
        return SidebarAddressField.address(tab: item.tab?.url ?? "", page: page?.currentURL ?? "", canGoBack: page?.canGoBack ?? false)
    }

    /// The sidebar's URL field (SidebarAddressField, #1400): a page's address, or with no tab open
    /// Arc's magnifier and a short "Search..." in medium that fits the narrowest sidebar. The
    /// command bar and the toolbar keep "Search or Enter URL…".
    private func showAddress(_ url: String) {
        let reads = SidebarAddressField.reads(address: url.isEmpty ? "" : SuggestionEngine.humanURL(url), hasPage: !url.isEmpty,
                                              searching: sidebar.keyRing != nil)
        let dark = sidebar.isDark
        address.text = reads.text
        address.fontWeight = UWP.FontWeight(weight: reads.textIsMedium ? 500 : 400)
        address.margin = Thickness(left: reads.textLeading, top: 0, right: 0, bottom: 0)
        addressGlass.visibility = reads.showsGlass ? .visible : .collapsed
        addressGlass.margin = Thickness(left: SidebarAddressField.glassCentre - SidebarAddressField.glassBox / 2, top: 0, right: 0, bottom: 0)
        addressGlass.foreground = sidebar.secondaryTextColor
        // A page's address is dim on a dark space, as Arc's (#1397); "Search..." dimmer still.
        address.foreground = reads.showsGlass ? UI.brush(SidebarTones.addressPlaceholder(dark: dark))
            : SidebarTones.address(dark: dark).map { UI.brush($0) } ?? sidebar.textColor
        slidersGlyph.ink = sidebar.secondaryTextColor
        // A Boost of the user's own on for the site: Arc's filled squircle and its sparks (#1769),
        // near white on a dark space, brighter than the plain glyph.
        slidersGlyph.showBoosted(boostLit(url) ? (dark ? UWP.Color(a: 235, r: 255, g: 255, b: 255) : UWP.Color(a: 191, r: 0, g: 0, b: 0)) : nil)
        syncPillPins()
        syncTranslateLine()
    }

    // MARK: Translation

    /// The language pages are translated to: the first of Windows' languages Google translates to.
    private var translateTarget: String { WebTranslate.target(preferredLanguages: Locale.preferredLanguages) }

    /// The pill's "Translation Available" for the page in front ("Translate" in a narrow sidebar).
    private func syncTranslateLine() {
        guard let translateLine else { return }
        let offers = shownPage.flatMap(tabID(of:)).flatMap { translations[$0] }?.offersTranslation == true
        translateLine.visibility = offers && topBar != .toolbar ? .visible : .collapsed
        translateLabel.text = SidebarHeaderLayout.isNarrow(width: tabSidebarWidth) ? "Translate" : "Translation Available"
        translateLabel.foreground = sidebar.secondaryTextColor
        translateGlyph.foreground = sidebar.secondaryTextColor
    }

    private func syncTranslate() {
        translations = translations.filter { pages[$0.key] != nil }
        syncTranslateLine()
        syncToolbar()
    }

    /// Once a page has loaded, it says its language; a translated page is the proxy's, and keeps
    /// the language its original was in.
    private func detectLanguage(_ page: WebPage, tab id: UUID) {
        let url = page.currentURL
        page.sendDevToolsMethod("Runtime.evaluate", params: WebTranslate.languageParams) { [weak self, weak page] reply, _ in
            guard let self, let page, self.pages[id] === page, page.currentURL == url else { return }
            let said = WebTranslate.language(fromReply: reply)
            let translated = WebTranslate.original(url) != nil
            if !translated, let said { self.translateSource[id] = said }
            let step = self.translateToast.removeValue(forKey: id)
            let state = WebTranslate.state(url: url, pageLanguage: translated ? self.translateSource[id] : said,
                                           target: self.translateTarget, neverSites: TranslatePopover.NeverSites.shared.sites, step: step)
            self.translations[id] = state
            if let toast = state.toast, page === self.shownPage { self.showToast(toast) }
            self.syncTranslate()
        }
    }

    /// Arc's popover under the button that was pressed.
    private func showTranslate(_ id: UUID, from anchor: FrameworkElement?) {
        guard let anchor, let state = translations[id] else { return }
        var actions = TranslatePopover.Actions()
        actions.translate = { [weak self] target in self?.translatePage(id, to: target) }
        actions.showOriginal = { [weak self] in self?.showOriginal(id) }
        actions.neverTranslateSite = { [weak self] in self?.neverTranslateSite(id) }
        translatePopover.show(state, under: anchor, actions: actions)
    }

    /// The page through Google Translate's website, to `target` or the user's language.
    private func translatePage(_ id: UUID, to target: String?) {
        guard let page = pages[id] else { return }
        let url = WebTranslate.original(page.currentURL) ?? page.currentURL
        let source = translateSource[id].flatMap { $0.isEmpty ? nil : $0 } ?? "auto"
        guard let proxied = WebTranslate.proxy(url, to: target ?? translateTarget, from: source) else { return }
        translateToast[id] = .translated
        page.loadURL(proxied)
    }

    /// Arc's Show Original: the page's own address again.
    private func showOriginal(_ id: UUID) {
        guard let page = pages[id], let url = WebTranslate.original(page.currentURL) else { return }
        if let state = translations[id] { showToast(state.revertedToast) }
        page.loadURL(url)
    }

    /// Never Translate This Site: no more offers there, and a translated page goes back.
    private func neverTranslateSite(_ id: UUID) {
        guard let page = pages[id], let site = WebTranslate.site(page.currentURL) else { return }
        TranslatePopover.NeverSites.shared.add(site)
        if WebTranslate.original(page.currentURL) != nil { return showOriginal(id) }
        if let state = translations[id] {
            translations[id] = WebTranslate.state(url: state.url, pageLanguage: translateSource[id], target: translateTarget,
                                                  neverSites: TranslatePopover.NeverSites.shared.sites)
        }
        syncTranslate()
    }

    /// The pill's pinned extensions while the toolbar is hidden (Arc 1.171, GitHub #226): the
    /// page's profile's pins before the sliders, while they leave the address its room
    /// (ToolbarComposition.urlFieldAccessories); more than fit show none there.
    private func syncPillPins(reload: Bool = true) {
        if reload { pillPinsAll = toolbarPins(scale: window?.scale ?? 1) }
        let pins = pillPinsAll
        let fitting = ToolbarComposition.urlFieldAccessories(pinnedExtensions: pins.map(\.id),
                                                             fieldWidth: CGFloat(tabSidebarWidth - 20))
        let shown = pins.filter { fitting.contains(.pinnedExtension($0.id)) }
        guard shown != pillPinsShown else { return }
        pillPinsShown = shown
        pillPins.children.clear()
        pillPinButtons = [:]
        for pin in shown {
            let content: UIElement
            if let icon = pin.icon {
                content = UI.image(icon, size: 16)
            } else {
                let piece = FontIcon()
                piece.glyph = WinGlyph.code("puzzlepiece.extension")
                piece.fontSize = 13
                piece.foreground = sidebar.secondaryTextColor
                content = piece
            }
            let id = pin.id
            // The popup hangs from the pin.
            let b = UI.button(content, padding: Thickness(left: 6, top: 5, right: 6, bottom: 5)) { [weak self] in
                guard let self else { return }
                self.runExtension(id, anchor: self.pillPinButtons[id].map { ($0, false) })
            }
            pillPinButtons[id] = b
            ArcTip.set(b, pin.name)
            try? AutomationProperties.setName(b, pin.name)
            pillPins.children.append(b)
        }
    }

    /// Keys to the page shown, else the sidebar.
    /// The keyboard to the page on screen; while the Library is open, to its search (the window
    /// coming back to the front, a space changing), so Escape and typing reach it.
    private func focusContent() {
        if libraryPage != nil {
            window.focusXAML()
            library.focusSearch()
        } else if let page = shownPage {
            page.setFocused(true)
        } else if homeShown {
            focusHomePage()
        } else {
            focusSidebar()
        }
    }

    /// Keys to the sidebar's XAML, so its shortcuts work with no page to take them. Right after
    /// launch the XAML isn't laid out yet and the focus doesn't take: a window that opened on a
    /// space with no tab selected took no keys, Ctrl+T included, until it was clicked. Then it's
    /// tried again every 50 ms for up to a second, while the window is in front with nothing else
    /// to take the keyboard.
    private func focusSidebar() {
        try? sidebarFocusRetry?.stop()
        sidebarFocusRetry = nil
        window.focusXAML()
        if focusSidebarControl() { return }
        var tries = 0
        let timer = try? dispatcher.createTimer()
        timer?.interval = TimeSpan(duration: 50 * 10_000)
        timer?.isRepeating = true
        timer?.tick.addHandler { [weak self] _, _ in
            guard let self else { return }
            tries += 1
            let inFront = GetForegroundWindow() == HWND(bitPattern: self.hwnd)
            guard tries <= 20, inFront, !self.closing, self.shownPage == nil, self.libraryPage == nil,
                  !self.commandBar.isOpen else {
                try? self.sidebarFocusRetry?.stop()
                self.sidebarFocusRetry = nil
                return
            }
            self.window.focusXAML()
            if self.focusSidebarControl() {
                try? self.sidebarFocusRetry?.stop()
                self.sidebarFocusRetry = nil
            }
        }
        sidebarFocusRetry = timer
        try? timer?.start()
    }

    /// The address pill, or the sidebar button while the toolbar has the address.
    private func focusSidebarControl() -> Bool {
        if addressPill.visibility != .collapsed, (try? addressButton.focus(.programmatic)) == true {
            return true
        }
        return (try? sidebarToggle.focus(.programmatic)) == true
    }

    private func makeCommandBar() {
        commandBar.onCommit = { [weak self] row, typed, mode in
            self?.commandBarCommitted = true
            self?.handleCommit(row, typed: typed, mode: mode)
        }
        commandBar.onOpenInBackground = { [weak self] row, typed in self?.openInBackground(row, typed: typed) ?? false }
        commandBar.onOpenInSplit = { [weak self] row, typed in self?.openInSplit(row, typed: typed) ?? false }
        // The search-suggestions notice: Search Settings… is Settings ▸ Profiles (the engine), "here" Cra's privacy page.
        commandBar.onNoticeSettings = { [weak self] in self?.openSettings(pane: .profiles) }
        commandBar.onNoticeLearnMore = { [weak self] in
            guard let self else { return }
            self.store.createTab(url: SearchSuggestionsNotice.privacyPage, window: self.windowID)
        }
        commandBar.onResize = { [weak self] height in
            self?.commandBarHeight = height
            self?.placeCommandBar()
        }
        // Ctrl+Tab, Ctrl+1, Ctrl+Y and the rest work with the bar open, and close it when they move the tab (#1428).
        commandBar.onKey = { [weak self] key in self?.handleShortcut(key, editingText: true) ?? false }
        // Arc's "Extension: <name>" rows (#1580): the extensions of the page's profile.
        engine.extensionCommands = { [weak self] in self?.extensionCommandItems ?? [] }
        commandBar.onClose = { [weak self] in
            guard let self else { return }
            self.commandWindow?.hide()
            // The developer bar's suggestions: a pick loads, Escape puts the address back, a click
            // away keeps what was typed on the bar (DeveloperAddressEdit, #1736).
            if self.commandBarOverDeveloperBar {
                self.commandBarOverDeveloperBar = false
                let ending: DeveloperAddressEdit.Ending = self.commandBarCommitted ? .commit : self.commandBarDeactivated ? .blur : .cancel
                self.developerBar.developerPanelClosed(ending, text: self.commandBar.query)
            }
            self.commandBarCommitted = false
            if self.homeBarClosed(escaped: self.commandBar.closedByEscape, typed: self.commandBar.query) { return }
            // Back to the page, unless another window took the front. Hiding the bar doesn't
            // always hand the front back to this window by itself.
            guard !self.commandBarDeactivated else { return }
            if let window = HWND(bitPattern: self.hwnd) { _ = SetForegroundWindow(window) }
            self.focusContent()
        }
        do {
            commandWindow = try FloatingWindow(owner: window, content: commandBar.root)
            commandWindow?.onDeactivate = { [weak self] in
                guard let self, self.commandBar.isOpen else { return }
                self.commandBarDeactivated = true
                self.commandBar.close()
            }
        } catch {
            print("The command bar's window could not be made: \(error)")
        }
    }

    /// How many times something asked for the bar, so a command can tell it opened the bar itself (#1428): the bar
    /// opens a turn later, after perform has returned.
    private var commandBarOpenings = 0
    /// The extension whose popup was open as the bar came up and took its focus (`shownExtensionPopup`, read then):
    /// running it from its "Extension: <name>" row closes it (#1654).
    private var popupUnderCommandBar: (id: String, profile: String?)?

    /// Ctrl+T (`newTab`) or Ctrl+L (`editURL`): the bar over the page, as MainWindowController opens it.
    /// After the event that asks for it: its window taking the front inside a click handler (a
    /// press-mode button) or a page's key callback would take the rest of that input with it.
    /// With New tab opens ▸ Web Page a new tab loads that page and no bar comes (#2008, the Mac's openCommandBar).
    func openCommandBar(_ mode: CommandBarMode, fromSidebarAddress: Bool = false) {
        if mode == .newTab, !fromSidebarAddress, !homeSearchFromPage,
           HomePage.newTab(opens: store.settings.newTabOpens, homeShown: homeShown, forGroup: pendingBarGroup != nil,
                           standalone: isStandalone) == .pageTab {
            openWebPageTab()
            return
        }
        commandBarOpenings += 1
        _ = try? dispatcher.tryEnqueue { [weak self] in self?.presentCommandBar(mode, fromSidebarAddress: fromSidebarAddress) }
    }

    /// Arc's ⌥⌘G (gptMessage, #828), Ctrl+Alt+G here: the Ctrl+T bar scoped to ChatGPT, or the plain bar with
    /// Settings' ChatGPT in the Command Bar off (the Mac's MainWindowController.newChatGPTMessage). The bar opens a
    /// turn later, so the scope follows it on the same queue.
    func newChatGPTMessage() {
        // The bar itself, also with New tab opens ▸ Web Page: the message is typed in it.
        openCommandBar(.newTab, query: nil)
        guard ChatGPTCommandBar.newMessage(enabled: store.settings.chatGPTInCommandBar) == .scopedToChatGPT else { return }
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing, self.commandBar.isOpen else { return }
            self.commandBar.openScoped(to: ChatGPTCommandBar.site)
        }
    }

    /// New tab opens ▸ Web Page: a new tab, selected, loading the page set in Settings (CraCore NewTabPage).
    private func openWebPageTab() {
        if commandBar.isOpen { commandBar.close() }
        store.createTab(url: NewTabPage.address(typed: store.settings.newTabPageAddress), window: windowID)
        refresh()
    }

    /// A link from another app soon after starting on a new tab: its tab is what the window
    /// shows, so the bar waiting for a new tab goes (the Mac's openExternalURL).
    func closeNewTabBar() {
        if commandBar.isOpen, store.selectedTab(window: windowID) == nil { commandBar.close() }
    }

    /// cra://commandbar: the bar, with `query` typed into it. With the bar already open a new
    /// query is the next keystroke, not a new session (AppDelegate.handleInternalURL).
    func openCommandBar(_ mode: CommandBarMode, query: String?) {
        commandBarOpenings += 1
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            if !(self.commandBar.isOpen && query != nil) { self.presentCommandBar(mode) }
            if let query { self.commandBar.setQuery(query) }
        }
    }

    /// cra://dismiss: whatever transient UI is up closes (MainWindowController.dismissTransientUI).
    func dismissTransientUI() {
        guard !closing else { return }
        commandBar.close()
        hideFindBar()
        hideSiteControlCenter()
    }

    /// New Tab in Group's group, until the bar opens for it, and while that bar is up.
    private var pendingBarGroup: UUID?
    private var commandBarGroup: UUID?

    /// Arc's developer bar (#1736): its first edit opens the suggestions over the bar, as wide as
    /// it, with what was typed and the caret where it was; Return loads in the tab.
    private func openDeveloperSuggestions(_ text: String, caret: Int) {
        commandBarOpenings += 1
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing, self.topBar == .developer else {
                self?.developerBar.developerPanelClosed(.cancel, text: text)
                return
            }
            self.presentCommandBar(.editURL, overDeveloperBar: true)
            guard self.commandBar.isOpen else { return self.developerBar.developerPanelClosed(.cancel, text: text) }
            self.commandBar.setQuery(text, caret: caret)
        }
    }

    /// The developer bar's top left on screen, and its width in DIPs.
    private func developerBarOnScreen() -> (x: Int32, y: Int32, width: Double)? {
        guard let window, let host = HWND(bitPattern: hwnd), developerBar.root.visibility == .visible, developerBar.root.actualWidth > 0,
              let transform = try? developerBar.root.transformToVisual(nil),
              let origin = try? transform.transformPoint(WindowsFoundation.Point(x: 0, y: 0)) else { return nil }
        var corner = POINT(x: Int32((Double(origin.x) * window.scale).rounded()) + window.contentFrame.x,
                           y: Int32((Double(origin.y) * window.scale).rounded()))
        _ = ClientToScreen(host, &corner)
        return (corner.x, corner.y, developerBar.root.actualWidth)
    }

    private func presentCommandBar(_ mode: CommandBarMode, fromSidebarAddress: Bool = false, overDeveloperBar: Bool = false) {
        guard !closing, let commandWindow else { return }
        // Another bar over the developer bar's suggestions: its edit goes.
        if commandBarOverDeveloperBar, commandBar.isOpen { developerBar.developerPanelClosed(.cancel, text: commandBar.query) }
        commandBarOverDeveloperBar = overDeveloperBar && developerBarOnScreen() != nil
        commandBarCommitted = false
        // An empty pane gets Arc's "Search or Enter URL…" bar; the result fills the pane.
        let fillingEmptyPane = store.selectedTab(window: windowID)?.isEmptyTab == true
        let prefill = mode == .editURL && !fillingEmptyPane ? store.selectedTab(window: windowID)?.tab?.url : nil
        let effective: CommandBarMode = mode == .editURL && (store.selectedTab(window: windowID) == nil || fillingEmptyPane) ? .newTab : mode
        commandBarDeactivated = false
        popupUnderCommandBar = shownExtensionPopup
        commandBarGroup = effective == .newTab && !fillingEmptyPane ? pendingBarGroup : nil
        pendingBarGroup = nil
        // From the sidebar's address, Arc's panel over the top of the sidebar, as wide as the address
        // (#663, SidebarAddressPanel); the centred bar when the address isn't on screen.
        let anchor = fromSidebarAddress && !commandBarOverDeveloperBar ? addressOnScreen() : nil
        commandBar.compact = anchor != nil || commandBarOverDeveloperBar
        // On the home page the bar opens on its box (CraCore HomePage), except from the sidebar's address and a group's
        // New Tab: Arc's bar over the page then.
        let arcBarOverPage = effective == .newTab && !homeSearchFromPage
            && HomePage.newTab(opens: store.settings.newTabOpens, homeShown: homeShown, forGroup: commandBarGroup != nil,
                               standalone: isStandalone) == .bar
        commandBarOnHome = homeShown && anchor == nil && !commandBarOverDeveloperBar && !arcBarOverPage && homeBoxOnScreen() != nil
        if commandBarOnHome { homeSearchWaits = false }
        commandBar.quietUntilTyped = commandBarOnHome
        if commandBarOverDeveloperBar, let bar = developerBarOnScreen() {
            commandBarPanelWidth = bar.width
        } else if let anchor, let window {
            let shown = prefill ?? ""
            let available = Double(window.appWindow.position.x + window.appWindow.size.width - anchor.x) / window.scale
            commandBarPanelWidth = CommandBarView.addressPanelWidth(for: shown, available: available)
        }
        commandBar.open(mode: effective, prefill: commandBarOverDeveloperBar ? nil : prefill, theme: store.focusedSpace(window: windowID).theme)
        placeCommandBar()
        commandWindow.show { [weak self] in self?.commandBar.focusField() }
    }

    /// Centred across the window, its top where Arc's is (CraCore CommandBarPlacement, #2006), so rows coming and
    /// going don't move what you type into (MainWindowController.positionCommandPanel).
    private func placeCommandBar() {
        guard let commandWindow, commandBar.isOpen, let window else { return }
        let scale = window.scale
        if commandBar.compact, commandBarOverDeveloperBar, let bar = developerBarOnScreen() {
            // Across the page's card from the bar's top, as Arc's panel (DeveloperBarPanel, #1736).
            commandWindow.place(origin: PointInt32(x: bar.x, y: bar.y),
                                size: SizeInt32(width: Int32((commandBarPanelWidth * scale).rounded()),
                                                height: Int32((commandBarHeight * scale).rounded())))
            return
        }
        if commandBarOnHome, let box = homeBoxOnScreen() {
            // Its field on the home page's box; the rows hang below it, over the row of sites.
            commandWindow.place(origin: PointInt32(x: box.x, y: box.y),
                                size: SizeInt32(width: box.width, height: Int32((commandBarHeight * scale).rounded())))
            return
        }
        if commandBar.compact, let anchor = addressOnScreen() {
            // Its top left on the address field's, where the field is now; the rows hang below (#663).
            commandWindow.place(origin: PointInt32(x: anchor.x, y: anchor.y),
                                size: SizeInt32(width: Int32((commandBarPanelWidth * scale).rounded()),
                                                height: Int32((commandBarHeight * scale).rounded())))
            return
        }
        let position = window.appWindow.position, size = window.appWindow.size
        let width = min(CommandBarView.width, Double(size.width) / scale - 80) * scale
        let top = Double(position.y) + Double(size.height) / 2 - CommandBarPlacement.topAboveMiddle * scale
        let left = Double(position.x) + (Double(size.width) - width) / 2
        commandWindow.place(origin: PointInt32(x: Int32(left.rounded()), y: Int32(top.rounded())),
                            size: SizeInt32(width: Int32(width.rounded()), height: Int32((commandBarHeight * scale).rounded())))
    }

    private var shownForLibraryPick: CommandBarClosing.Shown {
        .init(space: store.focusedSpaceID(window: windowID), tab: store.selectedTabID(window: windowID))
    }

    private func closeLibraryAfterPick(_ before: CommandBarClosing.Shown, picked: UUID? = nil) {
        guard libraryPage != nil, LibraryCommandBarPick.closesLibrary(shownBefore: before, now: shownForLibraryPick, picked: picked) else { return }
        closeLibrary()
    }

    /// What Return in the bar does (MainWindowController.handleCommit).
    private func handleCommit(_ s: Suggestion?, typed: String, mode: CommandBarMode) {
        let before = libraryPage == nil ? nil : shownForLibraryPick
        var picked: UUID?
        defer { if let before { closeLibraryAfterPick(before, picked: picked) } }
        let query = commandBar.query
        /// `address`: an address the person entered (typed, or a history row), which counts for typed
        /// completion (#667) in the profile of the space it opens in (TypedDestination, #864).
        func open(_ url: String, address: Bool = false) {
            store.recordQuerySelection(query: query, url: url)
            let focused = store.focusedSpaceID(window: windowID)
            let selected = store.selectedTabID(window: windowID)
            let fillsEmptyPane = store.selectedTab(window: windowID)?.isEmptyTab == true
            // Air Traffic Control routes a typed URL too (upstream #421): the tab opens in the route's
            // space and the window goes there, as in Arc.
            let route = isStandalone ? nil : store.settings.space(forTypedURL: url).flatMap { id in
                store.orderedSpaces.contains(where: { $0.id == id }) ? id : nil
            }
            // A group's New Tab in Group asked for a tab at the group's end, while the group is still there.
            let group = mode == .newTab ? commandBarGroup.flatMap { store.item($0)?.isFolder == true ? $0 : nil } : nil
            let destination = TypedDestination.of(loadsInSelectedTab: (mode == .editURL || fillsEmptyPane) && selected != nil,
                                                  route: route, focused: focused, group: group)
            let target = destination.space(focused: focused)
            if address { store.recordTyped(url: url, profile: store.profileID(space: target)) }
            if mode == .newTab, destination != .selectedTab,
               let existing = store.reusableTab(for: url, in: target, fresh: true, window: windowID) {
                picked = existing
                store.selectTab(existing, in: target, window: windowID)
                return
            }
            switch destination {
            case .selectedTab:
                if fillsEmptyPane { picked = selected }
                // An address typed for the tab stays in it and its space (#868).
                if let selected { redirectStates[selected] = nil }
                loadInSelectedTab(url)
            // A tab from nothing opens in the space's default container (Discussion #1749).
            case .routed(let space): store.createTab(url: url, in: space, window: windowID, fresh: true)
            case .newTab:
                let tab = store.createTab(url: url, window: windowID, fresh: true)
                beginRedirectRouting(for: tab.id, space: focused)
            case .group(let id):
                let tab = store.createTab(url: url, in: store.spaceID(ofItem: id), parent: id, index: store.item(id)?.children.count,
                                          window: windowID)
                beginRedirectRouting(for: tab.id, space: focused)
            }
        }
        guard let s else {
            if typed.isEmpty { return }
            let address = SuggestionEngine.looksLikeURL(typed)
            open(address ? SuggestionEngine.urlFromInput(typed) : engine.searchURL(typed), address: address)
            return
        }
        switch s.kind {
        case .switchToTab(let id):
            store.recordQuerySelection(query: query, url: s.url ?? "")
            picked = id
            store.selectTab(id, window: windowID)
            if libraryPage != nil { store.revealInSidebar(store.splitContaining(id)?.id ?? id, window: windowID) }
        case .archived(let id):
            if let tab = store.restoreArchived(id, select: false) {
                picked = tab.id
                store.selectTab(tab.id, window: windowID)
            }
        case .navigate:
            open(typed == query ? (s.url ?? SuggestionEngine.urlFromInput(typed)) : SuggestionEngine.urlFromInput(typed), address: true)
        case .search:
            open(s.url ?? engine.searchURL(typed))
        case .history, .topDomain:
            open(s.url ?? "", address: true)
        case .command(let id):
            // Arc's "Extension: <name>" (#1580): its action, at the window's top left as its shortcut runs it.
            if let ext = ExtensionCommand.extensionID(commandID: id) {
                store.recordCommandUse(id)
                runExtension(ext, withoutButton: true, shownBefore: popupUnderCommandBar)
            } else {
                perform(id)
            }
        case .switchSpace(let id):
            store.focusSpace(id, window: windowID)
        case .moveToSpace(let id):
            if let t = store.selectedTabID(window: windowID) { moveAndFollow(t, to: id) }
        case .moveToFolder(let id):
            if let t = store.selectedTabID(window: windowID), let space = store.spaceID(ofItem: id) {
                moveAndFollow(t, to: space, folder: id)
            }
        case .revealFolder(let id):
            guard store.spaceID(ofItem: id) == store.focusedSpaceID(window: windowID) else { return }
            closeLibrary()
            store.revealInSidebar(id, window: windowID)
            store.setExpanded(id, true, window: windowID)
            if !store.window(windowID).sidebarVisible { toggleSidebar() }
        }
    }

    /// Ctrl+Return in the bar (Arc's ⌘Return): the row's page in a new background tab, the bar
    /// staying open; an open tab's row opens its address again rather than switching.
    private func openInBackground(_ s: Suggestion?, typed: String) -> Bool {
        let query = commandBar.query, engine: SuggestionEngine = engine
        guard let url = CommandBarRowPage.url(row: s, typed: typed, query: query, searchURL: { engine.searchURL($0) })
        else { return false }
        store.recordQuerySelection(query: query, url: url)
        let space = store.focusedSpaceID(window: windowID)
        if let existing = store.reusableTab(for: url, in: space, fresh: true, window: windowID) {
            store.selectTab(existing, in: space, window: windowID)
            return true
        }
        let tab = store.createTab(url: url, select: false, window: windowID, fresh: true)
        store.markUnread(tab.id, false)  // Arc saves these read, unlike a link opened in the background
        loadBehind(tab.id)
        return true
    }

    /// Alt+Return in the bar (Arc's ⌥Return): the row opens as a split pane beside the current tab,
    /// an open tab of this space joining the split (`SidebarStore.openInSplit`, the Mac's too).
    /// False takes it as Return.
    private func openInSplit(_ s: Suggestion?, typed: String) -> Bool {
        let engine: SuggestionEngine = engine
        switch store.openInSplit(s, typed: typed, query: commandBar.query, current: store.selectedTabID(window: windowID),
                                 window: windowID, searchURL: { engine.searchURL($0) }) {
        case .asReturn: return false
        case .full: showToast(L10n.tr("Cannot Add New Pane"))
        case .joined: break
        case .addedPane: refresh()
        }
        return true
    }

    /// `url` in the selected tab (cra://navigate, and the command bar's Edit URL).
    func loadInSelectedTab(_ url: String) {
        guard let id = store.selectedTabID(window: windowID) else { return }
        if let page = pages[id] {
            page.loadURL(url)
            page.setFocused(true)
        } else {
            // An empty tab: its first page.
            store.updateTab(id, url: url)
        }
    }

    /// An action by its id (KeyBindingDefaults.windows): a command row or a shortcut. False
    /// for an id the Windows app doesn't perform yet.
    @discardableResult
    func perform(_ id: String) -> Bool {
        if PinnedTabShortcut.tabID(for: id) != nil {
            guard WinKeyBindings.shared.action(id) != nil,
                  let tab = PinnedTabShortcut.destination(id, in: store, window: windowID) else { return false }
            if commandBar.isOpen { commandBar.close() }
            closeLibrary()
            store.selectTab(tab, window: windowID)
            return true
        }
        // A shortcut that moves the window to another tab closes the command bar over it, as Arc's does when the
        // focus moves (#1428): Ctrl+Y, Ctrl+1, Ctrl+Tab. One that works in the bar keeps it, and so do a space
        // switch, which the bar follows (#721), and a command that opens the bar itself (CommandBarShortcut).
        // Ctrl+Tab's switcher reads the release of Ctrl in this window: the bar gives the keys back first (PC test,
        // 13 Dec 2026: Ctrl+Tab did nothing with the bar open), as Arc's bar goes when the switcher comes.
        if commandBar.isOpen, id.hasPrefix("recentTab") { commandBar.close() }
        let barOpen = commandBar.isOpen, tabBefore = store.selectedTabID(window: windowID)
        let spaceBefore = store.focusedSpaceID(window: windowID), openingsBefore = commandBarOpenings
        let done = performAction(id)
        if CommandBarShortcut.closesBar(openBefore: barOpen, openAfter: commandBar.isOpen,
                                        tabBefore: tabBefore, tabAfter: store.selectedTabID(window: windowID),
                                        spaceChanged: store.focusedSpaceID(window: windowID) != spaceBefore,
                                        openedBar: commandBarOpenings != openingsBefore) {
            commandBar.close()
        }
        return done
    }

    private func performAction(_ id: String) -> Bool {
        // A Blank Window has no space list, pinned section or favorites to act on (Arc).
        guard BlankWindowChrome.runs(id, blank: isBlank) else { return true }
        switch id {
        case "find": showFindBarForCommand()
        case "findNext": findNext(forward: true)
        case "findPrevious": findNext(forward: false)
        case "useSelectionForFind": useSelectionForFind()
        case "jumpToSelection": shownPage?.jumpToSelection()
        case "readerMode": toggleReader()
        case "savePageAs":
            if let page = shownPage {
                page.savePageAs(owner: hwnd, title: store.selectedTab(window: windowID)?.displayTitle ?? "") { [weak self] in self?.showToast($0) }
            }
        case "settings": openSettings()
        case "essentialShortcuts": showEssentialShortcuts()
        // Chrome's own Task Manager and Cast dialogs, on the page in front (the Mac's runChromeCommand).
        case "taskManager": if shownPage?.runChromeCommand("IDC_TASK_MANAGER") != true { showToast(L10n.tr("Open a Page First")) }
        case "cast": if shownPage?.runChromeCommand("IDC_ROUTE_MEDIA") != true { showToast(L10n.tr("Nothing to Cast")) }
        // Arc's Open Extensions (⌘E on the Mac): the Site Control Center, its extension tiles.
        case "openExtensions": toggleSiteControlCenter()
        case "manageExtensions": store.createTab(url: SiteControlCenter.manageExtensionsURL, window: windowID)
        // The Mac's Open Passwords (#905): Chrome's password manager for the space's profile,
        // searched for the site on screen; from a private window, the whole list in a normal one.
        case "openPasswords":
            let page = PasswordManagerPage.address(forPage: store.selectedTab(window: windowID)?.tab?.url, incognito: isIncognito)
            let profile = isIncognito ? "Default" : store.profileDirectoryName(space: store.focusedSpaceID(window: windowID))
            host?.openExtensionPage(page, profile: profile, from: self, singleton: true)
        case "setDefaultBrowser": DefaultBrowser.makeDefault()
        // Arc's Share Arc: the "Share Arc with a friend" sheet (the Mac's ShareCraSheet).
        case "shareCra": showShareCra()
        // Cra ▸ Check for Updates… (the Mac's SoftwareUpdater): looks now and answers either way.
        case "checkForUpdates": WinUpdater.shared.check(userAsked: true)
        case "importData": if !isIncognito { showImportDialog() }
        // Chrome's Delete browsing data dialog; what it deletes from history leaves the command bar.
        case "clearBrowsingData": if !isIncognito { store.createTab(url: BrowsingDataClear.pageURL, window: windowID) }
        case "newWindow": host?.openNewWindow(incognito: false)
        case "newIncognitoWindow": host?.openNewWindow(incognito: true)
        case "newBlankWindow": host?.openBlankWindow()
        case "newLittleWindow": host?.newLittleWindow()
        case "closeLittleWindows": host?.closeLittleWindows()
        case "closeWindow": requestClose()
        case "changeProfile": if !isIncognito { showChangeProfile(forSpace: store.focusedSpaceID(window: windowID)) }
        case "newProfile": if !isIncognito { showNewProfile(ticked: []) }
        case "rebuildArcProfiles": if !isIncognito { rebuildArcProfiles() }
        case "share":
            if let tab = store.selectedTab(window: windowID), let url = tab.tab?.url, !url.isEmpty {
                share(url: url, title: tab.displayTitle)
            }
        case "newTab":
            // A second Ctrl+T closes the Ctrl+T bar, as Arc's does (#2010).
            if CommandBarShortcut.newTabClosesBar(openMode: commandBar.isOpen ? commandBar.mode : nil,
                                                  overPage: !commandBarOnHome && !commandBar.compact) {
                commandBar.close()
            } else {
                beginNewTab()
            }
        case "editURL": openCommandBar(.editURL)
        case ChatGPTCommandBar.actionID: newChatGPTMessage()
        case "reopenClosedTab": reopenClosedTab()
        case "openLibrary": toggleLibrary()
        case "toggleSidebar": toggleSidebar()
        case "viewArchive": showLibrary(.archive)
        // Ctrl+J is a show/hide toggle like Open Library, as in Arc (LibraryShortcut, #649); the
        // other pages' commands only show their page.
        case "viewDownloads": toggleLibrary(.downloads)
        case "newEasel": openEasel(nil)
        case "viewEasels": showLibrary(.easels)
        case "newBoost": openBoostEditor()
        case "viewBoosts": if !isIncognito { showLibrary(.boosts) }
        case "manageSpaces": if !isIncognito { showLibrary(.spaces) }
        // Edit Space…: Arc's theme editor beside the sidebar (Windows has no Edit Space sheet yet).
        case "editSpace": if !isIncognito { sidebar.showStyleEditor(space: store.focusedSpaceID(window: windowID)) }
        case "deleteSpace": if !isIncognito { confirmDeleteSpace(store.focusedSpaceID(window: windowID)) }
        case "closeTab": closeCurrentTab()
        case "closeGroup":
            if let tab = store.selectedTabID(window: windowID), let group = store.groupToClose(with: tab) {
                store.deleteFolder(group, closing: true)
            }
        case OpenTabInLittleWindow.action:
            guard let tab = store.selectedTabID(window: windowID), let url = store.item(tab)?.tab?.url,
                  OpenTabInLittleWindow.opens(tabHasPage: !url.isEmpty, littleWindowInFront: false) else { return true }
            host?.openLinkInLittleWindow(url, space: isIncognito ? nil : store.spaceID(ofItem: tab, window: windowID),
                                         fromTab: isIncognito ? nil : tab)
        case "reload": reload(ignoringCache: false)
        case "stop": shownPage?.stopLoading()
        case "toggleToolbar": store.settings.showToolbar.toggle()
        case "hardReload": reload(ignoringCache: true)
        case "pinTab":
            // With other tabs picked along with the open one, they all go (#1018).
            if let t = store.selectedTabID(window: windowID) {
                let picks = sidebar.picks.group(for: t)
                if picks.count > 1 { store.togglePinned(picks, following: t) } else { store.togglePinned(t) }
            }
        case "renameTab": renameSelectedTab()
        case "duplicateTab": if let t = store.selectedTabID(window: windowID), store.item(t)?.isTab == true { _ = store.duplicateTab(t) }
        case "muteTab": if let t = store.selectedTabID(window: windowID), store.item(t)?.isTab == true { toggleMute(t) }
        case "unloadTab": if let t = store.selectedTabID(window: windowID) { unloadTab(t) }
        case "pictureInPicture": shownPage?.togglePictureInPicture()
        case "pauseAllMedia": host?.pauseAllMedia { [weak self] text, action in self?.showToast(text, action: action) }
        case "resetTab": if let t = store.selectedTabID(window: windowID) { resetPinnedTab(t) }
        case "newFolder": sidebar.newFolder()
        case "newSpace": if !isIncognito { sidebar.newSpace() }
        case "clearToday": store.clearToday(store.focusedSpaceID(window: windowID), playing: sidebar.audibleTabIDs)
        case "showArchive": showLibrary(.archive)
        case "clearArchive": confirmClearArchive()
        case "revealData": Shell.open(WinPaths.native(WinPaths.supportDir))
        case "copyAppInfo":
            let engine = EngineVersion.label(chromium: String(cString: cra_cef_chromium_version()), cef: String(cString: cra_cef_version()))
            if WinShell.copy(CraInfo.text(app: CraInfo.appLine(version: WinShell.appVersion), engine: engine, system: WinVersion.line)) {
                showToast("Copied Cra Info")
            }
        // Chromium's page edits the profile of the space it opens in, so not a private window's.
        case "languageSettings": if !isIncognito { store.createTab(url: BrowserLanguages.settingsPage, window: windowID) }
        case "appearanceAutomatic", "appearanceLight", "appearanceDark":
            if let appearance = WebsiteAppearance(commandID: id) {
                // Before the setting: every window redraws on its change, ahead of the app's own follower (CraApp), and
                // drew the sidebar in the old colours (PC test, 22 Dec 2026).
                WinAppearance.forcedDark = appearance.forcesDark
                store.settings.websiteAppearance = appearance
            }
        case "resetSpaceTabs": resetAllPinnedTabs()
        case "favoriteTab": if let t = store.selectedTabID(window: windowID), !store.isFavorite(t) { store.addToFavorites(t) }
        case "recentTab": cycleRecentTabs(1)
        case "recentTabBackward": cycleRecentTabs(-1)
        case "recentTabAllSpaces": cycleRecentTabs(1, allSpaces: true)
        case "recentTabAllSpacesBackward": cycleRecentTabs(-1, allSpaces: true)
        case "nextTab": cycleTab(1)
        case "previousTab": cycleTab(-1)
        case "nextSpace": stepSpace(1)
        case "previousSpace": stepSpace(-1)
        case "copyURL": copyURL(markdown: false)
        case "copyURLMarkdown": copyURL(markdown: true)
        case "copyURLQuote": copyURLAsQuote()
        case "pasteAndGo": pasteAndGo()
        case "stayOnTop": window.staysOnTop.toggle()
        case "capturePage": capture(fullPage: false)
        case "capturePortrait": capturePortrait()
        case "captureFullPage": capture(fullPage: true)
        case "clearCache": shownPage?.clearSiteDataAndReload(cookies: false)
        case "clearCookies": shownPage?.clearSiteDataAndReload(cookies: true)
        case "clearSiteData": shownPage?.clearSiteDataAndReload(.siteData)
        case "devTools": shownPage?.runDevTools(.toggle)
        case "jsConsole": shownPage?.runDevTools(.console)
        case "inspectElement": shownPage?.runDevTools(.inspect)
        case "networkPanel": shownPage?.runDevTools(.network)
        case "toggleDeveloperMode": toggleDeveloperMode()
        case "goBack": goBack()
        case "goForward": goForward()
        // The Mac's steps (MainWindowController.zoom(by:)): half a Chromium zoom level, which
        // Chromium keeps for the site.
        case "zoomIn": if let page = shownPage { page.zoomLevel += 0.5 }
        case "zoomOut": if let page = shownPage { page.zoomLevel -= 0.5 }
        case "resetZoom": shownPage?.zoomLevel = 0
        case "print": shownPage?.printPage()
        case "viewSource": shownPage?.viewSource()
        case "addSplitView": addSplitPane()
        // The command bar's Replace Pin with Current Page (#1537), listed only while the tab in front has left its
        // pinned page: that page becomes its pinned one, as the sidebar menu's Replace Pinned URL with Current.
        case "quickActions": showQuickActions()
        case "editAdBlockFilters":
            openSettings(pane: .privacy)
            Self.settingsWindow?.showFilters()
        case "toggleDarkWebsites": store.settings.darkenWebsites.toggle()
        // Stock CEF has only the light list: the site kept light, or dark again, while Dark websites is on.
        case "toggleDarkWebsiteForSite":
            if !store.settings.toggleDarkWebsiteWithoutAdaptive(url: store.selectedTab(window: windowID)?.tab?.url) {
                showDarkWebsiteForSiteMiss()
            }
        case ReplacePinCommand.id: if let t = store.selectedTabID(window: windowID) { store.setPinnedHomeToCurrent(t) }
        case "addRightSplit": addSplitPane(on: .right)
        case "addBottomSplit": addSplitPane(on: .bottom)
        case "focusPaneLeft", "focusPaneRight", "focusPaneUp", "focusPaneDown":
            if let direction = SplitPaneFocus.Direction(action: id) { focusSplitPane(direction) }
        case "closeSplitPane": if let t = store.selectedTabID(window: windowID) { closeSplitPane(t) }
        case "separateFromSplit": if let t = store.selectedTabID(window: windowID) { separatePane(t) }
        case "flipSplitOrientation": if let t = store.selectedTabID(window: windowID), let split = store.splitContaining(t) { store.flipSplitOrientation(split.id) }
        case "nextSplitPane": cycleSplitPane(1)
        case "previousSplitPane": cycleSplitPane(-1)
        case "expandSplitPane": if let t = store.selectedTabID(window: windowID) { expandSplitPane(t) }
        // Arc's sidebar commands; the store does the work and the sidebar redraws.
        case "collapsePinned": store.togglePinnedCollapsed(store.focusedSpaceID(window: windowID))
        case "collapseAllFolders": store.setAllFoldersExpanded(false, inSpace: store.focusedSpaceID(window: windowID))
        case "expandAllFolders": store.setAllFoldersExpanded(true, inSpace: store.focusedSpaceID(window: windowID))
        case "revealTab": revealCurrentTab()
        case "joinNextMeeting": joinNextMeeting()
        default:
            // A live folder plugin's command (New RSS Live Folder…): the folder in the space in front.
            if let entry = LiveFolderPluginStore.shared.entry(forCommand: id) {
                if !isIncognito { addLiveFolder(plugin: entry.package.manifest.id, space: store.focusedSpaceID(window: windowID)) }
                return true
            }
            if id.hasPrefix("space"), let n = Int(id.dropFirst(5)), (1...9).contains(n) {
                store.focusSpace(number: n, window: windowID)
                return true
            }
            // Move Tab to Space N: the open tab (its split, if any) goes there and the window follows.
            // An incognito window's tabs stay in it, as its tab menu has no Move to Space.
            if id.hasPrefix("moveTabToSpace"), let n = Int(id.dropFirst(14)), (1...9).contains(n) {
                if let t = store.selectedTabID(window: windowID), !store.isIncognito(item: t), n <= store.spaceOrder.count {
                    moveAndFollow(t, to: store.spaceOrder[n - 1])
                }
                return true
            }
            if id.hasPrefix("splitPane"), let n = Int(id.dropFirst(9)), (1...4).contains(n) {
                store.selectSplitPane(n, window: windowID)
                return true
            }
            guard id.hasPrefix("item"), let n = Int(id.dropFirst(4)), (1...9).contains(n) else { return false }
            selectTab(number: n)
        }
        return true
    }

    // MARK: Commands

    /// Rename Tab…: the open tab's row takes a field. A pane has no row of its own, so its split's
    /// name is edited (the Mac's renameTab); a favorite draws as a tile, with no name to edit there.
    private func renameSelectedTab() {
        guard let t = store.selectedTabID(window: windowID) else { return }
        let row = store.splitContaining(t)?.id ?? t
        // A favorite has no row to rename in: Arc's Rename Tab… dialog (#1372).
        if TabRenameDialog.asks(isFavorite: store.isFavorite(row)) { return renameFavorite(row) }
        sidebar.beginRename(item: row)
    }

    private func closeCurrentTab() {
        // With tabs picked in the sidebar it takes all of them. As in Arc (SidebarClose.commandW), a Today tab among them
        // archives them all, pinned ones too; otherwise they keep their place and unload.
        let ids = sidebar.picks.tabsToClose()
        guard !ids.isEmpty else { return }
        let several = ids.count > 1, open = store.selectedTabID(window: windowID)
        sidebar.picks.clear()
        guard several else { return closeTab(ids[0]) }
        let action = SidebarClose.commandW(anyToday: ids.contains { !store.isPinned($0) })
        // One Ctrl+Shift+T brings them all back, picked (ReopenClosedPicks).
        if action == .archive {
            store.keepClosedPicks(ids.flatMap { store.isPinned($0) ? store.paneTabIDs(for: $0) : [$0] }, front: open)
        }
        for id in ids {
            if action == .keep || !store.isPinned(id) {
                closeTab(id)
            } else {
                for pane in store.paneTabIDs(for: id) { store.archiveTab(pane, reason: .manual) }
            }
        }
    }

    // MARK: Tab sleeping

    /// When each page went out of sight (TabSleepPolicy's hiddenAt).
    private func noteHidden(shown: Set<UUID>) {
        let now = Date()
        for id in pages.keys {
            if shown.contains(id) { hiddenAt[id] = nil } else if hiddenAt[id] == nil { hiddenAt[id] = now }
        }
        hiddenAt = hiddenAt.filter { pages[$0.key] != nil }
        sleepAskAfter = sleepAskAfter.filter { pages[$0.key] != nil }
    }

    private func startTabSleeping() {
        sleepTimer = try? dispatcher.createTimer()
        sleepTimer?.interval = TimeSpan(duration: Int64(TabSleepPolicy.passInterval * 10_000_000))
        sleepTimer?.isRepeating = true
        sleepTimer?.tick.addHandler { [weak self] _, _ in self?.sleepIdleTabs() }
        try? sleepTimer?.start()
    }

    private var lastPressureSweep: Date?
    private var lastSweepLevel: PerfSystemSample.Pressure?

    /// The ordinary timer and the low-memory switch work independently. Sample once a
    /// minute alongside the timer, so disabling both leaves no work for a background page.
    private func sleepIdleTabs() {
        let settings = store.settings
        guard !closing, settings.tabSleepTimerEnabled || settings.tabSleepForMemory else { return }
        let now = Date()
        var asked: Set<UUID> = []
        if settings.tabSleepTimerEnabled {
            askIdleTabs(.timer(settings.tabSleepAfter), now: now, asked: &asked)
        }
        guard settings.tabSleepForMemory else { return }
        var memory = MEMORYSTATUSEX()
        memory.dwLength = DWORD(MemoryLayout<MEMORYSTATUSEX>.size)
        guard GlobalMemoryStatusEx(&memory) else { return }
        let pressure = TabSleepPolicy.windowsPressure(total: memory.ullTotalPhys, available: memory.ullAvailPhys)
        guard TabSleepPolicy.sweepsForPressure(pressure, enabled: settings.tabsSleep(under: pressure),
                                              lastSweep: lastPressureSweep, lastLevel: lastSweepLevel, now: now) else { return }
        lastPressureSweep = now
        lastSweepLevel = pressure
        askIdleTabs(.memoryPressure(pressure), now: now, asked: &asked)
    }

    /// Recheck the whole state when the page answers. A tab can have started recording,
    /// playing sound, loading or showing DevTools while the probe was in flight.
    private func maySleep(_ page: WebPage, id: UUID, before cutoff: Date) -> Bool {
        let state = TabSleepPolicy.PageState(hiddenAt: hiddenAt[id], audibleAt: audible.lastHeard(id),
                                             visible: paneIDs.contains(id), created: page.isCreated, closed: page.isClosed,
                                             loading: page.isLoading, capturing: page.isCapturingMedia,
                                             audible: soundPlaying.contains(id), devTools: page.hasDevTools)
        return TabSleepPolicy.hold(state, before: cutoff) == nil
    }

    private func askIdleTabs(_ policy: TabSleepPolicy, now: Date, asked: inout Set<UUID>) {
        let cutoff = now.addingTimeInterval(-policy.hiddenFor)
        let list = pages.map { id, page in
            TabSleepPolicy.Page(id: id, hiddenAt: hiddenAt[id], audibleAt: audible.lastHeard(id),
                                keptActive: store.settings.keepsActive(url: page.currentURL))
        }
        var remaining = policy.limit ?? list.count
        for id in policy.candidates(list, visible: paneIDs, now: now) {
            guard remaining > 0 else { break }
            guard !asked.contains(id), let page = pages[id], sleepAskAfter[id].map({ $0 <= now }) ?? true,
                  maySleep(page, id: id, before: cutoff) else { continue }
            remaining -= 1
            asked.insert(id)
            let url = page.currentURL
            page.sendDevToolsMethod("Runtime.evaluate", params: TabSleepProbe.evaluateParams) { [weak self, weak page] reply, error in
                guard let self, !self.closing, let page, self.pages[id] === page, page.currentURL == url,
                      self.maySleep(page, id: id, before: cutoff) else { return }
                let refusal = error == nil ? TabSleepProbe.refusal(fromReply: reply) : "no reply"
                guard refusal.isEmpty else {
                    self.sleepAskAfter[id] = Date().addingTimeInterval(Self.sleepRefusalBackoff)
                    return
                }
                self.pages[id] = nil
                self.hiddenAt[id] = nil
                self.sleepAskAfter[id] = nil
                page.close()
            }
        }
    }

    private static let sleepRefusalBackoff: TimeInterval = 10 * 60

    // MARK: Sound

    private func startAudibleProbe() {
        setUpNowPlaying()
        audibleTimer = try? dispatcher.createTimer()
        audibleTimer?.interval = TimeSpan(duration: Int64(AudibleProbe.Tracker.pollInterval * 10_000_000))
        audibleTimer?.isRepeating = true
        audibleTimer?.tick.addHandler { [weak self] _, _ in self?.probeAudible() }
        try? audibleTimer?.start()
    }

    /// Arc's speaker on a tab that plays sound (TabSound, #28): each live page says whether a
    /// player in it can be heard, and the speaker holds 2 s after it stops (as on the Mac).
    private func probeAudible() {
        guard !closing else { return }
        audible.keep(only: Set(pages.keys))
        nowPlaying.keep(only: Set(pages.keys))
        refreshPlayerPages()
        soundPlaying.formIntersection(pages.keys)
        showAudible()
        syncNowPlaying()
        for (id, page) in pages where page.isCreated {
            page.sendDevToolsMethod("Runtime.evaluate", params: AudibleProbe.evaluateParams) { [weak self, weak page] reply, error in
                guard let self, let page, self.pages[id] === page, !self.closing else { return }
                let answer = error == nil ? AudibleProbe.answer(fromReply: reply) : nil
                self.audible.note(id, audible: answer?.audible, now: Date())
                if let answer {
                    self.nowPlaying.heard(id, answer)
                    if answer.audible { self.soundPlaying.insert(id) } else { self.soundPlaying.remove(id) }
                }
                self.showAudible()
                self.syncNowPlaying()
            }
        }
    }

    private var wantsPlayerArt: Bool {
        store.settings.nowPlayingStyle == .island || (store.settings.nowPlayingArtworkGradient && nowPlayingTray.expanded)
    }

    /// Only tabs that earned a card need playback metadata. Keep polling a
    /// floating video so the card returns as soon as Picture in Picture closes.
    private func refreshPlayerPages() {
        guard !closing, store.settings.sidebarPlayer else { playerPages = [:]; return }
        let ids = Set(nowPlaying.entries.map(\.id)).subtracting(paneIDs)
        playerPages = playerPages.filter { ids.contains($0.key) }
        for id in ids {
            guard let page = pages[id], page.isCreated else { continue }
            if playerPages[id]?.belongs(to: page) != true {
                playerPages[id] = WinPlayerPage(page) { [weak self] in self?.syncNowPlaying() }
            }
            playerPages[id]?.send(.read, artwork: wantsPlayerArt)
        }
    }

    /// Hide visible and floating players. A quiet card can stay after Pause,
    /// but a player paused before leaving its tab earns no new card.
    private func syncNowPlaying() {
        guard !closing else { return }
        let listed = nowPlaying.entries.map(\.id)
        let playing = Set(nowPlaying.entries.filter(\.playing).map(\.id))
        let onScreen = Set(paneIDs)
        playerCarded = SidebarPlayerCards.carded(playerCarded, listed: listed, playing: playing, onScreen: onScreen)
        let pip = Set(playerPages.compactMap { $0.value.sample?.pictureInPicture == true ? $0.key : nil })
        playerAwaitingPip = playerAwaitingPip.filter { $0.value > Date() && !pip.contains($0.key) && !onScreen.contains($0.key) }
        let settings = store.settings
        let visible = Set(SidebarPlayerCards.shown(listed, onScreen: onScreen, pictureInPicture: pip, playerOn: settings.sidebarPlayer,
                                                   carded: playerCarded, awaitingPictureInPicture: Set(playerAwaitingPip.keys)))
        let cards = nowPlaying.entries.compactMap { entry -> NowPlayingTray.Card? in
            let id = entry.id
            guard visible.contains(id), let item = store.item(id), let tab = item.tab else { return nil }
            let sample = playerPages[id]?.sample
            let tabTitle = tab.savedTitle.isEmpty ? item.displayTitle : tab.savedTitle
            let title = NowPlayingIsland.title(sample?.media, tabTitle: tabTitle)
            let isPlaying = sample?.volume != nil ? !(sample?.media.paused ?? true) : entry.playing
            return .init(id: id, title: title, artist: sample?.media.artist ?? "",
                         iconKey: tab.iconKey, playing: isPlaying, hasVideo: entry.hasVideo,
                         canSeek: sample?.canSeek == true, canAdjust: sample?.volume != nil,
                         muted: sample?.muted == true || sample?.volume == 0, coverID: playerPages[id]?.cover?.id)
        }
        let theme = store.focusedSpace(window: windowID).theme.resolved(systemDark: WinAppearance.isDark)
        nowPlayingTray.show(cards, themeColor: theme.accent ?? theme.colors.first, dark: sidebar.isDark,
                            settings: settings, pages: playerPages)
    }

    private func setUpNowPlaying() {
        nowPlayingTray.onExpand = { [weak self] in self?.refreshPlayerPages() }
        nowPlayingTray.onAdjust = { [weak self] id, action in
            guard let self, let page = self.pages[id], let player = self.playerPages[id], player.belongs(to: page) else { return }
            player.send(action, artwork: self.wantsPlayerArt)
        }
        nowPlayingTray.onRestingHeight = { [weak self] height in self?.sidebar.reserveBottom(height) }
        nowPlayingTray.onShowTab = { [weak self] id in
            guard let self else { return }
            self.store.selectTab(id, window: self.windowID)
        }
        nowPlayingTray.onTogglePlayback = { [weak self] id in self?.playback(id, .toggle) }
        nowPlayingTray.onPictureInPicture = { [weak self] id in self?.pages[id]?.requestPictureInPicture(automatic: false) }
        nowPlayingTray.onDismiss = { [weak self] id in
            guard let self else { return }
            self.playback(id, .pause)
            self.nowPlaying.remove(id)
            self.playerPages[id] = nil
            self.syncNowPlaying()
        }
    }

    /// The card's play/pause and ✕: the page's media elements, as the Mac's player runs a page
    /// without media session handlers.
    private func playback(_ id: UUID, _ op: NowPlayingList.Playback) {
        guard let page = pages[id] else {
            nowPlaying.remove(id)
            return syncNowPlaying()
        }
        let url = page.currentURL
        page.sendDevToolsMethod("Runtime.evaluate", params: NowPlayingList.playbackParams(op)) { [weak self, weak page] reply, _ in
            guard let self, let page, self.pages[id] === page, page.currentURL == url, op == .toggle,
                  let playing = NowPlayingList.playing(fromReply: reply) else { return }
            self.playerPages[id]?.send(.read, artwork: self.wantsPlayerArt)
            self.nowPlaying.setPlaying(id, playing)
            self.syncNowPlaying()
        }
    }

    private func showAudible() {
        let now = audible.audible(now: Date())
        guard now != sidebar.audibleTabIDs || soundPlaying != sidebar.soundPlayingTabIDs else { return }
        sidebar.audibleTabIDs = now
        sidebar.soundPlayingTabIDs = soundPlaying
        queueRefresh()
    }

    // MARK: Tab switcher

    private func makeTabSwitcher() {
        guard let window else { return }
        tabSwitcher = TabSwitcherWindow(owner: window) { [weak window] in
            guard let window else { return nil }
            let position = window.appWindow.position, size = window.appWindow.size
            return (position.x, position.y, size.width, size.height, window.scale)
        }
        tabSwitcher.onCommit = { [weak self] id in
            guard let self, id != self.store.selectedTabID(window: self.windowID) else { return }
            self.store.selectTab(id, window: self.windowID)
        }
    }

    /// Ctrl+Tab / Ctrl+Shift+Tab: Arc's switcher over the space's recent tabs
    /// (MainWindowController.cycleRecentTabs).
    /// `allSpaces`: the Mac's ⌃⌥Tab (#467), every space's recent tabs, each card naming its space
    /// (MainWindowController.tabSwitcherItems). Picking one goes to its space.
    private func cycleRecentTabs(_ delta: Int, allSpaces: Bool = false) {
        let space = store.focusedSpace(window: windowID)
        if !tabSwitcher.isOpen { switcherAllSpaces = allSpaces }
        tabSwitcher.cycle(delta, theme: space.theme, dark: WinAppearance.isDark) {
            self.switcherCards()
        }
    }

    private func switcherCards() -> [TabSwitcherWindow.Card] {
        let space = store.focusedSpace(window: windowID), selected = store.selectedTabID(window: windowID)
        let allSpaces = switcherAllSpaces
        // A split is one card (#554): open when any pane is (MainWindowController.openRecentCards).
        let recent = TabSwitcherCycle.cards(allSpaces ? store.recentCardsInAllSpaces(limit: .max, window: windowID)
                                                          : store.recentCards(in: space.id, limit: .max, window: windowID),
                                            selected: selected,
                                            isPinned: { self.store.isPinned($0) }, isLoaded: { self.pages[$0] != nil })
        return recent.compactMap { card in
            guard let item = store.item(card.opens), let tab = item.tab else { return nil }
            var c = TabSwitcherWindow.Card(id: card.opens, title: item.displayTitle, iconKey: tab.iconKey)
            if allSpaces { c.spaceTitle = store.spaceID(ofItem: card.opens, window: windowID).flatMap(store.space)?.title }
            if card.isSplit {
                let factors = SplitPaneLayout.normalizedFactors(ids: card.panes, stored: store.item(card.id)?.split?.widthFactors ?? [:])
                c.panes = card.panes.map { (iconKey: store.item($0)?.tab?.iconKey, width: Double(factors[$0] ?? 1)) }
            }
            return c
        }
    }

    private func closeSwitcherCard(_ id: UUID) {
        let tabs = TabSwitcherKeys.tabsToClose(tab: id, panes: store.paneTabIDs(for: id), pinned: store.isPinned(id))
        if tabs.count > 1 {
            let front = store.selectedTabID(window: windowID).flatMap { tabs.contains($0) ? $0 : nil }
            store.keepClosedPicks(tabs, front: front)
        }
        for tab in tabs { closeTab(tab) }
    }

    /// Every key is the switcher's while it is up; the user's own switcher keys move it.
    private func switcherKey(_ key: KeyPress) -> Bool {
        let chord = KeyChord(windowsVirtualKey: key.keyCode, control: key.control, shift: key.shift, alt: key.alt)
        let action = chord.flatMap { WinKeyBindings.shared.action(matching: $0) }?.id
        if action == "closeTab" {
            if !key.isRepeat {
                tabSwitcher.closeSelected { id in
                    self.closeSwitcherCard(id)
                    return self.switcherCards()
                }
            }
            return true
        }
        let direction: Int? = switch action ?? "" {
        case "recentTab", "recentTabAllSpaces": 1
        case "recentTabBackward", "recentTabAllSpacesBackward": -1
        default: nil
        }
        tabSwitcher.handle(key, direction: direction)
        return true
    }

    /// A key a bar over the page heard: the switcher's while it is up, else a shortcut, as in the sidebar.
    private func barKey(_ key: KeyPress) -> Bool {
        tabSwitcher?.isOpen == true ? switcherKey(key) : handleShortcut(key)
    }

    /// Selects the tab `delta` rows away in the space's favorites, pinned and Today tabs.
    private func cycleTab(_ delta: Int) {
        let tabs = store.visibleTabs(in: store.focusedSpaceID(window: windowID))
        guard !tabs.isEmpty else { return }
        let idx = store.selectedTabID(window: windowID).flatMap { id in tabs.firstIndex { $0.id == id } } ?? -1
        let n = tabs.count
        store.selectTab(tabs[((idx + delta) % n + n) % n].id, window: windowID)
    }

    /// Ctrl+1…8 the nth tab, Ctrl+9 the last (Arc's "Go to Sidebar Item N").
    private func selectTab(number n: Int) {
        let tabs = store.visibleTabs(in: store.focusedSpaceID(window: windowID))
        guard !tabs.isEmpty else { return }
        store.selectTab((n == 9 ? tabs.last : tabs[min(n, tabs.count) - 1])?.id, window: windowID)
    }

    /// Spaces ▸ Next and Previous Space (Ctrl+Alt+Right and Left): the first space's previous page is the
    /// Library and Next Space takes it back out, as a swipe does; elsewhere they wrap, and they wrap past
    /// the Library where it can't come in (a hidden sidebar that isn't out). The Mac's stepSidebarPage
    /// with `menu` (WheelSpaceSwitch.menuTarget, #707).
    private func stepSpace(_ step: Int) {
        let order = store.spaceOrder
        let index = order.firstIndex(of: store.focusedSpaceID(window: windowID)) ?? 0
        let libraryAllowed = sidebarDocked || floatingSidebar.isOut
        switch WheelSpaceSwitch.menuTarget(step: step, index: index, count: order.count,
                                           inLibrary: libraryPage != nil, libraryAllowed: libraryAllowed) {
        case .space(let i)?: store.focusSpace(order[i], window: windowID)
        case .openLibrary?: showLibrary(lastLibraryPage)
        case .closeLibrary?: closeLibrary()
        case nil: break
        }
    }

    // MARK: Library

    /// Arc's Library button and Ctrl+Shift+L: the Library on the page last shown, or back to the tabs.
    private func toggleLibrary() {
        if libraryPage == nil { showLibrary(lastLibraryPage) } else { closeLibrary() }
    }

    /// A page's shortcut: that page, or the Library closed when it shows that page already
    /// (MainWindowController.toggleLibrary(_:)).
    private func toggleLibrary(_ page: LibraryPage) {
        switch LibraryShortcut.step(requested: page, shown: libraryPage) {
        case .show: showLibrary(page)
        case .close: closeLibrary()
        }
    }

    private func setLibraryShown(_ open: Bool) {
        for part in sidebarParts { part.visibility = open ? .collapsed : .visible }
        syncAddressPill()
        library.root.visibility = open ? .visible : .collapsed
        syncLibraryWidth()
    }

    /// The sidebar's width for what it shows: the tabs, the Library 70 DIPs wider for its rail, or
    /// the Spaces page wide enough for every card while the window leaves the page 56 DIPs
    /// (LibraryWidth, the Mac's), its cards scrolling sideways past that. A window resize and a
    /// space added or removed size it again.
    private func syncLibraryWidth() {
        guard !closing, let window else { return }
        var width = tabSidebarWidth + (libraryPage != nil ? LibraryLayout.extraWidth : 0)
        if libraryPage != nil, let cards = library.spacesWidth {
            let windowWidth = Double(window.appWindow.clientSize.width) / window.scale
            width = max(width, LibraryWidth.sidebar(spacesCards: cards, window: windowWidth))
        }
        floatingSidebar?.width = width
        let column = sidebarDocked ? width : 0
        if window.sidebarWidth != column { window.sidebarWidth = column }
        placeSidebarEdge()
    }

    // MARK: Sidebar width

    /// Arc's drag of the sidebar's edge (#287, SidebarResize), as the Mac's MainWindowController
    /// runs it: the edge stays under the pointer, a slow drag snaps to 228 DIPs, and the sidebar
    /// hides under 82 and comes back at 164 if the drag returns before letting go. The width is
    /// saved for every window when the drag ends.
    private func wireSidebarEdge() {
        guard let sidebarEdge else { return }
        sidebarEdge.onBegin = { [weak self] in
            guard let self else { return }
            sidebarResize = SidebarResize(startWidth: tabSidebarWidth)
            hiddenByResize = false
        }
        sidebarEdge.onResize = { [weak self] translation, speed in
            guard let self, var resize = sidebarResize, !closing else { return }
            let outcome = resize.update(translation: translation, speed: speed)
            sidebarResize = resize
            switch outcome {
            case .hidden:
                // Hidden this way, it keeps the width the drag started from (Arc: Ctrl+S brings
                // back a 200 DIP sidebar dragged shut from 200).
                tabSidebarWidth = resize.startWidth
                if store.window(windowID).sidebarVisible {
                    store.chooseSidebar(visible: false, window: windowID)
                    hiddenByResize = true
                    syncSidebarMode()
                }
            case .width(let w):
                tabSidebarWidth = w
                if hiddenByResize {
                    hiddenByResize = false
                    store.chooseSidebar(visible: true, window: windowID)
                    syncSidebarMode()
                }
                syncLibraryWidth()
            }
        }
        sidebarEdge.onEnd = { [weak self] in
            guard let self, sidebarResize != nil else { return }
            sidebarResize = nil
            hiddenByResize = false
            if store.prefs.sidebarWidth != tabSidebarWidth { store.prefs.sidebarWidth = tabSidebarWidth }
            placeSidebarEdge()
            if store.window(windowID).sidebarVisible, shownPage != nil, !commandBar.isOpen { focusContent() }
        }
    }

    /// Settings ▸ Tabs ▸ Sidebar on the right (#464): the window in a mirror, the sidebar docked,
    /// floating and dragged from the right, the pages on the left.
    private func syncSidebarSide() {
        let side = store.settings.sidebarSide
        guard window.sidebarSide != side else { return }
        window.sidebarSide = side
        floatingSidebar?.side = side
        sidebarEdge?.side = side
        placeSidebarEdge()
    }

    /// Another window's drag changed the saved width: this one follows.
    private func syncSidebarWidth() {
        guard sidebarResize == nil else { return }
        let saved = SidebarResizeHandle.restored(store.prefs.sidebarWidth)
        guard saved != tabSidebarWidth else { return }
        tabSidebarWidth = saved
        syncLibraryWidth()
    }

    /// The strip over the docked sidebar's edge, the window's height; none while the sidebar is
    /// hidden, shows the Library, is under a Peek or the window is minimized (the Mac's
    /// `sidebarResizable`).
    private func placeSidebarEdge() {
        guard let sidebarEdge, !closing, let window, let host = HWND(bitPattern: hwnd) else { return }
        let scale = window.scale
        sidebarEdge.scale = scale
        // A Peek's veil and click catcher cover the sidebar: no resizing under them.
        let resizable = sidebarDocked && libraryPage == nil && !IsIconic(host) && window.sidebarWidth > 0
            && self.host?.hasPeek(over: self) != true
        guard resizable else { return sidebarEdge.place(x: 0, y: 0, width: 0, height: 0) }
        let strip = SidebarResizeHandle.strip(sidebarWidth: window.sidebarWidth)
        let clientWidth = Double(window.appWindow.clientSize.width) / scale
        let left = window.sidebarSide == .right ? clientWidth - strip.x - strip.width : strip.x
        var origin = POINT(x: Int32((left * scale).rounded()), y: 0)
        _ = ClientToScreen(host, &origin)
        sidebarEdge.place(x: origin.x, y: origin.y, width: Int32((strip.width * scale).rounded()),
                          height: window.appWindow.clientSize.height)
    }

    // MARK: Hidden sidebar

    private func makeFloatingSidebar() {
        floatingSidebar = FloatingSidebar(window: window, dispatcher: dispatcher)
        floatingSidebar.width = window.sidebarWidth
        floatingSidebar.presentation = { [weak self] in
            guard let self else { return SidebarPresentation(sidebarVisible: true, hasSelectedTab: true) }
            return SidebarPresentation(sidebarVisible: self.store.window(self.windowID).sidebarVisible,
                                       hasSelectedTab: self.store.selectedTab(window: self.windowID) != nil,
                                       homePageFillsWindow: HomePage.fillsEmptyWindow(opens: self.store.settings.newTabOpens))
        }
        // The Library and a name being edited keep it out, as a folder's preview does on the Mac.
        floatingSidebar.keptOut = { [weak self] in
            guard let self else { return false }
            return self.libraryPage != nil || self.sidebar.renaming.itemID != nil || self.sidebar.renaming.spaceID != nil
        }
        floatingSidebar.onRetracted = { [weak self] in
            guard let self, !self.closing, !self.commandBar.isOpen else { return }
            // The keyboard was in the sidebar going out of sight: back to the page.
            if self.shownPage != nil, GetForegroundWindow() == HWND(bitPattern: self.hwnd) { self.focusContent() }
        }
    }

    /// Lays the column out for the window's choice (`WindowSession.sidebarVisible`): beside the
    /// pages, or hidden with the pages edge to edge and the floating sidebar watching the edge.
    private func syncSidebarMode() {
        let docked = store.window(windowID).sidebarVisible
        guard docked != sidebarDocked else { return }
        sidebarDocked = docked
        if docked { floatingSidebar.stop() }
        syncLibraryWidth()
        if !docked { floatingSidebar.start() }
    }

    /// Arc's Hide Sidebar (Ctrl+S): the window's sidebar hides or docks again, and new windows
    /// open the way it is now (#644). A sidebar that is out docks where it is.
    private func toggleSidebar() {
        let visible = store.window(windowID).sidebarVisible
        store.chooseSidebar(visible: !visible, window: windowID)
        refresh()
        if visible, shownPage != nil { focusContent() }
    }

    /// Arc's Restore Last Closed Tab (Ctrl+Shift+T): the tab closed last, whether a pinned tab
    /// (back at the page it was on, #566), an archived tab or a closed Peek, and with Settings ▸
    /// Tabs' "Reopen tabs from this Space only" only one closed in this space (#601). The order is
    /// CraCore's (`SidebarStore.reopenLastClosed`, ReopenClosedTab), as on the Mac.
    private func reopenClosedTab() {
        guard !isIncognito else { return }  // private tabs leave nothing to restore
        let peek = closedPeek.map { ReopenClosedTab.ClosedPeek(url: $0.url, tabID: $0.tabID, closedAt: $0.at) }
        let outcome = store.reopenLastClosed(in: windowID, peek: peek)
        // The picks of one Ctrl+W come back picked, so a second one closes them together again.
        let reopened = store.takeReopenedPicks()
        if !reopened.isEmpty { sidebar.picks.restore(.init(picks: reopened, anchor: store.selectedTabID(window: windowID))) }
        if case .pinned(let id, _, _, let panes)? = outcome {
            // The store put the panes back on the pages they were on; pages already loaded (none,
            // normally: closing unloaded them) follow it.
            for p in panes.map(\.id) + [id] { if let url = store.item(p)?.tab?.url { pages[p]?.loadURL(url) } }
        }
        guard case .peek(let url, let tabID)? = outcome else { return }
        closedPeek = nil
        if let tabID, store.item(tabID) != nil { store.selectTab(tabID, window: windowID) }
        // Once the key's event is over and the redraw that selection queued has run: either
        // could hand the keyboard to this window's page after the card took it, and Escape
        // then never reached the Peek (seen on the PC after a Peek came back).
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            self.host?.openPeek(url: url, over: self, fromTab: tabID)
        }
    }

    // MARK: Peek

    /// Where a Peek over this window goes now (its client area on screen, the sidebar's width).
    func peekPlacement() -> PeekPlacement? {
        guard !closing, let host = HWND(bitPattern: hwnd) else { return nil }
        var origin = POINT(x: 0, y: 0)
        _ = ClientToScreen(host, &origin)
        let size = window.appWindow.clientSize
        return PeekPlacement(client: PixelRect(x: origin.x, y: origin.y, width: size.width, height: size.height),
                             sidebar: window.sidebarWidth, side: window.sidebarSide, scale: window.scale)
    }

    /// Arc badges the tab a Peek came from with the peeked page's favicon.
    func showPeekBadge(tab id: UUID?, url: String) {
        sidebar.peekBadge = id.map { ($0, FaviconKey.sectionKey(for: url)) }
        queueRefresh()
    }

    private func repositionPeeks() {
        host?.repositionPeeks(over: self)
    }

    // MARK: Find in page

    private func makeFindBar() {
        findBar.onFind = { [weak self] query, forward in self?.find(query, forward: forward) }
        findBar.onClose = { [weak self] in self?.hideFindBar() }
        do {
            findWindow = try FloatingWindow(owner: window, content: findBar.root)
            findWindow?.onClose = { [weak self] in self?.hideFindBar() }
        } catch {
            print("The find bar's window could not be made: \(error)")
        }
    }

    /// Ctrl+F (MainWindowController.showFindBar): the bar, its field focused.
    private func showFindBar() {
        guard !closing, let findWindow else { return }
        findBar.apply(dark: store.focusedSpace(window: windowID).theme.isDark)
        findVisible = true
        placeFindBar()
        // After the key event that asked, as with the command bar.
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, self.findVisible else { return }
            findWindow.show { [weak self] in self?.findBar.focusField() }
        }
    }

    /// Ctrl+F waiting for the page's selection (FindCommand.selectionWait); a newer Ctrl+F replaces it.
    private var findSelectionWait: ScheduledWork?

    /// Find (MainWindowController.showFindBarForCommand): with text selected on the page (a
    /// double-clicked word) the bar opens searching it, the word clicked the active match, as
    /// Chrome's does; with none, or the page silent for FindCommand.selectionWait, it opens with
    /// the last search. Ctrl+F while the bar has the keys selects what's typed there instead.
    private func showFindBarForCommand() {
        findSelectionWait?.cancel()
        findSelectionWait = nil
        let barHasKeys = findVisible && UInt(bitPattern: GetForegroundWindow()) == findWindow?.hwnd
        guard FindCommand.show.showsBarWithSelection(barHasKeys: barHasKeys), let page = shownPage else { return showFindBar() }
        let wait = clock.after(FindCommand.selectionWait) { [weak self] in
            self?.findSelectionWait = nil
            self?.showFindBar()
        }
        findSelectionWait = wait
        // The page's selection, collapsed to its start as it is read: its find then starts at the selected word.
        page.sendDevToolsMethod("Runtime.evaluate", params: FindCommand.selectionParams) { [weak self, weak page] reply, _ in
            // Too late (the bar opened without it) or a newer Ctrl+F asked again: that one decides.
            guard let self, self.findSelectionWait === wait else { return }
            wait.cancel()
            self.findSelectionWait = nil
            guard !self.closing else { return }
            guard let page, page === self.shownPage, let query = FindCommand.query(fromSelectionReply: reply) else {
                return self.showFindBar()
            }
            let needsSearch = FindSelection.needsSearch(selection: query, barQuery: self.findBar.query)
            self.findBar.setQuery(query)  // a changed field searches as typing does
            self.showFindBar()
            if needsSearch { self.find(query, forward: true) }
        }
    }

    private func hideFindBar() {
        guard findVisible else { return }
        findVisible = false
        findBar.reset()
        shownPage?.stopFinding(clearSelection: true)
        let front = UInt(bitPattern: GetForegroundWindow())
        let ours = front == findWindow?.hwnd || front == hwnd
        findWindow?.hide()
        guard !closing, ours else { return }
        // Typing goes back to the page, unless another app came to the front meanwhile. Again
        // once the click on ✕ is done with: XAML handing the press back to its button left the
        // hidden bar's window in front, with the keyboard.
        let restore = { [weak self] in
            guard let self, !self.findVisible, let window = HWND(bitPattern: self.hwnd) else { return }
            _ = SetForegroundWindow(window)
            self.focusContent()
        }
        restore()
        _ = try? dispatcher.tryEnqueue(restore)
    }

    /// Ctrl+G, Ctrl+Shift+G, F3: the next or previous match; opens the bar first.
    private func findNext(forward: Bool) {
        guard findVisible else { return showFindBar() }
        find(findBar.query, forward: forward)
    }

    /// Edit ▸ Find ▸ Use Selection to Find (MainWindowController.useSelectionForFind): the
    /// page's selection becomes the search, and the bar shows it found.
    private func useSelectionForFind() {
        guard let page = shownPage else { return }
        page.sendDevToolsMethod("Runtime.evaluate", params: FindSelection.evaluateParams) { [weak self, weak page] reply, _ in
            guard let self, let page, page === self.shownPage, !self.closing,
                  let query = FindSelection.query(fromReply: reply) else { return }
            let needsSearch = FindSelection.needsSearch(selection: query, barQuery: self.findBar.query)
            self.findBar.setQuery(query)  // a changed field searches as typing does
            self.showFindBar()
            if needsSearch { self.find(query, forward: true) }
        }
    }

    /// Always a follow-up find: CEF restarts the search when the text changes, and unlike a first
    /// request that selects a match, so the bar shows "1/3" rather than "0/3" (as on the Mac).
    private func find(_ query: String, forward: Bool) {
        guard let page = shownPage else { return }
        if query.isEmpty {
            findBar.reset()
            page.stopFinding(clearSelection: true)
            return
        }
        page.find(query, forward: forward, matchCase: false, findNext: true)
    }

    /// The top right of the page area, 10 DIPs in.
    private func placeFindBar() {
        guard findVisible, let findWindow, let window, let host = HWND(bitPattern: hwnd) else { return }
        let scale = window.scale, frame = shownTabID.flatMap { paneFrames[$0] } ?? window.contentFrame
        let width = (FindBarView.width * scale).rounded(), height = (FindBarView.height * scale).rounded()
        let inset = (FindBarView.inset * scale).rounded()
        var corner = POINT(x: frame.x + frame.width, y: frame.y)
        _ = ClientToScreen(host, &corner)
        findWindow.place(origin: PointInt32(x: corner.x - Int32(width + inset), y: corner.y + Int32(inset)),
                         size: SizeInt32(width: Int32(width), height: Int32(height)))
    }

    // MARK: Settings

    /// Ctrl+, (Arc's ⌘,): the Settings window, centred on this one when it opens.
    func openSettings(pane: DiaSettingsPane? = nil) {
        if Self.settingsWindow == nil {
            do {
                Self.settingsWindow = try SettingsWindow(store: store)
            } catch {
                print("The Settings window could not be made: \(error)")
                return
            }
        }
        Self.settingsWindow?.onNewProfile = { [weak self] in self?.showNewProfile(ticked: []) }
        Self.settingsWindow?.onImport = { [weak self] in self?.showImportDialog() }
        Self.settingsWindow?.onOpenURL = { [weak self] url in
            guard let self else { return }
            self.store.createTab(url: url, window: self.windowID)
            self.activate()
        }
        Self.settingsWindow?.onOpenProfilePage = { [weak self] url, profile in
            guard let self, !self.isIncognito else { return }
            let spaces = self.store.spaces(usingProfile: profile).map(\.id)
            guard let space = BrowserLanguages.space(focused: self.store.focusedSpaceID(window: self.windowID), onProfile: spaces)
            else { return }
            self.store.createTab(url: url, in: space, window: self.windowID)
            self.activate()
        }
        Self.settingsWindow?.onClearContainerData = { [weak self] id in
            self?.host?.openInContainer(TabContainerRule.clearDataPage, container: id)
        }
        if let pane { Self.settingsWindow?.show(over: window, pane: pane) } else { Self.settingsWindow?.show(over: window) }
    }

    /// Arc's Help ▸ Essential Keyboard Shortcuts card; its View All is Settings ▸ Shortcuts.
    private func showEssentialShortcuts() {
        guard let window else { return }
        let card = essentialShortcutsCard ?? EssentialShortcutsCard()
        essentialShortcutsCard = card
        card.onViewAll = { [weak self] in self?.openSettings(pane: .shortcuts) }
        card.show(over: window)
    }

    // MARK: Developer Mode

    private func makeDeveloperBar() {
        // The glyph's "siteControls" isn't a command: perform dropped it, so the glyph opened nothing (PC test, 18 Dec 2026).
        developerBar.onAction = { [weak self] id in
            guard let self else { return }
            if id == "siteControls" { self.toggleSiteControlCenter() } else { _ = self.perform(id) }
        }
        developerBar.onKey = { [weak self] key in self?.barKey(key) ?? false }
        developerBar.switcherIsOpen = { [weak self] in self?.tabSwitcher?.isOpen == true }
        developerBar.onEditEnded = { [weak self] in self?.focusContent() }
        developerBar.onSuggest = { [weak self] text, caret in self?.openDeveloperSuggestions(text, caret: caret) }
        // Arc's developer bar edits its full URL in place (ContentPanelTextField): what's typed
        // loads in the tab, or searches.
        developerBar.onCommit = { [weak self] typed in
            guard let self else { return }
            self.loadInSelectedTab(SuggestionEngine.looksLikeURL(typed) ? SuggestionEngine.urlFromInput(typed) : self.engine.searchURL(typed))
        }
    }

    /// Arc's per-site Developer Mode (View ▸ Developer): the bar over the page, the site's host
    /// and port under its tabs' titles, and a ring round the open one.
    private func toggleDeveloperMode() {
        guard let url = store.selectedTab(window: windowID)?.tab?.url, !url.isEmpty else { return }
        store.settings.toggleDeveloperMode(url: url)
    }

    /// The strip over the page (WindowTopBar): the developer bar over the open tab's page when its
    /// site is in Developer Mode (the Mac's ToolbarComposition kind `.developer`), else Arc's
    /// toolbar with View ▸ Show Toolbar, neither over a split; the pages move down under it.
    private func syncTopBar() {
        let tab = store.selectedTab(window: windowID)
        let url = tab?.tab?.url ?? ""
        let bar = WindowTopBar.resolve(showToolbar: store.settings.showToolbar, developerMode: !url.isEmpty && store.settings.isDeveloperMode(url: url),
                                       paneCount: paneIDs.count, hasURL: !url.isEmpty)
        topBar = bar
        let on = bar == .developer
        // An edit ends without loading when the bar goes or shows another tab (as on the Mac):
        // the keyboard goes back to the page.
        if developerBar.isEditing, !on || tab?.id != developerTabID {
            developerBar.cancelEditing()
            focusContent()
        }
        // The bar's suggestions go with it, or with its tab (#1736).
        if developerBar.isHandedOff, commandBarOverDeveloperBar, !on || tab?.id != developerTabID { commandBar.close() }
        developerTabID = on ? tab?.id : nil
        if on { developerBar.show(url: url, tabID: tab?.id, theme: store.focusedSpace(window: windowID).theme) }
        developerBar.root.visibility = on ? .visible : .collapsed
        // The toolbar's own edit ends with the bar; another tab in it ends it too (ToolbarView.show).
        if bar != .toolbar, pageToolbar.isEditing {
            pageToolbar.cancelEditing()
            focusContent()
        }
        pageToolbar.root.visibility = bar == .toolbar ? .visible : .collapsed
        if bar == .toolbar { syncToolbar() }
        // The toolbar carries ← → ↻ and the address, so the sidebar's header doesn't (Arc).
        toolbarHasNavigation = store.settings.showToolbar && bar != .developer && paneIDs.count <= 1
        for part in sidebarNavigation { part.visibility = toolbarHasNavigation ? .collapsed : .visible }
        syncAddressPill()
        syncHeaderLayout()
        let floats = ToolbarAutoHide.floats(enabled: store.settings.autoHideToolbar, toolbarShown: bar == .toolbar, panes: max(1, paneIDs.count),
                                            developerBar: false, devToolsOpen: false, pageFullscreen: false)
        if floats != toolbarFloats {
            toolbarFloats = floats
            toolbarTracker.reset()
            if floats { startToolbarPoll() } else { stopToolbarPoll() }
        }
        window.topBarFloats = floats
        window.topBarHeight = switch bar {
        case .developer: DeveloperBarView.height
        case .toolbar: floats && !toolbarTracker.shown ? 0 : ToolbarView.height
        case .none: 0
        }        // The focused pane's bar shows all its controls (a selection inside a split lands here).
        syncPaneBars()
    }

    /// Every redraw runs this, also with the Library open, whose search row has the pill's place.
    private func syncAddressPill() {
        let shows = SidebarHeaderLayout.showsAddress(toolbarHasIt: toolbarHasNavigation, libraryShown: libraryPage != nil)
        addressPill.visibility = shows ? .visible : .collapsed
    }

    private func startToolbarPoll() {
        guard toolbarPoll == nil, let timer = try? dispatcher.createTimer() else { return }
        timer.interval = TimeSpan(duration: 30 * 10_000)
        timer.isRepeating = true
        timer.tick.addHandler { [weak self] _, _ in self?.pollToolbar() }
        toolbarPoll = timer
        try? timer.start()
    }

    private func stopToolbarPoll() {
        try? toolbarPoll?.stop()
        toolbarPoll = nil
    }

    /// One pointer sample for the floating toolbar, in DIPs with y growing upward as CraCore's
    /// ToolbarAutoHide reads them: the card is the page area, the container the client area.
    private func pollToolbar() {
        guard toolbarFloats, !closing, let window, let host = HWND(bitPattern: hwnd) else { return }
        let scale = window.scale
        let size = window.appWindow.clientSize
        let frame = window.contentFrame
        var p = POINT()
        _ = GetCursorPos(&p)
        _ = ScreenToClient(host, &p)
        let height = Double(size.height) / scale
        let point = CGPoint(x: Double(p.x) / scale, y: height - Double(p.y) / scale)
        let card = CGRect(x: Double(frame.x) / scale, y: 0, width: Double(frame.width) / scale, height: height)
        let container = CGRect(x: 0, y: 0, width: Double(size.width) / scale, height: height)
        // Another app in front: the pointer is nowhere near this toolbar.
        let front = GetForegroundWindow().map { GetAncestor($0, UINT(GA_ROOTOWNER)) == host } ?? false
        let pointer: ToolbarAutoHide.Pointer = front && !IsIconic(host)
            ? ToolbarAutoHide.classify(point, card: card, container: container, barHeight: ToolbarView.height, shown: toolbarTracker.shown)
            : .away
        // A press (a drag or a menu pulled from the bar) or the Site Control Center under it keeps it out.
        let held = Self.isDown(0x01) || siteControlShown || commandBar.isOpen || pageToolbar.isEditing
        let was = toolbarTracker.shown
        toolbarTracker.sample(pointer, held: held, at: Date().timeIntervalSinceReferenceDate)
        guard toolbarTracker.shown != was else { return }
        window.topBarHeight = toolbarTracker.shown ? ToolbarView.height : 0
        placeLoadingBar()
    }

    /// Arc's sidebar header by width (SidebarHeaderLayout, #287): from 212 DIPs the toggle then ← → ↻
    /// as 32 DIP boxes 2 apart; under it ← → ••• as 28 DIP boxes with no gap and no toggle, both at
    /// the sidebar's right. With the toolbar shown only the toggle is left (28 under 212).
    private func syncHeaderLayout() {
        guard let row = headerRow, let b = headerButtons, let toggle = sidebarToggle else { return }
        let narrow = SidebarHeaderLayout.isNarrow(width: tabSidebarWidth)
        let toolbarHasNav = toolbarHasNavigation
        let size = narrow ? 28.0 : 32.0
        row.spacing = narrow ? 0 : 2
        row.horizontalAlignment = toolbarHasNav ? .left : .right
        toggle.visibility = narrow && !toolbarHasNav ? .collapsed : .visible
        b.reload.visibility = narrow || toolbarHasNav ? .collapsed : .visible
        let url = shownPage?.currentURL ?? ""
        let developer = store.settings.isDeveloperMode(url: url)
        b.selector.visibility = !narrow && !toolbarHasNav && developer ? .visible : .collapsed
        b.more.visibility = narrow && !toolbarHasNav ? .visible : .collapsed
        for button in [toggle, b.back, b.forward, b.reload, b.more] {
            button.width = size
            button.height = size
            button.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        }
        // A Developer Mode site's ↻ ⌄ are Arc's split button, 19 and 14 DIPs touching, 2 after →
        // (SidebarHeaderLayout.developerButtons, #1730).
        let devRow = SidebarHeaderLayout.developerButtons(width: 262)
        let splitReload = b.selector.visibility == .visible
        if splitReload {
            b.reload.width = devRow[2].width
            b.reload.height = SidebarHeaderLayout.developerButtonHeight
        }
        b.selector.width = devRow[3].width
        b.selector.height = SidebarHeaderLayout.developerButtonHeight
        b.selector.margin = Thickness(left: splitReload ? -row.spacing : 0, top: 0, right: 0, bottom: 0)
        b.selector.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        // The sidebar's own colour in every state. Left to the buttons it was Windows' app mode's: white on Dark, also over a
        // light sidebar (View ▸ Appearance ▸ Light, a light theme).
        let ink = sidebar.palette.text
        sidebarGlyph.foreground = ink
        for glyph in [backGlyph, forwardGlyph, selectorGlyph, moreGlyph] { glyph.foreground = ink }
        let state = ReloadControl(isLoading: shownPage?.isLoading ?? false, ignoresCache: store.settings.refreshesIgnoringCache(url: url))
        // Arc's timing (#1733): ✕ only half a second into a load, never in Developer Mode or with Refresh (Ignore Cache).
        reloadIcon.show(key: shownTabID?.uuidString ?? "", isLoading: state.isLoading, ignoresCache: state.ignoresCache,
                        developerMode: developer, ink: ink)
        reloadIcon.root.opacity = shownPage == nil ? 0.4 : 1
        let keys = WinKeyBindings.shared.action(state.isLoading ? "stop" : "reload")?.primary.map { " (\($0.windowsDisplay))" } ?? ""
        ArcTip.set(b.reload, state.name + keys)
        try? AutomationProperties.setName(b.reload, state.name)
    }

    /// The toolbar's buttons and colour for the open tab (its page's state, which isn't observed:
    /// the page's own callbacks call this too).
    private func syncToolbar() {
        syncHeaderLayout()
        syncPaneBars()
        guard topBar == .toolbar else { return }
        let item = store.selectedTab(window: windowID)
        var state = ToolbarView.State()
        if let item, let t = item.tab, !item.isEmptyTab {
            state.kind = .normal
            state.url = t.url
            state.ignoresCache = store.settings.refreshesIgnoringCache(url: t.url)
            state.developerMode = store.settings.isDeveloperMode(url: t.url)
            state.pageKey = item.id.uuidString
            state.easelTitle = item.displayTitle
            state.themeColor = ToolbarColor.hex(reported: nil, remembered: t.themeColor)
        }
        if let page = shownPage {
            state.canGoBack = canGoBackInSaved(page)
                || (tabID(of: page).map { store.backStep($0, canGoBack: page.canGoBack) != .none } ?? page.canGoBack)
            state.canGoForward = page.canGoForward || canGoForwardInSaved(page)
            state.isLoading = page.isLoading
        }
        state.sidebarVisible = sidebarDocked
        state.sidebarSide = store.settings.sidebarSide
        (state.ground, state.groundDark) = (sidebar.palette.top, sidebar.palette.isDark)
        state.editInPlace = store.settings.editAddressInPlace
        state.showFullURL = store.settings.toolbarShowsFullURL
        state.autoHide = store.settings.autoHideToolbar
        state.pins = toolbarPins(scale: window?.scale ?? 1)
        state.translatable = shownPage.flatMap(tabID(of:)).flatMap { translations[$0] }?.offersTranslation == true
        state.boosted = boostLit(state.url)
        pageToolbar.show(state)
    }

    private func makeToolbar() {
        pageToolbar.menus = (backMenu, forwardMenu, reloadMenu.menu)
        pageToolbar.onKey = { [weak self] key in self?.barKey(key) ?? false }
        pageToolbar.switcherIsOpen = { [weak self] in self?.tabSwitcher?.isOpen == true }
        pageToolbar.onEditBegan = { [weak self] in self?.window?.focusTopBar() }
        pageToolbar.onEditEnded = { [weak self] in self?.focusContent() }
        pageToolbar.onCommit = { [weak self] typed in self?.loadTypedInPlace(typed) }
        pageToolbar.onReloadDuplicate = { [weak self] select in
            guard let self, let id = self.shownTabID else { return }
            self.duplicateFromReload(id, select: select)
        }
        pageToolbar.onAction = { [weak self] id in
            guard let self else { return }
            switch id {
            case "siteControls": self.toggleSiteControlCenter()
            case "translate":
                if let tab = self.shownPage.flatMap(self.tabID(of:)) { self.showTranslate(tab, from: self.pageToolbar.translateButton) }
            case let id where id.hasPrefix(ToolbarView.pinAction):
                let ext = String(id.dropFirst(ToolbarView.pinAction.count))
                self.runExtension(ext, anchor: self.pageToolbar.pinButtons[ext].map { ($0, true) })
            case "toggleFullURL": self.store.settings.toolbarShowsFullURL.toggle()
            case "toggleAutoHideToolbar": self.store.settings.autoHideToolbar.toggle()
            case "stop": self.shownPage?.stopLoading()
            default: _ = self.perform(id)
            }
        }
    }

    /// An address typed in the toolbar's own field (#344): the open tab loads it, or searches; a pinned tab keeps to its
    /// host and opens a new tab for another, as with Ctrl+L.
    private func loadTypedInPlace(_ typed: String) {
        guard let id = store.selectedTabID(window: windowID) else { return }
        let current = pages[id]?.currentURL ?? store.item(id)?.tab?.url ?? ""
        switch SidebarAddressEdit.commit(typed: typed, currentURL: current, pinned: store.isPinned(id), searchURL: { engine.searchURL($0) }) {
        case .none: break
        case .load(let url): loadInSelectedTab(url)
        case .newTab(let url): store.createTab(url: url, window: windowID, fresh: true)
        }
    }

    // MARK: Keys

    private var commandBarHasFront: Bool {
        guard let commandWindow, commandWindow.isVisible else { return false }
        return UInt(bitPattern: GetForegroundWindow()) == commandWindow.hwnd
    }

    /// Shortcuts Cra keeps from the page: Windows' table with the user's own keys (Settings ▸
    /// Shortcuts, keybindings.json).
    /// A Ctrl+Alt chord that types a character on the keyboard layout (AltGr+N is ń on Polish
    /// keyboards) is left to type.
    /// F11 and Esc in the window's full screen come first (WindowFullscreenKey): a key Cra's own XAML had reached the
    /// window (`.window`), unless `editingText`.
    private func handleShortcut(_ key: KeyPress, editingText: Bool = false) -> Bool {
        if cancelPaneMove(key) || sidebar.takeDragEscape(key) { return true }
        if case .move = commandBar.routeSelectionKey(key, visible: commandBarHasFront) { return true }
        if !editingText, dropPicks(key) { return true }
        if fullscreenKey(key) || fullscreenEscape(key, origin: .window, editingText: editingText) { return true }
        guard !WinKeyboard.typesCharacter(key) else { return false }
        let editing = editingText || pageToolbar.isEditing || developerBar.isEditing || commandBar.isOpen
        guard let action = WinShortcutRouting.action(for: key, browser: self, editingText: editing) else {
            return runExtensionShortcut(key)
        }
        return perform(action.id)
    }

    /// Esc lets the sidebar's picks go before anything else sees it, as on the Mac.
    private func dropPicks(_ key: KeyPress) -> Bool {
        guard key.keyCode == 0x1B, !key.control, !key.shift, !key.alt, !sidebar.picks.ids.isEmpty else { return false }
        sidebar.picks.clear(anchor: store.selectedTabID(window: windowID))
        return true
    }

    /// Dark Website for This Site where it changed nothing: Dark websites is off (the toast turns it on), or the page
    /// isn't a website.
    func showDarkWebsiteForSiteMiss() {
        let off = !store.settings.darkenWebsites
        showToast(store.settings.darkWebsiteForSiteMiss, action: off ? ToastView.Action(title: "Turn On") { [weak self] in
            self?.store.settings.darkenWebsites = true
        } : nil)
    }

    /// The Boost editor's Refresh this Page, for a changed script.
    func reloadShownPage() { reload(ignoringCache: false) }

    private func duplicateFromReload(_ id: UUID, select: Bool) {
        guard let copy = store.duplicateTab(id, window: windowID, select: select) else { return }
        if !select { loadBehind(copy.id) }
    }

    /// The Boost editor over this window: `id`'s Boost, else a new one for the page on screen
    /// (Arc's New Boost: the site's one on, #1857).
    func openBoostEditor(_ id: UUID? = nil) {
        hideSiteControlCenter()
        guard let window else { return }
        let url = store.selectedTab(window: windowID)?.tab?.url ?? ""
        guard let boost = id.flatMap(WinBoosts.shared.boost) ?? WinBoosts.shared.newBoost(for: url) else {
            return showToast(L10n.tr("Boosts Work on Websites"))
        }
        BoostEditorWin.shared.open(boost, over: self, host: window)
    }

    private func reload(ignoringCache: Bool) {
        shownPage?.refresh(settings: store.settings, ignoringCache: ignoringCache)
    }

    private func makeReloadMenu(page: @escaping () -> WebPage?, remembersMode: Bool = false) -> ReloadMenuController {
        ReloadMenuController(page: page, settings: { [weak self] in self?.store.settings }, remembersMode: remembersMode,
                             choose: { [weak self] on, url in self?.store.settings.setRefreshIgnoresCache(on, url: url) })
    }

    private func buildHeaderMoreMenu() {
        headerMoreMenu.items.clear()
        for (title, action) in [("Reload", "reload"), ("Toggle Sidebar", "toggleSidebar")] {
            headerMoreMenu.items.append(UI.menuItem(title, action: action) { [weak self] in _ = self?.perform(action) })
        }
        if store.settings.isDeveloperMode(url: shownPage?.currentURL ?? "") {
            headerMoreMenu.items.append(UI.menuItem("Refresh Options…") { [weak self] in
                _ = try? self?.dispatcher.tryEnqueue { [weak self] in
                    guard let self, let button = self.headerButtons?.more else { return }
                    try? self.reloadSelector.menu.showAt(button)
                }
            })
        }
    }

    // MARK: Split view

    /// Arc's "Add Split View" (Ctrl+Shift+=): an empty pane next to the focused one, the command
    /// bar asking what it shows (MainWindowController.addSplitPane). Arc stops at four panes.
    private func addSplitPane() {
        guard let current = store.selectedTabID(window: windowID) else { return beginNewTab() }
        guard store.paneTabIDs(for: current).count < SplitPaneLayout.Constants.maximumPanes else { return }
        guard store.addEmptyPane(nextTo: current, placement: .end) != nil else { return }
        // syncPages sees the empty pane selected and opens the bar.
    }

    /// Add Right Split and Add Bottom Split (Ctrl+Shift+Up, Ctrl+Shift+Down; the Mac's ⇧⌘↑ ⇧⌘↓): a new empty pane
    /// beside the focused one, where a page dropped on that edge of it would go (the Mac's addSplitPane(on:)), and
    /// syncPages opens the bar for it as for Add Split View.
    private func addSplitPane(on side: SplitDropProposal.Side) {
        guard let current = store.selectedTabID(window: windowID) else { return beginNewTab() }
        let panes = store.paneTabIDs(for: current)
        let orientation = store.splitContaining(current)?.split?.orientation ?? .horizontal
        let arrangement = paneArrangement()
        var lines: [[UUID]]?
        if case .stacks(let stacks) = arrangement { lines = stacks.lines }
        guard let index = panes.firstIndex(of: current),
              let target = SplitDropProposal.beside(index, on: side, ids: panes, orientation: orientation, paneLimit: store.splitPaneLimit,
                                                    stacking: store.settings.splitStacks && !arrangement.isGrid, lines: lines),
              SplitDrop.drop(.link(.init(url: "", title: "")), at: target, panes: panes, splitOrientation: orientation,
                             store: store, window: windowID) != nil else {
            return showToast(L10n.tr("Cannot Add New Pane"))
        }
        refresh()
    }

    /// Focus Pane Left, Right, Up and Down (Ctrl+Alt+Shift and an arrow; the Mac's ⌃⌘ and an arrow): the pane on that
    /// side of the focused one as the split shows (CraCore's SplitPaneFocus), none past the split's edge.
    private func focusSplitPane(_ direction: SplitPaneFocus.Direction) {
        guard let current = store.selectedTabID(window: windowID), paneIDs.count > 1, paneIDs.contains(current),
              let next = SplitPaneFocus.neighbor(of: current, direction, frames: splitPaneFrames(),
                                                 recent: store.recentlyShownTabs(window: windowID)) else { return }
        store.selectTab(next, window: windowID)
    }

    /// Arc's "Close this Split Pane" (Ctrl+Shift+-): the pane's tab closes like any tab and the
    /// split keeps the other panes. A pinned split's pane leaves it (closing it would only
    /// unload the whole split).
    func closeSplitPane(_ id: UUID) {
        guard store.splitContaining(id) != nil else { return closeTab(id) }
        if store.item(id)?.isEmptyTab == true || store.isPinned(id) {
            store.archiveTab(id, reason: .manual)
        } else {
            closeTab(id)
        }
    }

    /// Arc's "Separate Page from Split View": the pane becomes a normal tab again.
    func separatePane(_ id: UUID) {
        guard store.splitContaining(id) != nil else { return }
        store.separateFromSplit(id)
        store.selectTab(id, window: windowID)
    }

    /// Arc's Reveal Tab in Sidebar: the open tab's folders open, and a collapsed pinned section
    /// shows it again; the Library gives the sidebar back.
    /// Arc's Reveal Current Tab with the address in the sidebar (SidebarKeyRing, #1387): the pill
    /// takes the keys and reads "Search...", a ring in the space's ink stands on the open tab, ↑ ↓
    /// walk it through the sidebar and round, Enter opens the ringed row, Esc gives the keys back to
    /// the page, a click ends it and typing opens the command bar with what was typed. With the
    /// toolbar's address, or the sidebar hidden, it reveals the tab as before. Asked again while the
    /// ring is up, it ends.
    private func revealCurrentTab() {
        if sidebar.keyRing != nil { return endKeyRing(focusPage: true) }
        let fieldShown = !toolbarHasNavigation
        guard SidebarKeyRing.starts(addressInSidebar: fieldShown, sidebarDocked: store.window(windowID).sidebarVisible),
              !commandBar.isOpen else { return revealSelectedTab() }
        closeLibrary()
        let open = store.selectedTabID(window: windowID).map { store.splitContaining($0)?.id ?? $0 }
        if let open { store.revealInSidebar(open, window: windowID) }
        // After the key or command that asked: the command bar gives the page the keys as it goes.
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            self.sidebar.keyRing = open.map(SidebarKeyRing.Stop.item) ?? SidebarKeyRing.start(in: self.sidebar.keyRingStops, open: [])
            self.showAddress(self.shownAddress)
            // The page lets go of the keys, as Arc's field takes them.
            self.window.focusXAML()
            _ = try? self.addressButton.focus(.programmatic)
            print("Cra: sidebar key ring on")
        }
    }

    /// A key while the ring is up; true when it took it. A shortcut goes on to the window's keys
    /// and the ring ends after it (unless it was Reveal Tab, which ends it itself).
    private func keyRingTakes(_ key: SidebarKeyRing.Key) -> Bool {
        switch SidebarKeyRing.outcome(of: key, at: sidebar.keyRing, in: sidebar.keyRingStops) {
        case .ring(let stop):
            sidebar.keyRing = stop
        case .choose(let stop):
            chooseKeyRing(stop)
        case .end:
            endKeyRing(focusPage: true)
        case .type(let text):
            endKeyRing(focusPage: false)
            openCommandBar(.newTab, query: text)
        case .keep:
            break
        case .pass:
            _ = try? dispatcher.tryEnqueue { [weak self] in self?.endKeyRing(focusPage: false) }
            return false
        }
        return true
    }

    /// Enter: the ringed row opens as a click on it would. A folder opens or closes and keeps the
    /// ring; New Tab opens the command bar.
    private func chooseKeyRing(_ stop: SidebarKeyRing.Stop) {
        guard case .item(let id) = stop else {
            endKeyRing(focusPage: false)
            openCommandBar(.newTab)
            return
        }
        guard let item = store.item(id) else { return endKeyRing(focusPage: true) }
        if item.isFolder {
            store.setExpanded(id, !store.isExpanded(id, window: windowID), window: windowID)
            return
        }
        let tab = item.isSplit
            ? item.split?.focusTabID.flatMap { item.children.contains($0) ? $0 : nil } ?? store.children(of: id).first(where: \.isTab)?.id
            : id
        endKeyRing(focusPage: false)
        if let tab, !store.openDraggedOutFavorite(tab, window: windowID) {
            store.selectTab(tab, window: windowID)
        }
        _ = try? dispatcher.tryEnqueue { [weak self] in self?.focusContent() }
    }

    /// The ring goes; `focusPage` gives the keys back to the page.
    private func endKeyRing(focusPage: Bool) {
        guard sidebar.keyRing != nil else { return }
        sidebar.keyRing = nil
        showAddress(shownAddress)
        print("Cra: sidebar key ring off")
        if focusPage { focusContent() }
    }

    private func revealSelectedTab() {
        guard let id = store.selectedTabID(window: windowID) else { return }
        store.revealInSidebar(store.splitContaining(id)?.id ?? id, window: windowID)
        closeLibrary()
    }

    /// Arc's View ▸ Expand Current Split: the pane takes the window and the others keep the
    /// minimum width, stored as the split's width factors like a divider drag
    /// (SplitPaneLayout.expanding). A divider drag brings the panes back.
    private func expandSplitPane(_ id: UUID) {
        guard let split = store.splitContaining(id) else { return }
        let factors = SplitPaneLayout.expanding(id, in: store.paneTabIDs(for: id))
        store.setSplitWidthFactors(split.id, factors.mapValues { Double($0) })
    }

    /// Arc's "Open in Split View" on a sidebar tab: it joins the open tab in a split (a new one
    /// in its place, or the open split), as the Mac's openTabInSplit does.
    func openInSplitView(_ id: UUID) {
        guard let current = store.selectedTabID(window: windowID), current != id, store.item(current)?.isEmptyTab == false else { return }
        if store.paneTabIDs(for: current).contains(id) {
            store.selectTab(id, window: windowID)
            return
        }
        guard store.canAddPane(to: current) else {
            showToast(L10n.tr("Cannot Add New Pane"))
            return
        }
        store.joinSplit(id, with: current, window: windowID)
    }

    /// Switch to Next / Previous Split View.
    private func cycleSplitPane(_ delta: Int) {
        guard let current = store.selectedTabID(window: windowID),
              let next = SplitPaneLayout.pane(delta, from: current, in: store.paneTabIDs(for: current)) else { return }
        store.selectTab(next, window: windowID)
    }

    /// Lays the panes out in the page area with CraCore's SplitPaneLayout (in DIPs, y down) and
    /// moves their pages there.
    private func layoutPanes() {
        guard let window, !closing else { return }
        let area = window.contentFrame, scale = window.scale
        let split = paneIDs.first.flatMap { store.splitContaining($0) }
        paneOrientation = split?.split?.orientation ?? .horizontal
        let geometry = paneGeometry()
        if let drag = paneMove, drag.split != split?.id || drag.geometry != geometry || drag.move.children != split?.children {
            paneMove = nil
            removeSplitDropOverlay()
        }
        let preview = paneMove.flatMap { $0.move.preview(from: $0.data, in: geometry) }
        var result = preview ?? (paneDrag?.current ?? paneArrangement()).layout(geometry)
        if let slide = paneSlide {
            for (id, frame) in result.frames { result.frames[id] = slide.frame(of: id, to: frame) }
        }
        paneLayoutResult = result
        func pixels(_ r: CGRect) -> PixelRect {
            func px(_ v: CGFloat) -> Int32 { Int32((Double(v) * scale).rounded()) }
            let x0 = px(r.minX), x1 = px(r.maxX), y0 = px(r.minY), y1 = px(r.maxY)
            return PixelRect(x: area.x + x0, y: area.y + y0, width: x1 - x0, height: y1 - y0)
        }
        let cards = result.frames.mapValues(pixels)
        // Each pane of a split has its bar over its page (SplitPaneOptionsMenu.barsShown).
        let bar = SplitPaneOptionsMenu.barsShown(panes: paneIDs.count, fullscreen: false) ? Int32((ToolbarView.height * scale).rounded()) : 0
        paneBarFrames = bar > 0 ? cards.mapValues { PixelRect(x: $0.x, y: $0.y, width: $0.width, height: min(bar, $0.height)) } : [:]
        paneFrames = bar > 0 ? cards.mapValues { c in
            let top = min(bar, c.height)
            return PixelRect(x: c.x, y: c.y + top, width: c.width, height: c.height - top)
        } : cards
        paneGaps = result.gaps.map(pixels)
        // Zap's shelf takes the page's bottom (BoostZap.shelfHeight).
        if let id = zapShelfTab, zapShelf != nil, var frame = paneFrames[id] {
            frame.height -= min(frame.height, Int32((BoostZap.shelfHeight * scale).rounded()))
            paneFrames[id] = frame
        }
        for (id, frame) in paneFrames { pages[id]?.frame = frame }
        placeZapShelf()
        placePaneBars()
        if let drag = paneMove, let i = paneIDs.firstIndex(of: drag.move.pane) {
            if preview != nil { showSplitDropRegion(.replace(index: i)) } else { removeSplitDropOverlay() }
        }
        window.pill = paneDrag.flatMap { drag in
            paneGaps.indices.contains(drag.divider) && result.dividers.indices.contains(drag.divider)
                ? pill(in: paneGaps[drag.divider], axis: result.dividers[drag.divider].axis) : nil
        }
        placeFindBar()
        syncReaders()
        // The home page in the card with nothing to show, at the card's new size.
        syncHomePage(panes: paneIDs)
    }

    /// The page the Boost editor's tools work on: the one in front.
    var boostToolPage: WebPage? { shownPage }
    /// This window, for the picker's menu over its page.
    var boostToolWindow: UInt { hwnd }

    /// The Zap shelf's colours: the bar over the page and the space's theme.
    var zapShelfTones: ZapShelfTones {
        let remembered = store.selectedTab(window: windowID)?.tab?.themeColor
        return ZapShelfTones(theme: store.focusedSpace(window: windowID).theme.resolved(systemDark: WinAppearance.isDark),
                             toolbarHex: ToolbarColor.hex(reported: nil, remembered: remembered))
    }

    /// The Zap shelf under the page in front, which ends above it; nil takes it away.
    func showZapShelf(_ shelf: ZapShelfWin?) {
        zapShelf?.close()
        zapShelf = shelf
        zapShelfTab = shelf == nil ? nil : shownTabID
        layoutPanes()
    }

    private func placeZapShelf() {
        guard let zapShelf, let window else { return }
        guard let id = zapShelfTab, paneIDs.contains(id), let frame = paneFrames[id] else { return zapShelf.place(nil, owner: window) }
        let height = Int32((BoostZap.shelfHeight * window.scale).rounded())
        zapShelf.place(PixelRect(x: frame.x, y: frame.y + frame.height, width: frame.width, height: height), owner: window)
    }

    /// Shows a bar over each pane of a split (none over a lone page, whose bar is the window's).
    private func placePaneBars() {
        guard let window else { return }
        guard !paneBarFrames.isEmpty else {
            hoveredPaneBar = nil
            window.setPaneBars([])
            return
        }
        while paneBars.count < paneIDs.count { paneBars.append(makePaneBar(index: paneBars.count)) }
        let none = PixelRect(x: 0, y: 0, width: 0, height: 0)
        window.setPaneBars(paneIDs.enumerated().map { i, id in (paneBars[i].root, paneBarFrames[id] ?? none) })
        syncPaneBars()
    }

    private func makePaneBar(index: Int) -> ToolbarView {
        let bar = ToolbarView()
        let menu = makeReloadMenu(page: { [weak self] in
            guard let self, self.paneIDs.indices.contains(index) else { return nil }
            return self.pages[self.paneIDs[index]]
        })
        paneReloadMenus.append(menu)
        bar.reloadMenu = menu.menu
        bar.onKey = { [weak self] key in self?.barKey(key) ?? false }
        bar.switcherIsOpen = { [weak self] in self?.tabSwitcher?.isOpen == true }
        bar.onHover = { [weak self] over in
            guard let self else { return }
            if over { self.hoveredPaneBar = index } else if self.hoveredPaneBar == index { self.hoveredPaneBar = nil }
            self.syncPaneBars()
        }
        bar.onReloadDuplicate = { [weak self] select in
            guard let self, self.paneIDs.indices.contains(index) else { return }
            self.duplicateFromReload(self.paneIDs[index], select: select)
        }
        bar.onAction = { [weak self] action in self?.paneBarAction(action, index: index) }
        // An edit in place is the pane's own: it takes the focus first, as the Mac's does.
        bar.onEditBegan = { [weak self] in
            guard let self, self.paneIDs.indices.contains(index) else { return }
            if self.store.selectedTabID(window: self.windowID) != self.paneIDs[index] {
                self.store.selectTab(self.paneIDs[index], window: self.windowID)
                self.refresh()
            }
            self.window?.focusPaneBar(index)
        }
        bar.onEditEnded = { [weak self] in self?.focusContent() }
        bar.onCommit = { [weak self] typed in self?.loadTypedInPlace(typed) }
        bar.onPaneDrag = { [weak self] phase in self?.paneBarDrag(phase, index: index) }
        return bar
    }

    /// Each pane's bar for its own tab: the focused one carries all its controls, the others Arc's
    /// essentials until the pointer is over them (ToolbarComposition with `inSplit`).
    private func syncPaneBars() {
        guard !paneBarFrames.isEmpty else { return }
        let selected = store.selectedTabID(window: windowID)
        for (i, id) in paneIDs.enumerated() where i < paneBars.count {
            var state = ToolbarView.State()
            state.kind = .emptyPane
            if let item = store.item(id), let t = item.tab, !item.isEmptyTab {
                state.kind = .normal
                state.url = t.url
                state.ignoresCache = store.settings.refreshesIgnoringCache(url: t.url)
                state.developerMode = store.settings.isDeveloperMode(url: t.url)
                state.pageKey = item.id.uuidString
                state.easelTitle = item.displayTitle
                state.themeColor = ToolbarColor.hex(reported: nil, remembered: t.themeColor)
            }
            if let page = pages[id] {
                state.canGoBack = canGoBackInSaved(page) || store.backStep(id, canGoBack: page.canGoBack) != .none
                state.canGoForward = page.canGoForward || canGoForwardInSaved(page)
                state.isLoading = page.isLoading
            }
            state.sidebarVisible = sidebarDocked
            state.sidebarSide = store.settings.sidebarSide
            state.showFullURL = store.settings.toolbarShowsFullURL
            (state.ground, state.groundDark) = (sidebar.palette.top, sidebar.palette.isDark)
            state.editInPlace = store.settings.editAddressInPlace
            state.inSplit = true
            state.focusedPane = selected == id
            state.hovered = hoveredPaneBar == i
            paneBars[i].show(state)
        }
    }

    /// A click on a pane's bar acts on that pane: it takes the focus first, as Arc's bar does.
    private func paneBarAction(_ action: String, index: Int) {
        guard paneIDs.indices.contains(index) else { return }
        let id = paneIDs[index]
        if action == "closeSplitPane" { return closeSplitPane(id) }
        if store.selectedTabID(window: windowID) != id {
            store.selectTab(id, window: windowID)
            refresh()
        }
        switch action {
        case "splitOptions": showSplitOptions(for: id, from: paneBars[index].splitOptions)
        case "siteControls": toggleSiteControlCenter()
        case "toggleFullURL": store.settings.toolbarShowsFullURL.toggle()
        case "toggleAutoHideToolbar": store.settings.autoHideToolbar.toggle()
        case "stop": pages[id]?.stopLoading()
        default: _ = perform(action)
        }
    }

    /// Arc's Split View Options (SplitPaneOptionsMenu), for the pane whose bar it hangs from.
    private func showSplitOptions(for id: UUID, from anchor: Button?) {
        guard let anchor else { return }
        let menu = MenuFlyout()
        // Links ▸ "Stack panes in a split" (not in Arc): the layouts first, this pane the big one in a main layout,
        // the split's own checked (the Mac's SplitLayoutMenu).
        if store.settings.splitStacks, let split = store.splitContaining(id), split.children.count >= 2 {
            let n = split.children.count
            let current = SplitLayoutPreset.current(ids: split.children, orientation: split.split?.orientation ?? .horizontal,
                                                    stacks: split.split?.stacks)
            let header = MenuFlyoutItem()
            header.text = "Layout"
            header.isEnabled = false
            menu.items.append(header)
            for preset in SplitLayoutPreset.presets(panes: n) {
                let item = ToggleMenuFlyoutItem()
                item.text = preset.title(panes: n)
                item.isChecked = preset == current
                item.click.addHandler { [weak self] _, _ in _ = self?.store.applySplitLayout(preset, main: id) }
                menu.items.append(item)
            }
            menu.items.append(MenuFlyoutSeparator())
        }
        for (position, entry) in SplitPaneOptionsMenu.entries.enumerated() {
            guard let entry else {
                menu.items.append(MenuFlyoutSeparator())
                continue
            }
            // Swap Panes, or Swap With ▸ for more than two (#1417), after Separate Tab from Split as on the Mac.
            if position == 1, let swap = swapMenuItem(for: id) { menu.items.append(swap) }
            menu.items.append(UI.menuItem(entry.title, action: entry.action) { [weak self] in
                guard let self else { return }
                switch entry.action {
                case "separateFromSplit": self.store.separateFromSplit(id)
                case "closeSplitPane": self.closeSplitPane(id)
                default: _ = self.perform(entry.action)
                }
            })
        }
        splitOptionsMenu = menu
        try? menu.showAt(anchor)
    }

    /// The pane menu's Swap Panes (a split of two) or Swap With ▸ the other panes (SplitPaneSwap.menuEntry).
    private func swapMenuItem(for id: UUID) -> MenuFlyoutItemBase? {
        switch SplitPaneSwap.menuEntry(pane: id, children: store.splitContaining(id)?.children ?? []) {
        case .swap(let other)?:
            return UI.menuItem(SplitPaneSwap.swapTitle) { [weak self] in self?.swapSplitPanes(id, other) }
        case .swapWith(let others)?:
            let sub = MenuFlyoutSubItem()
            sub.text = SplitPaneSwap.swapWithTitle
            for other in others {
                let title = store.item(other)?.displayTitle ?? ""
                sub.items.append(UI.menuItem(title.isEmpty ? "Untitled" : title) { [weak self] in self?.swapSplitPanes(id, other) })
            }
            return sub
        case nil:
            return nil
        }
    }

    /// Two panes trade places (#1417); the focused pane stays focused, now in the other place.
    private func swapSplitPanes(_ a: UUID, _ b: UUID) {
        guard store.swapSplitPanes(a, b) else { return }
        refresh()
    }

    private func panePoint() -> CGPoint? {
        guard let window, let host = HWND(bitPattern: hwnd) else { return nil }
        var p = POINT()
        guard GetCursorPos(&p), ScreenToClient(host, &p) else { return nil }
        let area = window.contentFrame
        return CGPoint(x: Double(p.x - area.x) / window.scale, y: Double(p.y - area.y) / window.scale)
    }

    private func paneBarDrag(_ phase: ToolbarView.PaneDrag, index: Int) {
        switch phase {
        case .began:
            guard paneIDs.count >= 2, paneIDs.indices.contains(index), let point = panePoint() else { return }
            let id = paneIDs[index]
            if store.selectedTabID(window: windowID) != id {
                store.selectTab(id, window: windowID)
                refresh()
            }
            guard let split = store.splitContaining(id), split.children == paneIDs, let data = split.split else { return }
            stopPaneSlide()
            let geometry = paneGeometry()
            guard let move = SplitPaneMove(pane: id, data: data, geometry: geometry, stacking: store.settings.splitStacks,
                                           grid: store.settings.splitGrid, start: point) else { return }
            paneMove = (split.id, move, geometry, data)
        case .moved:
            guard var drag = paneMove, let point = panePoint() else { return }
            let changed = drag.move.move(to: point, in: drag.geometry)
            paneMove = drag
            if changed {
                startPaneSlide()
                layoutPanes()
            }
        case .ended:
            finishPaneMove(commit: true)
        case .cancelled:
            finishPaneMove(commit: false)
        }
    }

    private func finishPaneMove(commit: Bool) {
        guard var drag = paneMove else { return }
        paneMove = nil
        removeSplitDropOverlay()
        if commit, let point = panePoint(), drag.geometry == paneGeometry(),
           let split = store.item(drag.split), split.children == drag.move.children, let data = split.split,
           data.orientation == drag.data.orientation, data.stacks == drag.data.stacks,
           data.widthFactors == drag.data.widthFactors, data.grid == drag.data.grid {
            _ = drag.move.move(to: point, in: drag.geometry)
            if let drop = drag.move.result(from: data),
               store.rearrangeSplit(split.id, children: drop.children, layout: drop.data) {
                refresh()
                return
            }
        }
        startPaneSlide()
        layoutPanes()
    }

    private func cancelPaneMove(_ key: KeyPress) -> Bool {
        guard paneMove != nil, key.keyCode == 0x1B else { return false }
        finishPaneMove(commit: false)
        return true
    }

    private func startPaneSlide() {
        guard !WinAppearance.reduceMotion, !paneLayoutResult.frames.isEmpty else { return stopPaneSlide() }
        if paneSlideTimer == nil {
            guard let timer = try? dispatcher.createTimer() else { return }
            timer.interval = TimeSpan(duration: 160_000)
            timer.isRepeating = true
            timer.tick.addHandler { [weak self] _, _ in
                guard let self else { return }
                if self.paneSlide?.advance(toFrame: ProcessInfo.processInfo.systemUptime, interval: 0.016) != true {
                    self.stopPaneSlide()
                }
                self.layoutPanes()
            }
            paneSlideTimer = timer
        }
        paneSlide = SplitPaneSlide(from: paneLayoutResult.frames, started: ProcessInfo.processInfo.systemUptime)
        try? paneSlideTimer?.start()
    }

    private func stopPaneSlide() {
        try? paneSlideTimer?.stop()
        paneSlide = nil
    }

    /// The split on screen as it shows (CraCore's SplitArrangement: a row, Links ▸ "Show four panes as
    /// a grid", or Links ▸ "Stack panes in a split"), from its stored sizes.
    private func paneArrangement() -> SplitArrangement {
        let split = paneIDs.first.flatMap { store.splitContaining($0) }
        return SplitArrangement.of(ids: paneIDs, split: split?.split, grid: store.settings.splitGrid, stacks: store.settings.splitStacks)
    }

    /// The page area in DIPs, y down, for laying out the panes.
    private func paneGeometry(flipped: Bool = true) -> SplitArrangement.Geometry {
        let area = window.contentFrame, scale = window.scale
        return SplitArrangement.Geometry(ids: paneIDs, orientation: paneOrientation,
                                         size: CGSize(width: Double(area.width) / scale, height: Double(area.height) / scale),
                                         scale: CGFloat(scale), flipped: flipped)
    }

    /// The divider's pill while it is dragged (SplitDraggerHandleView.Style): 4 × 36 DIPs, centred.
    /// `axis`: the divider's own (a grid's and a stack's run both ways).
    private func pill(in gap: PixelRect, axis: SplitOrientation) -> PixelRect {
        let thick = Int32((4 * window.scale).rounded()), long = Int32((36 * window.scale).rounded())
        return axis == .horizontal
            ? PixelRect(x: gap.x + (gap.width - thick) / 2, y: gap.y + (gap.height - long) / 2, width: thick, height: long)
            : PixelRect(x: gap.x + (gap.width - long) / 2, y: gap.y + (gap.height - thick) / 2, width: long, height: thick)
    }

    /// The divider under a client point, in pixels, with Arc's hit outset.
    private func divider(x: Int32, y: Int32) -> Int? {
        let scale = window.scale, area = window.contentFrame
        return paneLayoutResult.divider(at: CGPoint(x: Double(x - area.x) / scale, y: Double(y - area.y) / scale))
    }

    private func paneCursor(x: Int32, y: Int32) -> HostCursor? {
        guard let index = paneDrag?.divider ?? divider(x: x, y: y), paneLayoutResult.dividers.indices.contains(index) else { return nil }
        return paneLayoutResult.dividers[index].axis == .horizontal ? .resizeLeftRight : .resizeUpDown
    }

    /// Presses on the page area that no page covers: a divider drags (a double-click makes the
    /// panes equal again), an empty pane asks for its address.
    private func handlePaneMouse(_ event: HostMouseEvent) {
        switch event {
        case .down(let x, let y, let clicks):
            if let index = divider(x: x, y: y), let split = paneIDs.first.flatMap({ store.splitContaining($0) }) {
                let arrangement = paneArrangement()
                if clicks == 2 {
                    paneDrag = nil
                    if let reset = arrangement.dragging(divider: index, by: nil, in: paneGeometry()) {
                        startPaneSlide()
                        store.saveSplitArrangement(split.id, reset.arrangement)
                        layoutPanes()
                    }
                    return
                }
                stopPaneSlide()
                paneDrag = (divider: index, x: x, y: y, start: arrangement, current: arrangement)
                layoutPanes()
            } else if let id = paneIDs.first(where: { paneFrames[$0].map { Self.contains($0, x: x, y: y) } == true }), pages[id] == nil {
                if store.selectedTabID(window: windowID) == id { openCommandBar(.editURL) } else { store.selectTab(id, window: windowID) }
            }
        case .move(let x, let y):
            guard let drag = paneDrag, paneLayoutResult.dividers.indices.contains(drag.divider) else { return }
            // Along the divider's own axis; down is a vertical divider's positive way (y down, SplitArrangement).
            let axis = paneLayoutResult.dividers[drag.divider].axis
            let delta = axis == .horizontal ? Double(x - drag.x) : Double(y - drag.y)
            guard let moved = drag.start.dragging(divider: drag.divider, by: CGFloat(delta / window.scale), in: paneGeometry()) else { return }
            paneDrag?.current = moved.arrangement
            layoutPanes()
        case .cancelled:
            if paneDrag != nil {
                paneDrag = nil
                layoutPanes()
            }
        case .up:
            guard let drag = paneDrag else { return }
            paneDrag = nil
            if let split = paneIDs.first.flatMap({ store.splitContaining($0) }) {
                store.saveSplitArrangement(split.id, drag.current)
            }
            layoutPanes()
        }
    }

    private static func contains(_ r: PixelRect, x: Int32, y: Int32) -> Bool {
        x >= r.x && x < r.x + r.width && y >= r.y && y < r.y + r.height
    }

    /// The page area's own colour (between panes, in an empty pane) is the sidebar's.
    /// The sidebar shows its slice of Arc's window gradient (45° from the window's top left, #669),
    /// so it follows the window's size and the column's place in it.
    /// The space's grain over the column (#1293's textures), as strong as the Mac draws it: black over a light theme
    /// for its multiply, white over a dark one for its screen (ThemeGrain). None below one 8-bit step.
    private func paintGrain() {
        let theme = store.focusedSpace(window: windowID).theme
        let dark = sidebar.palette.isDark
        guard let opacity = ThemeGrain.opacity(noise: theme.resolved(systemDark: WinAppearance.isDark).noise,
                                               texture: theme.texture, isDark: dark) else {
            grainImage.visibility = .collapsed
            grainImage.source = nil
            grainKey = nil
            return
        }
        let scale = window.scale
        // Grown only, in steps, so dragging the window or the column's edge doesn't make it again each frame.
        func step(_ v: Int, _ by: Int) -> Int { (v + by - 1) / by * by }
        let width = step(Int(((max(tabSidebarWidth, Double(sidebarPanel.actualWidth)) + 20) * scale).rounded(.up)), 128)
        let height = step(Int(window.appWindow.clientSize.height), 256)
        if let k = grainKey, k.texture == theme.texture, k.dark == dark, k.opacity == opacity, k.scale == scale,
           k.width >= width, k.height >= height { return }
        let w = max(width, grainKey?.width ?? 0), h = max(height, grainKey?.height ?? 0)
        let bgra = ThemeGrain.layer(theme.texture, width: w, height: h, scale: scale, opacity: opacity, isDark: dark)
        guard let bitmap = Pixels(width: w, height: h, bgra: bgra).bitmap() else { return }
        grainKey = (theme.texture, dark, opacity, scale, w, h)
        grainImage.source = bitmap
        grainImage.width = Double(w) / scale
        grainImage.height = Double(h) / scale
        grainImage.visibility = .visible
    }

    private func paintSidebarGradient() {
        paintGrain()
        let scale = window.scale, size = window.appWindow.clientSize, origin = window.columnOrigin
        let key = [size.width, size.height, origin.x, origin.y].map(Double.init) + [scale]
        // Mid-switch, the colours on their way from the last space's to this one's (slideTick).
        let colors = slide.map { SpaceSwitchSlide.colors($0.from, sidebar.palette.colors, blend: $0.blend) } ?? sidebar.palette.colors
        paintThemeOverlay(key: key, height: Double(size.height) / scale, originY: Double(origin.y) / scale)
        guard key != gradientKey || colors != gradientColors else { return }
        gradientKey = key
        gradientColors = colors
        sidebarPanel.background = sidebar.palette.windowFill(width: Double(size.width) / scale, height: Double(size.height) / scale,
                                                             originX: Double(origin.x) / scale, originY: Double(origin.y) / scale,
                                                             colors: colors)
    }

    /// A three-colour theme's third colour from the window's top down over the column (#1581, the Mac's
    /// overlay layer). Mid-switch it fades in with the new space's gradient.
    private func paintThemeOverlay(key: [Double], height: Double, originY: Double) {
        guard let overlay = sidebar.palette.overlay else {
            themeOverlay.visibility = .collapsed
            themeOverlay.background = nil
            overlayKey = []
            return
        }
        themeOverlay.opacity = slide?.blend ?? 1
        let c = overlay.color
        let k = key + [c.r, c.g, c.b] + overlay.opacities
        themeOverlay.visibility = .visible
        guard k != overlayKey else { return }
        overlayKey = k
        themeOverlay.background = sidebar.palette.windowOverlay(height: height, originY: originY)
    }

    /// A switch to another space slides its part of the sidebar in from its side of the dock on Arc's
    /// spring while the gradient cross-fades (SpaceSwitchSlide, the Mac's pager). Called after each
    /// drawing with the space it drew.
    private func slideIfSwitched(to space: UUID) {
        defer { slidSpace = space }
        guard let last = slidSpace, last != space, let from = lastDrawnColors else { return }
        let order = store.pagedSpaces(window: windowID).map(\.id)
        let direction = SpaceSwitchSlide.direction(from: order.firstIndex(of: last), to: order.firstIndex(of: space))
        guard direction != 0, !WinAppearance.reduceMotion else { return }
        // A switch mid-slide starts from the colours shown now.
        let shown = slide.map { SpaceSwitchSlide.colors($0.from, from, blend: $0.blend) } ?? from
        slide = (from: shown, direction: Double(direction), started: ProcessInfo.processInfo.systemUptime, blend: 0)
        sidebar.slideSpace(offset: Double(direction))
        paintSidebarGradient()
        if slideTimer == nil, let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil {
            slideTimer = try? queue.createTimer()
            slideTimer?.interval = TimeSpan(duration: 160_000)  // 16 ms
            slideTimer?.isRepeating = true
            slideTimer?.tick.addHandler { [weak self] _, _ in self?.slideTick() }
        }
        try? slideTimer?.start()
    }

    private func slideTick() {
        guard var s = slide, !closing else {
            try? slideTimer?.stop()
            return
        }
        let width = sidebarPanel.actualWidth
        let f = SpaceSwitchSlide.frame(at: ProcessInfo.processInfo.systemUptime - s.started, width: width)
        if f.done {
            slide = nil
            try? slideTimer?.stop()
            sidebar.slideSpace(offset: 0)
        } else {
            s.blend = f.blend
            slide = s
            sidebar.slideSpace(offset: f.offset * s.direction)
        }
        paintSidebarGradient()
    }

    /// The sidebar's top colour, as its palette draws it (SidebarSurface over SidebarMaterialFill's grey).
    private static func paneColor(_ palette: SidebarPalette) -> HostColor {
        func byte(_ v: Double) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }
        return HostColor(r: byte(palette.top.r), g: byte(palette.top.g), b: byte(palette.top.b))
    }

    private func applyPaneColors(_ theme: SpaceTheme) {
        let fill = Self.paneColor(sidebar.palette)
        window.background = fill
        window.pillColor = fill.blended(with: sidebar.palette.isDark ? HostColor(r: 255, g: 255, b: 255) : HostColor(r: 0, g: 0, b: 0), alpha: 0.45)
    }

    // MARK: Permissions

    private func makePermissionPrompt() {
        permissionPrompt.onAnswer = { [weak self] allowed in self?.answerPermission(allowed) }
        do {
            permissionWindow = try FloatingWindow(owner: window, content: permissionPrompt.root)
            // Alt+F4 on the prompt blocks, as closing the Mac's sheet would.
            permissionWindow?.onClose = { [weak self] in self?.answerPermission(false) }
        } catch {
            print("The permission prompt's window could not be made: \(error)")
        }
    }

    /// The tabs on screen changed, or a card went: a card whose page went behind steps aside
    /// (unanswered, first in line again) and the oldest request whose page is on screen asks.
    /// A page that closed has no say any more. True when a card is up.
    @discardableResult private func askNextPermission() -> Bool {
        let dead = permissions.remove { $0.page.page == nil || $0.page.page?.isClosed == true }
        let change = permissions.tabsChanged { $0.page.page?.isVisible == true }
        if dead.wasAsking || change.aside != nil { permissionWindow?.hide() }
        if change.next != nil { showAskingPermission() }
        return permissions.asking != nil
    }

    /// The asking request's question over the page.
    private func showAskingPermission() {
        guard let request = permissions.asking, let permissionWindow, !closing else {
            permissionWindow?.hide()
            return
        }
        permissionHeight = permissionPrompt.show(origin: request.origin, kinds: UInt(request.kinds.rawValue),
                                                 dark: store.focusedSpace(window: windowID).theme.isDark)
        placePermissionPrompt()
        permissionWindow.show { [weak self] in self?.permissionPrompt.focus() }
    }

    private func answerPermission(_ allowed: Bool) {
        guard let request = permissions.finish() else { return }
        request.answer(allowed)
        permissionWindow?.hide()
        if !askNextPermission() {
            if let window = HWND(bitPattern: hwnd) { _ = SetForegroundWindow(window) }
            focusContent()
        }
    }

    /// Centred over the page area, 12 DIPs below its top (where the Mac's sheet drops from).
    private func placePermissionPrompt() {
        guard let permissionWindow, permissions.asking != nil, let window else { return }
        window.placePermission(permissionWindow, height: permissionHeight)
    }

    // MARK: Profiles

    private func makeProfileDialog() {
        profileDialog.onCreate = { [weak self] name, spaces in
            self?.store.createProfile(name: name, forSpaces: spaces)
            self?.hideProfileDialog()
        }
        profileDialog.onChange = { [weak self] space, profile in
            self?.store.setProfile(profile, forSpace: space)
            self?.hideProfileDialog()
        }
        profileDialog.onCancel = { [weak self] in self?.hideProfileDialog() }
        profileDialog.onResize = { [weak self] height in
            self?.profileDialogHeight = height
            self?.placeProfileDialog()
        }
        do {
            profileWindow = try FloatingWindow(owner: window, content: profileDialog.root)
            // Alt+F4 on the dialog cancels it.
            profileWindow?.onClose = { [weak self] in self?.hideProfileDialog() }
        } catch {
            print("The profile dialog's window could not be made: \(error)")
        }
    }

    /// Create a new Profile (Set Profile ▸ New Profile…, Settings ▸ Profiles ▸ Create Profile…),
    /// with `ticked` spaces chosen on its second step.
    func showNewProfile(ticked: Set<UUID>) {
        guard !closing else { return }
        profileDialogHeight = profileDialog.showNew(spaces: store.profileSpaces, ticked: ticked)
        presentProfileDialog()
    }

    /// Spaces ▸ Change Profile for the space.
    func showChangeProfile(forSpace id: UUID) {
        guard !closing, let space = store.space(id), !store.isIncognito(space: id) else { return }
        profileDialogHeight = profileDialog.showChange(space: space, profiles: store.profiles, defaultName: store.profileName(nil), spaces: store.profileSpaces)
        presentProfileDialog()
    }

    /// After the event that asked for it (a menu item, a key), as the command bar opens.
    private func presentProfileDialog() {
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, let profileWindow = self.profileWindow, !self.closing else { return }
            self.placeProfileDialog()
            profileWindow.show { [weak self] in self?.profileDialog.focus() }
        }
    }

    private func hideProfileDialog() {
        guard profileWindow?.isVisible == true else { return }
        profileWindow?.hide()
        if let window = HWND(bitPattern: hwnd) { _ = SetForegroundWindow(window) }
        focusContent()
    }

    /// Centred on the window, as Arc's card is.
    private func placeProfileDialog() {
        guard let profileWindow, let window else { return }
        let scale = window.scale
        let position = window.appWindow.position, size = window.appWindow.size
        let width = (ProfileDialogView.width * scale).rounded(), height = (profileDialogHeight * scale).rounded()
        let left = Double(position.x) + (Double(size.width) - width) / 2
        let top = Double(position.y) + max(0, (Double(size.height) - height) / 2)
        profileWindow.place(origin: PointInt32(x: Int32(left.rounded()), y: Int32(top.rounded())),
                            size: SizeInt32(width: Int32(width), height: Int32(height)))
    }

    // MARK: Quit

    /// Shows `dialog` as Arc's dialog sheet centred on the window; `answer` gets the button
    /// pressed, or stay for Escape, Alt+F4 on the card and the window going first.
    func askToQuit(_ dialog: QuitDialog, answer: @escaping (QuitDialog.Answer) -> Void) {
        guard !closing, quitSheet == nil else { return answer(.stay) }
        let sheet = AppDialog(title: dialog.title, message: dialog.message ?? "", actions: dialog.actions)
        quitSheet = sheet
        print("Cra: quit asks: \(dialog.title)")
        // After the key or click that asked, as the profile dialog shows.
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { self?.quitSheet = nil; return answer(.stay) }
            sheet.present(over: self.window) { [weak self] picked in
                guard let self else { return answer(dialog.answer(picked: picked)) }
                self.quitSheet = nil
                let picked = dialog.answer(picked: picked)
                if let window = HWND(bitPattern: self.hwnd) { _ = SetForegroundWindow(window) }
                if picked == .stay { self.focusContent() }
                answer(picked)
            }
        }
    }

    // MARK: Import

    private func makeImportDialog() {
        importDialog.onImport = { [weak self] source, plan, credentials, extensions in
            self?.runImport(source, plan: plan, credentials: credentials, extensions: extensions)
        }
        importDialog.onBookmarksFile = { [weak self] in
            guard let self else { return }
            self.showImportOutcome(self.importBookmarksFile(owner: self.importWindow?.hwnd ?? self.hwnd))
        }
        // A dispatcher turn later: hidden inside Done's press, the button took the keyboard focus after it, in the
        // hidden window, so Ctrl+L and the rest did nothing until a click (PC test, 18 Dec 2026).
        importDialog.onCancel = { [weak self] in
            _ = try? self?.dispatcher.tryEnqueue { [weak self] in self?.hideImportDialog() }
        }
        importDialog.extensionsOf = { [weak self] source in self?.importableExtensions(source) ?? ([], []) }
        importDialog.onHeightChange = { [weak self] height in
            self?.importDialogHeight = height
            self?.placeImportDialog()
        }
        do {
            importWindow = try FloatingWindow(owner: window, content: importDialog.root)
            importWindow?.onClose = { [weak self] in self?.hideImportDialog() }
        } catch {
            print("The import dialog's window could not be made: \(error)")
        }
    }

    /// Import from Another Browser…: the browsers with data on this PC.
    func showImportDialog() {
        guard !closing else { return }
        let folders = WindowsImportSource.Folders(environment: ProcessInfo.processInfo.environment)
        let sources = folders.map { f in WindowsImportSource.available(in: f).map { (source: $0, profiles: $0.profiles(in: f)) } } ?? []
        importDialogHeight = importDialog.show(sources)
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, let importWindow = self.importWindow, !self.closing else { return }
            self.placeImportDialog()
            importWindow.show { [weak self] in self?.importDialog.focus() }
        }
    }

    /// Adds the browser's plan to the sidebar, shows its first space and says what came over.
    /// With `credentials`, its passwords and sign-ins are staged for the next launch, and
    /// `extensions` are copied into Cra's folder. The card stays up with Done to say what came
    /// over, as the Mac's progress step does. With nothing but the sidebar it used to close and
    /// leave a toast, which went unseen (PR #43's PC test saw no result at all).
    private func runImport(_ source: WindowsImportSource, plan: ImportPlan, credentials: Bool, extensions: [ExtensionImport.Candidate] = []) {
        showImportOutcome(importData(source, plan: plan, credentials: credentials, extensions: extensions))
    }

    private func showImportOutcome(_ outcome: OnboardingView.ImportOutcome) {
        switch outcome {
        case .cancelled:
            importDialog.focus()
        case .failed(let error):
            hideImportDialog()
            showToast(error)
        case .done(let summary, let words):
            importDialogHeight = importDialog.showResult(title: summary, lines: words.map { [$0] } ?? [])
            placeImportDialog()
            importDialog.focus()
        }
    }

    /// The import itself, for Import from Another Browser and the onboarding: the plan into the
    /// sidebar (its first space shown), with `credentials` the passwords and sign-ins staged, and
    /// `extensions` copied into Cra's Extensions folder (as Extensions/<id>, loaded from the next start).
    private func importData(_ source: WindowsImportSource, plan: ImportPlan, credentials: Bool,
                            extensions: [ExtensionImport.Candidate] = []) -> OnboardingView.ImportOutcome {
        guard let folders = WindowsImportSource.Folders(environment: ProcessInfo.processInfo.environment) else {
            return .failed("Could not import from \(source.name)")
        }
        let result = applyImportPlan(plan, includeArchive: true, includeSettings: source.kind == .arc)
        store.importTypedHistory(from: source, in: folders, sources: result.historySources, dispatcher: dispatcher)
        let summary = result.summary(from: source.name)
        let profiles = result.profiles
        let adopted = WinBoosts.shared.adopt(plan.boosts)
        var report = CredentialImportReport()
        if credentials, let userData = source.userData(in: folders) {
            let read = CredentialImport.read(userData: userData, profiles: source.profiles(in: folders))
            report = read.report
            if !CredentialImport.stage(read.credentials, profiles: profiles) { report.failed = true }
        }
        var copied = 0, failed: [String] = []
        for e in extensions {
            do {
                try ExtensionImport.copy(e.folder, id: e.id, into: WinPaths.extensions)
                copied += 1
            } catch {
                print("import: \(e.id) couldn't be copied: \(error)")
                failed.append(e.name)
            }
        }
        if copied > 0 { ExtensionList.shared.needsRestart = true }
        // The source browser's toolbar pins, after the extensions are in (as on the Mac).
        if let userData = source.userData(in: folders) { ExtensionPins.shared.seedImport(userData: userData, map: profiles) }
        let boosts = adopted == 0 ? nil : "\(adopted) Boost\(adopted == 1 ? "" : "s") imported."
        let details = [boosts, report.summary(from: source.name), ExtensionImport.summary(imported: copied, failed: failed)].compactMap { $0 }
        return .done(summary: summary, credentials: details.isEmpty ? nil : details.joined(separator: " "))
    }

    /// A successful file read uses the same apply/focus path as profile import. Cancel and
    /// invalid files never apply a plan, create a space or report success.
    private func importBookmarksFile(owner: UInt) -> OnboardingView.ImportOutcome {
        do {
            guard let plan = try BookmarksFileImport.readSelection(WinShell.pickBookmarksFile(owner: owner)) else { return .cancelled }
            let result = applyImportPlan(plan, includeArchive: false, includeSettings: false)
            let skipped = result.report[.tabs].skipped.count
            let detail = skipped == 0 ? nil : "\(skipped) bookmark\(skipped == 1 ? " was" : "s were") left out."
            return .done(summary: result.summary(from: plan.source), credentials: detail)
        } catch {
            return .failed((error as? LocalizedError)?.errorDescription ?? "Could not import the bookmarks file.")
        }
    }

    private func applyImportPlan(_ plan: ImportPlan, includeArchive: Bool, includeSettings: Bool) -> SidebarStore.ImportResult {
        let result = store.apply(plan, includeArchive: includeArchive, includeSettings: includeSettings, favicons: Favicons.folder)
        if let first = result.spaceIDs.first { store.focusSpace(first, window: windowID) }
        return result
    }

    /// The browser's extensions, and the IDs Cra has already, for the import's extensions page.
    private func importableExtensions(_ source: WindowsImportSource) -> (candidates: [ExtensionImport.Candidate], installed: Set<String>) {
        guard let folders = WindowsImportSource.Folders(environment: ProcessInfo.processInfo.environment),
              let userData = source.userData(in: folders) else { return ([], []) }
        return (ExtensionImport.candidates(inUserData: userData), installedExtensionIDs())
    }

    /// Every extension ID Cra has: installed in any of its profiles (turned off too), or waiting in
    /// its Extensions folder for the next start.
    private func installedExtensionIDs() -> Set<String> {
        let paths: [String?] = [nil] + store.profiles.map { store.profilePath(profile: $0.id) }
        var ids = Set(ExtensionFolders.loadable(in: WinPaths.extensions).map(\.lastPathComponent))
        for path in paths {
            for e in ExtensionList.shared.entries(profilePath: path, chromiumCache: store.chromiumCache) { ids.insert(e.id) }
        }
        return ids
    }

    // MARK: Onboarding

    /// The first-run onboarding, on a card over this window (Onboarding.isNeeded decides).
    func showOnboarding() {
        guard !closing, !isIncognito, onboardingWindow == nil else { return }
        let view = OnboardingView()
        let folders = WindowsImportSource.Folders(environment: ProcessInfo.processInfo.environment)
        let sources = folders.map { f in WindowsImportSource.available(in: f).map { OnboardingView.Source(source: $0, profiles: $0.profiles(in: f)) } } ?? []
        view.extensionsOf = { [weak self] source in self?.importableExtensions(source) ?? ([], []) }
        view.importData = { [weak self] source, plan, credentials, extensions in
            guard let self else { return .failed("") }
            let outcome = self.importData(source, plan: plan, credentials: credentials, extensions: extensions)
            // Showing the imported space brings this window forward; the card takes the
            // keyboard back so Return still presses Continue (PR #38's PC test).
            _ = try? self.dispatcher.tryEnqueue { [weak self] in
                guard let self, let window = self.onboardingWindow, window.isVisible else { return }
                window.show { [weak self] in self?.onboarding?.focus() }
            }
            return outcome
        }
        view.importBookmarksFile = { [weak self] in
            guard let self else { return .cancelled }
            let outcome = self.importBookmarksFile(owner: self.onboardingWindow?.hwnd ?? self.hwnd)
            _ = try? self.dispatcher.tryEnqueue { [weak self] in
                guard let self, let window = self.onboardingWindow, window.isVisible else { return }
                window.show { [weak self] in self?.onboarding?.focus() }
            }
            return outcome
        }
        view.pinCandidates = { [weak self] source in
            guard let self else { return (Onboarding.presetPins, []) }
            return OnboardingSites.candidates(source: source, sources: sources, existingHosts: self.favoriteHosts)
        }
        view.pin = { [weak self] picked in
            guard let self, !picked.isEmpty else { return }
            var plan = ImportPlan(source: "Onboarding")
            plan.favorites = picked.map { ImportedItem(customTitle: $0.name, pageTitle: $0.name, url: $0.url) }
            self.store.apply(plan, includeArchive: false, includeSettings: false, favicons: nil)
        }
        view.chooseTheme = { [weak self] i in
            guard let self, SpaceTheme.presets.indices.contains(i) else { return }
            var space = self.store.focusedSpace(window: self.windowID)
            space.theme = SpaceTheme.presets[i]
            self.store.updateSpace(space)
        }
        view.blocking = { [weak self] in self?.store.settings.adBlockingChoice }
        view.setBlocking = { [weak self] level in self?.store.settings.adBlockingChoice = level }
        view.addressBar = { [weak self] in self?.store.settings.addressBarPlacement ?? .sidebar }
        view.setAddressBar = { [weak self] placement in self?.store.settings.addressBarPlacement = placement }
        view.applySystemOptions = { makeDefault, launch in
            if makeDefault && !DefaultBrowser.isDefault && !DefaultBrowser.makeDefault() {
                return "Cra couldn’t register itself with Windows as a browser."
            }
            if let launch, launch != LaunchAtLogin.isEnabled, let error = LaunchAtLogin.set(launch) { return error }
            return nil
        }
        view.finish = { [weak self] in self?.finishOnboarding() }
        do {
            let window = try FloatingWindow(owner: self.window, content: view.root)
            // Alt+F4: put away for now; the next launch shows it again.
            window.onClose = { [weak self] in self?.hideOnboarding() }
            window.setGround(OnboardingTones.ground, rim: OnboardingTones.rim)
            onboardingWindow = window
        } catch {
            print("The onboarding's window could not be made: \(error)")
            return
        }
        onboarding = view
        let flow = Onboarding.windowsFlow(isDefaultBrowser: DefaultBrowser.isDefault, favoriteCount: favoriteHosts.count)
        // Once per PC, before the cover; never with Windows' animation effects off.
        let intro = FirstLaunchIntro.start(firstRun: true, played: store.settings.introPlayed, reduceMotion: WinAppearance.reduceMotion)
        print("Cra: first launch intro: \(intro)")
        if intro.plays { store.settings.introPlayed = true }
        view.start(flow: flow, sources: sources, launchesAtLogin: { LaunchAtLogin.isEnabled }, playsIntro: intro.plays)
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, let window = self.onboardingWindow, !self.closing else { return }
            self.placeOnboarding()
            // Seen once it is drawn: it opened white for a moment (PR #278's PC test).
            window.show(focus: { [weak self] in self?.onboarding?.focus() },
                        drawn: { [weak self] in self?.onboarding?.beginIntro() })
        }
    }

    /// The hosts of this window's space's favorites.
    private var favoriteHosts: Set<String> {
        let space = store.focusedSpace(window: windowID)
        return Set(store.tabs(under: space.favoritesContainerID).compactMap { $0.tab.flatMap { FaviconKey.key(for: $0.url) } })
    }

    /// The onboarding ended: it counts as seen from now on.
    private func finishOnboarding() {
        store.settings.hasSeenImportPrompt = true
        hideOnboarding()
    }

    /// The card's window stays made (hidden) for the rest of the run, as the import card's does.
    private func hideOnboarding() {
        onboardingWindow?.hide()
        if let window = HWND(bitPattern: hwnd) { _ = SetForegroundWindow(window) }
        focusContent()
    }

    /// Centred on the window, as the import card is.
    private func placeOnboarding() {
        guard let onboardingWindow, let window else { return }
        let scale = window.scale
        let position = window.appWindow.position, size = window.appWindow.size
        let width = (OnboardingView.width * scale).rounded(), height = (OnboardingView.height * scale).rounded()
        let left = Double(position.x) + (Double(size.width) - width) / 2
        let top = Double(position.y) + max(0, (Double(size.height) - height) / 2)
        onboardingWindow.place(origin: PointInt32(x: Int32(left.rounded()), y: Int32(top.rounded())),
                               size: SizeInt32(width: Int32(width), height: Int32(height)))
    }

    private func hideImportDialog() {
        guard importWindow?.isVisible == true else { return }
        importDialog.discardPreview()
        importWindow?.hide()
        if let window = HWND(bitPattern: hwnd) { _ = SetForegroundWindow(window) }
        focusContent()
    }

    /// Centred on the window, as the profile dialogs are.
    private func placeImportDialog() {
        guard let importWindow, let window else { return }
        let scale = window.scale
        let position = window.appWindow.position, size = window.appWindow.size
        let width = (ImportDialogView.width * scale).rounded(), height = (importDialogHeight * scale).rounded()
        let left = Double(position.x) + (Double(size.width) - width) / 2
        let top = Double(position.y) + max(0, (Double(size.height) - height) / 2)
        importWindow.place(origin: PointInt32(x: Int32(left.rounded()), y: Int32(top.rounded())),
                           size: SizeInt32(width: Int32(width), height: Int32(height)))
    }

    // MARK: Site Control Center

    private func makeSiteControlCenter() {
        siteControl.ownerWindow = { [weak self] in self?.siteControlWindow?.hwnd ?? 0 }
        siteControl.onEscape = { [weak self] in self?.hideSiteControlCenter(refocus: true) }
        // An install or a switch in chrome://extensions while it shows: its tiles follow. So
        // does a pin or an unpin, here or in another window, and the toolbar's buttons with it.
        ExtensionList.shared.onChange.append { [weak self] in
            self?.syncToolbar()
            self?.syncPillPins()
            guard let self, self.siteControlShown else { return }
            self.showSiteControlCenter()
        }
        ExtensionPins.shared.onChange.append { [weak self] in
            self?.syncToolbar()
            self?.syncPillPins()
            guard let self, self.siteControlShown else { return }
            self.showSiteControlCenter()
        }
        do {
            siteControlWindow = try FloatingWindow(owner: window, content: siteControl.root)
            // A click anywhere else closes it, as Arc's transient popover.
            siteControlWindow?.onDeactivate = { [weak self] in
                self?.siteControlClosed = Date()
                self?.hideSiteControlCenter()
            }
        } catch {
            print("The Site Control Center's window could not be made: \(error)")
        }
    }

    private var siteControlShown: Bool { siteControlWindow?.isVisible == true }

    /// The sliders: the Site Control Center for the page on screen, or closes it.
    private func toggleSiteControlCenter() {
        if siteControlShown { return hideSiteControlCenter(refocus: true) }
        // The press that just closed it from outside.
        guard Date().timeIntervalSince(siteControlClosed) > 0.3 else { return }
        _ = try? dispatcher.tryEnqueue { [weak self] in self?.showSiteControlCenter() }
    }

    private func showSiteControlCenter() {
        guard !closing, let siteControlWindow, let window, let host = HWND(bitPattern: hwnd) else { return }
        let url = store.selectedTab(window: windowID)?.tab?.url ?? ""
        siteOrigin = SiteControlCenterOrigin(space: store.focusedSpaceID(window: windowID), tab: store.selectedTabID(window: windowID))
        siteOriginHost = AppSettings.filterHost(url)
        let ssl = shownPage?.sslStatus
        let secure = ConnectionSecurity.isSecure(url: url, status: ssl?.status)
        var actions = SiteControlCenterView.Actions()
        actions.perform = { [weak self] action in self?.siteControlAction(action) }
        actions.more = { [weak self] item in self?.siteControlMore(item, url: url) }
        let switches = Set(SiteControlCenter.Setting.allCases)
        let parts = SiteControlBoosts.parts(boostsOn: store.settings.boostsEnabled,
                                            website: BoostLibrary.canBoost(url), inPeek: false)
        let offersBoosts = parts.edit && !isIncognito
        actions.editBoost = { [weak self] id in self?.openBoostEditor(id) }
        actions.toggle = { [weak self] setting in
            guard let self else { return }
            SiteControlCenter.toggle(setting, in: &self.store.settings, url: url)
            // The row shows its new state (the same rows, so the same height and place).
            guard self.siteControlShown, let window = self.window else { return }
            self.siteControl.build(url: url, secure: secure, rows: SiteControlCenter.settingRows(self.store.settings, url: url, available: switches),
                                   extensions: self.extensionTiles(scale: window.scale), boosts: self.siteBoosts(url), offersBoosts: offersBoosts,
                                   dark: WinAppearance.isDark)
            self.siteControl.focus()
        }
        actions.runExtension = { [weak self] id in self?.runExtension(id) }
        actions.togglePin = { [weak self] id in
            guard let self else { return }
            ExtensionPins.shared.togglePin(id, profilePath: self.shownProfilePath)
        }
        actions.addExtension = { [weak self] in self?.siteControlMore(.addExtension, url: url) }
        actions.extensionMenu = { [weak self] id, row in self?.extensionMenuRow(row, id: id) }
        // A Boost's switch: the page restyles as the window refreshes; the rows show the new states.
        actions.toggleBoost = { [weak self] id in
            guard let self, let b = WinBoosts.shared.boost(id) else { return }
            WinBoosts.shared.setEnabled(id, !b.enabled)
            guard self.siteControlShown, let window = self.window else { return }
            self.siteControl.build(url: url, secure: secure, rows: SiteControlCenter.settingRows(self.store.settings, url: url, available: switches),
                                   extensions: self.extensionTiles(scale: window.scale), boosts: self.siteBoosts(url), offersBoosts: offersBoosts,
                                   dark: WinAppearance.isDark)
            self.siteControl.focus()
        }
        // The headers' Manage and More (#1815) open what the "…" menu's rows do.
        actions.header = { [weak self] section in
            self?.siteControlMore(section == .extensions ? .manageExtensions : .siteSettings, url: url)
        }
        if ssl?.hasCertificate == true {
            actions.showCertificate = { [weak self] in
                guard let self else { return }
                self.hideSiteControlCenter(refocus: true)
                self.shownPage?.showCertificate(owner: self.hwnd)
            }
        }
        siteControl.actions = actions
        siteControl.build(url: url, secure: secure, rows: SiteControlCenter.settingRows(store.settings, url: url, available: switches),
                          extensions: extensionTiles(scale: window.scale), boosts: siteBoosts(url), offersBoosts: offersBoosts, dark: WinAppearance.isDark)
        // Under the sliders, its right edge at theirs, kept on the window.
        let scale = window.scale
        let width = Int32((Double(SiteControlCenter.Metrics.width) * scale).rounded())
        let height = Int32((siteControl.height * scale).rounded())
        var corner = slidersCorner(host: host, scale: scale)
        // From the developer bar's glyph, its left edge at the glyph's, as Arc's; else its right edge at the sliders'.
        let fromGlyph = topBar == .developer ? (developerBar.siteButton.actualWidth * scale).rounded() : nil
        corner.x = max(0, fromGlyph.map { corner.x - Int32($0) } ?? corner.x - width)
        siteControlWindow.place(origin: PointInt32(x: corner.x, y: corner.y), size: SizeInt32(width: width, height: height))
        siteControlWindow.show { [weak self] in self?.siteControl.focus() }
    }

    /// The sidebar address's top left on screen, in physical pixels, while it shows (the Mac's
    /// SidebarView.addressFrameOnScreen).
    private func addressOnScreen() -> (x: Int32, y: Int32)? {
        guard let window, window.columnShows, let host = HWND(bitPattern: hwnd), let addressButton, addressButton.actualWidth > 0,
              addressButton.visibility == .visible,
              let transform = try? addressButton.transformToVisual(nil),
              let origin = try? transform.transformPoint(WindowsFoundation.Point(x: 0, y: 0)) else { return nil }
        let column = window.columnOrigin
        var corner = POINT(x: Int32((Double(origin.x) * window.scale).rounded()) + column.x,
                           y: Int32((Double(origin.y) * window.scale).rounded()) + column.y)
        _ = ClientToScreen(host, &corner)
        return (corner.x, corner.y)
    }

    /// The pointer in `element`'s DIPs (y down) when it is over it; nil otherwise (a key press).
    private func pointer(in element: FrameworkElement) -> (x: Double, y: Double)? {
        guard let window, let host = HWND(bitPattern: hwnd), let transform = try? element.transformToVisual(nil),
              let origin = try? transform.transformPoint(WindowsFoundation.Point(x: 0, y: 0)) else { return nil }
        var p = POINT()
        guard GetCursorPos(&p) else { return nil }
        _ = ScreenToClient(host, &p)
        let column = window.columnOrigin
        let x = Double(p.x - column.x) / window.scale - Double(origin.x)
        let y = Double(p.y - column.y) / window.scale - Double(origin.y)
        guard x >= 0, y >= 0, x <= element.actualWidth, y <= element.actualHeight else { return nil }
        return (x, y)
    }

    /// Under the sliders, on screen: their right edge, 4 DIPs below them (where the Site Control
    /// Center and an extension's popup hang).
    private func slidersCorner(host: HWND, scale: Double) -> POINT {
        // The toolbar's sliders while it shows.
        let onToolbar = topBar == .toolbar ? pageToolbar.sliders : topBar == .developer ? developerBar.siteButton : nil
        return corner(under: onToolbar ?? sliders, onToolbar: onToolbar != nil, host: host, scale: scale)
    }

    /// Where a popup run without a button hangs from, on screen: ExtensionPopupCorner's inset from
    /// the window's top left (CraCore works in AppKit's terms, y up: Windows' y flipped, in DIPs).
    private func windowCorner(host: HWND, scale: Double) -> POINT {
        // The client area: the window's own edges (its resize border is outside them).
        var client = RECT(), origin = POINT(x: 0, y: 0)
        _ = GetClientRect(host, &client)
        _ = ClientToScreen(host, &origin)
        let outer = RECT(left: origin.x, top: origin.y, right: origin.x + client.right, bottom: origin.y + client.bottom)
        let frame = CGRect(x: CGFloat(Double(outer.left) / scale), y: CGFloat(-Double(outer.bottom) / scale),
                           width: CGFloat(Double(outer.right - outer.left) / scale), height: CGFloat(Double(outer.bottom - outer.top) / scale))
        let anchor = ExtensionPopupCorner.anchor(inWindow: frame)
        return POINT(x: Int32((Double(anchor.x) * scale).rounded()), y: Int32((-Double(anchor.y) * scale).rounded()))
    }

    /// Under `button`, on screen: its right edge, 4 DIPs below it. `onToolbar`: it is in the
    /// toolbar's strip, which starts at the page area's left edge, else in the sidebar column.
    private func corner(under button: Button, onToolbar: Bool, host: HWND, scale: Double) -> POINT {
        var corner = POINT(x: 0, y: 0)
        if let transform = try? button.transformToVisual(nil),
           let origin = try? transform.transformPoint(WindowsFoundation.Point(x: 0, y: 0)) {
            let right = (Double(origin.x) + button.actualWidth) * scale
            let bottom = (Double(origin.y) + button.actualHeight + 4) * scale
            let origin = onToolbar ? (x: window.contentFrame.x, y: Int32(0)) : window.columnOrigin
            corner = POINT(x: Int32(right.rounded()) + origin.x, y: Int32(bottom.rounded()) + origin.y)
        }
        _ = ClientToScreen(host, &corner)
        return corner
    }

    // MARK: Extensions

    /// The profile the page on screen runs in (its extensions are that profile's); nil is Default.
    private var shownProfilePath: String? {
        store.selectedTabID(window: windowID).flatMap { store.profilePath(item: $0) }
    }

    /// The command bar's "Extension: <name>" rows (ExtensionCommand, #1580): the extensions of the page's profile,
    /// with whether each is turned on; each one's button icon is kept for its row (in memory only). None in a private
    /// window, whose off-the-record profile runs none here.
    var extensionCommandItems: [ExtensionCommand.Item] {
        guard !isIncognito else { return [] }
        return ExtensionList.shared.entries(profilePath: shownProfilePath, chromiumCache: store.chromiumCache).map { e in
            let key = ExtensionCommand.iconKey(e.id)
            if !Favicons.shared.has(key), let file = e.manifest.iconFiles(points: 16, scales: [1, 2]).last,
               let data = try? Data(contentsOf: e.folder.appendingPathComponent(file)) {
                Favicons.shared.store(png: data, forKey: key, persist: false)
            }
            return ExtensionCommand.Item(extensionID: e.id, name: e.name, enabled: e.isEnabled)
        }
    }

    /// An extension's keyboard shortcut (chrome://extensions/shortcuts, CraCore ExtensionCommands, #701) on a key
    /// none of Cra's commands has: one that opens its popup runs as its command bar row does, at the window's top
    /// left (#1703), closing the popup if it is open (#1654). Chromium catches them only on its own browser window,
    /// which Cra never shows. Stock CEF can't hand an extension its own commands (chrome.commands.onCommand), so
    /// those keys go on to the page.
    private func runExtensionShortcut(_ key: KeyPress) -> Bool {
        guard !key.isRepeat, key.control || key.alt, !isIncognito, !WinKeyboard.typesCharacter(key) else { return false }
        // chrome://extensions/shortcuts records a key by its press.
        if store.selectedTab(window: windowID)?.tab?.url.hasPrefix("chrome://extensions") == true { return false }
        guard let json = cra_cef_preference_json(shownProfilePath, "extensions.commands") else { return false }
        defer { cra_data_free(json) }
        let bindings = ExtensionCommands.bindings(prefJSON: String(cString: json), platform: "windows")
        guard let binding = ExtensionCommands.binding(in: bindings, windowsVirtualKey: key.keyCode, control: key.control,
                                                      shift: key.shift, alt: key.alt),
              ExtensionCommands.opensPopup(binding.command) else { return false }
        // After the key's callback: a window taking the front inside it takes the rest of the input with it.
        let shown = shownExtensionPopup
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            self.runExtension(binding.extensionID, withoutButton: true, shownBefore: shown)
        }
        return true
    }

    /// The Site Control Center's extension tiles: the page's profile's turned-on extensions, the
    /// pinned ones first in toolbar order, then the rest by name (Arc, PinnedExtensions.menuOrder).
    /// None in a private window, whose off-the-record profile runs none here.
    private func extensionTiles(scale: Double) -> [SiteControlCenterView.ExtensionTile]? {
        guard !isIncognito else { return nil }
        let list = ExtensionList.shared, pins = ExtensionPins.shared
        let path = shownProfilePath
        let ordered = pins.pins.menuOrder(list.enabled(profilePath: path, chromiumCache: store.chromiumCache),
                                          inProfile: ExtensionPins.profile(path), id: \.id, name: \.name)
        return ordered.map {
            SiteControlCenterView.ExtensionTile(id: $0.id, name: $0.name, icon: list.icon($0, points: 16, scale: scale),
                                                pinned: pins.isPinned($0.id, profilePath: path),
                                                hasOptions: $0.manifest.optionsPath != nil,
                                                // A Web Store install lives in the profile's Extensions/<id>/<version>.
                                                fromWebStore: $0.folder.deletingLastPathComponent().lastPathComponent == $0.id)
        }
    }

    /// The Site Control Center's Boosts: every one on the page's site, on or off, while Boosts are on
    /// and the page is a website (the Mac's section, #478).
    private func siteBoosts(_ url: String) -> [Boost] {
        guard store.settings.boostsEnabled, BoostLibrary.canBoost(url) else { return [] }
        return Boost.onSite(of: url, from: WinBoosts.shared.boosts)
    }

    /// The toolbar's pinned extensions (ToolbarView.Pin): none in a private window, as its
    /// Site Control Center has no extensions.
    private func toolbarPins(scale: Double) -> [ToolbarView.Pin] {
        guard !isIncognito else { return [] }
        let list = ExtensionList.shared
        let path = shownProfilePath
        let enabled = list.enabled(profilePath: path, chromiumCache: store.chromiumCache)
        return ExtensionPins.shared.toolbarIDs(profilePath: path, enabled: enabled).compactMap { id in
            enabled.first { $0.id == id }.map { ToolbarView.Pin(id: id, name: $0.name, icon: list.icon($0, points: 16, scale: scale)) }
        }
    }

    /// A click on an extension's tile. Windows has no toolbar for Chrome's popup to hang from,
    /// so the popup page opens in a card of its own, else its options page (ExtensionLaunch).
    /// `anchor`: the pin that was clicked (in the toolbar or not), which the popup hangs from;
    /// else it hangs from the sliders.
    /// `withoutButton`: its keyboard shortcut or its command bar row ran it, so its popup opens at
    /// the window's top left, as Arc's does (ExtensionPopupCorner, #1703). `shownBefore`: the
    /// extension whose popup was open as the command bar came up and took its focus
    /// (`shownExtensionPopup`, read then), so running it from the bar closes it (#1654).
    func runExtension(_ id: String, anchor: (button: Button, onToolbar: Bool)? = nil, withoutButton: Bool = false,
                      shownBefore: (id: String, profile: String?)? = nil) {
        hideSiteControlCenter()
        guard !isIncognito else { return }
        let profile = shownProfilePath
        // Its popup is open: running it again closes it, as Chrome's button does, however it was
        // opened (#1654). A shared extension's popup run in another profile gives way to this
        // profile's instead (#1430).
        if let shown = shownExtensionPopup ?? shownBefore,
           ExtensionPopupToggle.closes(requested: id, shown: shown.id, requestedProfile: Self.profileKey(profile),
                                       shownProfile: Self.profileKey(shown.profile)) {
            extensionPopup?.close()
            closedExtensionPopup = nil
            return
        }
        let available = ExtensionList.shared.entries(profilePath: profile, chromiumCache: store.chromiumCache).map(\.launch)
        switch ExtensionLaunch.decide(id, available: available, hasPage: false) {
        case .popupWindow(let url): openExtensionPopup(id, url: url, profilePath: profile, anchor: anchor, withoutButton: withoutButton)
        case .openTab(let url): store.createTab(url: url, window: windowID)
        case .nothing, .runAction: break
        }
    }

    /// The extension whose popup is open in this window, with its profile: the one on screen, or
    /// the one the click being handled just closed by taking its activation.
    var shownExtensionPopup: (id: String, profile: String?)? {
        if let popup = extensionPopup, popup.isOpen { return (popup.extensionID, popup.profilePath) }
        guard let closed = closedExtensionPopup, Date().timeIntervalSince(closed.at) < Self.popupClosingClick else { return nil }
        return (closed.id, closed.profile)
    }

    /// How long after a popup starts closing a run of its extension is the click that closed it.
    private static let popupClosingClick: TimeInterval = 0.6

    /// A profile as ExtensionPopupToggle compares them: Default's path is nil here.
    private static func profileKey(_ path: String?) -> String { path ?? "Default" }

    private func openExtensionPopup(_ id: String, url: String, profilePath: String?, anchor: (button: Button, onToolbar: Bool)? = nil,
                                    withoutButton: Bool = false) {
        extensionPopup?.close()
        guard !closing, let window, let host = HWND(bitPattern: hwnd) else { return }
        do {
            // Settings ▸ Extensions ▸ Popups ▸ Attach popups to their icon (#1379): a popover with an
            // arrow at the extension's button; from the Site Control Center's sliders, Arc's window.
            let popover = ExtensionPopupStyle(attachedToIcon: store.settings.extensionPopupsAttachedToIcon) == .popover
            // Run without a button (its shortcut, the command bar), Arc's window opens at the
            // browser window's top left (#1703); the popover keeps pointing at the sliders.
            let atCorner = ExtensionPopupCorner.hangsFromWindowCorner(pressedButton: !withoutButton, popover: popover)
            let hangFrom = atCorner ? windowCorner(host: host, scale: window.scale)
                : anchor.map { corner(under: $0.button, onToolbar: $0.onToolbar, host: host, scale: window.scale) }
                    ?? slidersCorner(host: host, scale: window.scale)
            var origin = POINT(x: 0, y: 0)
            _ = ClientToScreen(host, &origin)
            let popup = try ExtensionPopup(extensionID: id, url: url, profilePath: profilePath, owner: window, corner: hangFrom,
                                           edge: atCorner ? .topLeft : .topRight,
                                           keptRightOf: popover ? nil : origin.x,  // a popover keeps its arrow at the button
                                           attached: !atCorner && (anchor != nil || withoutButton) && popover,
                                           pageURL: shownPage?.currentURL ?? "", clock: clock)
            popup.onCloseStarted = { [weak self, weak popup] in
                guard let self, let popup else { return }
                self.closedExtensionPopup = (popup.extensionID, popup.profilePath, Date())
            }
            popup.onClose = { [weak self, weak popup] in
                if self?.extensionPopup === popup { self?.extensionPopup = nil }
            }
            popup.openTab = { [weak self] link in
                guard let self else { return }
                self.store.createTab(url: link, select: true, window: self.windowID)
            }
            extensionPopup = popup
        } catch {
            print("Cra: an extension's popup could not open: \(error)")
        }
    }

    /// `refocus`: the page takes the keyboard back if the popover had it (a click elsewhere
    /// already put it where it belongs).
    private func hideSiteControlCenter(refocus: Bool = false) {
        siteOrigin = nil
        siteOriginHost = nil
        guard siteControlShown, let siteControlWindow else { return }
        let hadFront = GetForegroundWindow() == HWND(bitPattern: siteControlWindow.hwnd)
        siteControlWindow.hide()
        guard refocus, hadFront, !closing, let window = HWND(bitPattern: hwnd) else { return }
        _ = SetForegroundWindow(window)
        focusContent()
    }

    /// Every action closes the popover first, as in Arc.
    private func siteControlAction(_ action: SiteControlCenter.Action) {
        hideSiteControlCenter(refocus: true)
        switch action {
        case .share:
            guard let tab = store.selectedTab(window: windowID), let url = tab.tab?.url, !url.isEmpty else { return }
            share(url: url, title: tab.displayTitle)
        case .copyURL: copyURL(markdown: false)
        case .capture: capture(fullPage: false)
        case .captureFullPage: capture(fullPage: true)
        }
    }

    /// A row of an extension tile's right-click menu (ExtensionActionMenu, #1769). Remove from Cra
    /// opens Chrome's page for the extension, whose Remove asks first: Windows has no engine hook
    /// for Chrome's own uninstall dialog.
    private func extensionMenuRow(_ row: ExtensionActionMenu.Row, id: String) {
        hideSiteControlCenter(refocus: true)
        let path = shownProfilePath
        switch row {
        case .name(_, let opensWebStore):
            if opensWebStore { store.createTab(url: ExtensionActionMenu.webStorePage(id: id), window: windowID) }
        case .options:
            let entry = ExtensionList.shared.entries(profilePath: path, chromiumCache: store.chromiumCache).first { $0.id == id }
            if let page = entry?.manifest.optionsPath { store.createTab(url: ExtensionActionMenu.optionsPage(id: id, path: page), window: windowID) }
        case .remove, .manage: store.createTab(url: ExtensionActionMenu.managePage(id: id), window: windowID)
        case .pin, .unpin: ExtensionPins.shared.togglePin(id, profilePath: path)
        case .webPermissions: store.createTab(url: ExtensionActionMenu.webPermissionsPage(id: id), window: windowID)
        case .separator, .ownItems, .siteAccess, .icon: break
        }
    }

    private func siteControlMore(_ item: SiteControlCenter.MoreItem, url: String) {
        hideSiteControlCenter(refocus: true)
        switch item {
        case .clearCache: shownPage?.clearSiteDataAndReload(cookies: false)
        case .clearCookies: shownPage?.clearSiteDataAndReload(cookies: true)
        case .siteSettings: openSiteSettings(for: url)
        case .manageExtensions: store.createTab(url: SiteControlCenter.manageExtensionsURL, window: windowID)
        case .addExtension: store.createTab(url: SiteControlCenter.addExtensionURL, window: windowID)
        case .newBoost: openBoostEditor()
        case .manageBoosts: showLibrary(.boosts)
        }
    }

    /// Chromium's settings page for the site `url` is on, in a Peek over the page as in Arc (SiteSettingsPage, #1815);
    /// a private window, which has no Peek, opens it in a tab.
    func openSiteSettings(for url: String) {
        guard let settings = SiteSettingsPage.url(for: url) else { return }
        if SiteSettingsPage.opensInPeek, !isIncognito {
            host?.openPeek(url: settings, over: self, fromTab: store.selectedTabID(window: windowID))
        } else {
            store.createTab(url: settings, window: windowID)
        }
    }

    // MARK: Copy and capture

    private func share(url: String, title: String) {
        WinShell.share(url: url, title: title, owner: hwnd, dispatcher: dispatcher,
                       isValid: { [weak self] in self?.closing == false },
                       onFailure: { [weak self] in self?.showToast(ShareRetry.failureMessage) })
    }

    /// Share Cra (`shareCra`, Arc's Share Arc): the Mac's "Share Cra with a friend" sheet over the
    /// window (ShareCraSheet: the ticket with the message, the link and COPY LINK, then Share…,
    /// Windows' Share window, as the Mac's ShareLink).
    private func showShareCra() {
        guard !closing else { return }
        print("Cra: share cra sheet opens")
        ShareCraSheet { [weak self] in
            guard let self, !self.closing else { return }
            self.share(url: ShareCra.link, title: ShareCra.message)
        }.present(over: window.appWindow)
    }

    /// Ctrl+Shift+C (Arc's ⇧⌘C): the page's address; with Alt, as a Markdown link.
    private func copyURL(markdown: Bool) {
        // With the command bar open on a page's row, that page's address, and the bar closes, as Arc's (#1758).
        let row = commandBar.isOpen ? commandBar.selectedRow : nil
        if !markdown, case .commandBarRow(let address) = CopyURL.source(commandBarOpen: commandBar.isOpen, rowURL: row?.url,
                                                                       rowIsPage: row?.isPage == true) {
            let url = CleanURL.withoutTrackers(address), title = row?.title ?? url
            guard WinShell.copy(url) else { return }
            commandBar.close()
            showToast(L10n.tr("Copied Current URL"), action: ToastView.Action(title: "Share") { [weak self] in
                self?.share(url: url, title: title)
            })
            return
        }
        // With tabs picked in the sidebar, every picked tab's, one per line (#322).
        if !markdown, !sidebar.picks.ids.isEmpty {
            let urls = CleanURL.tabsToCopy(picked: sidebar.picks.ids, listed: store.listedTabIDs(in: store.focusedSpaceID(window: windowID), window: windowID),
                                           open: store.selectedTabID(window: windowID)).compactMap { store.item($0)?.tab?.url }
            if urls.count > 1 {
                if WinShell.copy(CleanURL.links(urls)) { showToast(L10n.tr("Copied item links")) }
                return
            }
        }
        // Arc: "Copy the current tab's URL without trackers" (utm_* and click ids go).
        guard let tab = store.selectedTab(window: windowID), let address = tab.tab?.url, !address.isEmpty else { return }
        let url = CleanURL.withoutTrackers(address)
        guard WinShell.copy(markdown ? "[\(tab.displayTitle)](\(url))" : url) else { return }
        if markdown {
            showToast(L10n.tr("Copied URL as Markdown"))
        } else {
            let title = tab.displayTitle
            showToast(L10n.tr("Copied Current URL"), action: ToastView.Action(title: "Share") { [weak self] in
                self?.share(url: url, title: title)
            })
        }
    }

    /// Copy URL as Quote: the page's selection in curly quotes, then a link that scrolls to it
    /// (CleanURL.quote; the Mac's PageCommands.copyURLAsQuote).
    /// Edit ▸ Paste and Go (AppDelegate.pasteAndGo, #610): the copied link as a new tab, other
    /// copied text searched, routed by Air Traffic Control as a typed address is. From the command
    /// bar, so no field has the keys and it never just pastes; a beep when there is nothing to open.
    private func pasteAndGo() {
        guard case .open(let text) = PasteAndGo.outcome(typing: false, clipboard: WinShell.text()) else {
            _ = MessageBeep(0)
            return
        }
        let url = SuggestionEngine.looksLikeURL(text) ? SuggestionEngine.urlFromInput(text) : engine.searchURL(text)
        if !isStandalone, let space = store.settings.space(forTypedURL: url), space != store.focusedSpaceID(window: windowID),
           store.orderedSpaces.contains(where: { $0.id == space }) {
            store.createTab(url: url, in: space, window: windowID, fresh: true)
        } else {
            store.createTab(url: url, window: windowID, fresh: true)
        }
    }

    private func copyURLAsQuote() {
        guard let page = shownPage, let url = store.selectedTab(window: windowID)?.tab?.url, !url.isEmpty else { return }
        page.sendDevToolsMethod("Runtime.evaluate", params: #"{"expression":"getSelection().toString()","returnByValue":true}"#) { [weak self] result, _ in
            let value = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            let text = (value?["result"] as? [String: Any])?["value"] as? String ?? ""
            guard let self else { return }
            guard let quote = CleanURL.quote(text, url: url) else { return self.showToast(L10n.tr("Select Text to Copy as a Quote")) }
            if WinShell.copy(quote) { self.showToast(L10n.tr("Copied URL as Quote")) }
        }
    }

    /// Drag to select a portion or copy the entire image. The clipboard changes only
    /// on Copy, so material outside the selected area never gets sent to it first.
    private func capture(fullPage: Bool) {
        guard let page = shownPage, !capturing, captureEditor == nil else { return }
        capturing = true
        if fullPage { showToast(L10n.tr("Capture in Progress")) }
        page.captureImage(fullPage: fullPage) { [weak self, weak page] png in
            guard let self, !self.closing else { return }
            self.capturing = false
            guard let page, page === self.shownPage, let window = self.window else { return }
            guard let png else { self.showToast(L10n.tr("Capture Failed")); return }
            guard let editor = CaptureEditorWin(host: window, png: png, store: self.store), editor.show() else {
                // A very large full-page image can still go straight to a file.
                self.showToast(L10n.tr("Save Capture Image"), action: ToastView.Action(title: "Save") { [weak self] in
                    self?.saveCapture(png)
                })
                return
            }
            self.captureEditor = editor
            editor.onClose = { [weak self] in
                guard let self else { return }
                self.captureEditor = nil
                if !self.closing { self.focusContent() }
            }
        }
    }

    /// Arc's Capture in Portrait Mode (#1295, the Mac's PageCommands.capturePortrait): the visible page, as laid out in
    /// the window, in its popover beside the page's left edge; the popover's button copies the framed image, with the
    /// toast's Save as for the other captures. Again while it is open, it closes.
    private func capturePortrait() {
        if let open = portraitPopover {
            open.close()
            return
        }
        guard let page = shownPage, !capturing, let window, let host = HWND(bitPattern: hwnd) else { return }
        capturing = true
        let frame = shownTabID.flatMap { paneFrames[$0] } ?? contentFrame()
        let siteColor = PortraitCapture.parseColor(store.selectedTab(window: windowID)?.tab?.themeColor)
        page.sendDevToolsMethod("Page.captureScreenshot", params: PageCapture.screenshotParams()) { [weak self] shot, error in
            guard let self else { return }
            self.capturing = false
            guard !self.closing else { return }
            guard let png = shot.flatMap(PageCapture.png(screenshot:)), let pixels = Pixels.decode(png, fitting: 8192) else {
                print("Cra: portrait capture failed: \(error ?? "no data")")
                self.showToast(L10n.tr("Capture Failed"))
                return
            }
            let source = PortraitCapturePopover.Source(page: PortraitCaptureRaster.Image(pixels: pixels), siteColor: siteColor,
                                                       wallpaper: PortraitCapturePopover.wallpaper(maxSide: Int(Double(PortraitCapture.canvasWidth))))
            let popover = PortraitCapturePopover(owner: window, source: source, scale: window.scale)
            popover.onClose = { [weak self, weak popover] in
                if let self, self.portraitPopover === popover { self.portraitPopover = nil }
            }
            popover.onCapture = { [weak self] choices in self?.renderPortrait(source, choices: choices) }
            self.portraitPopover = popover
            var corner = POINT(x: frame.x, y: frame.y)
            _ = ClientToScreen(host, &corner)
            popover.show(beside: RECT(left: corner.x, top: corner.y, right: corner.x + frame.width, bottom: corner.y + frame.height))
        }
    }

    /// The full-size image, drawn and encoded off the main thread (seconds), then on the clipboard with the toast.
    private func renderPortrait(_ source: PortraitCapturePopover.Source, choices: PortraitCapture.Choices) {
        guard let dispatcher = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil else { return }
        showToast(L10n.tr("Capture in Progress"))
        let queue = UncheckedSendable(value: dispatcher)
        let done: @MainActor (Data?) -> Void = { [weak self] png in
            guard let self, !self.closing else { return }
            guard let png, WinShell.copy(png: png) else {
                print("Cra: portrait capture failed to draw")
                self.showToast(L10n.tr("Capture Failed"))
                return
            }
            self.showToast(L10n.tr("Screenshot Copied to Clipboard"), action: ToastView.Action(title: "Save") { [weak self] in self?.saveCapture(png) })
        }
        let finish = UncheckedSendable(value: done)
        let input = UncheckedSendable(value: source)
        DispatchQueue.global(qos: .userInitiated).async {
            let s = input.value
            let image = PortraitCaptureRaster.render(page: s.page, siteColor: s.siteColor, choices: choices, wallpaper: s.wallpaper,
                                                     watermark: PortraitCapturePopover.watermark())
            let png = PortraitCapturePopover.png(image)
            _ = try? queue.value.tryEnqueue { onMain { finish.value(png) } }
        }
    }

    /// The toast's Save: Arc's "Save Capture Image", in Downloads.
    private func saveCapture(_ png: Data) {
        guard let path = WinShell.savePNG(owner: hwnd, title: "Save Capture Image", fileName: PageCapture.fileName(at: Date())) else { return }
        do {
            try png.write(to: URL(fileURLWithPath: path))
        } catch {
            print("Cra: saving a capture failed: \(error)")
            showToast(L10n.tr("Failed to Save Capture"))
        }
    }

    /// F11, as in Chrome and Edge for Windows (WindowFullscreenKey): the window into or out of its full screen; with a
    /// page's own full screen up, out of that one, as Chrome's does. `true`: it was F11.
    private func fullscreenKey(_ key: KeyPress, page: WebPage? = nil) -> Bool {
        guard WindowFullscreenKey.toggles(key: key.keyCode, control: key.control, shift: key.shift, alt: key.alt,
                                          isRepeat: key.isRepeat) else { return false }
        if let page = page ?? shownPage, fullscreenPages.contains(ObjectIdentifier(page)) {
            page.exitFullscreen()
        } else {
            _ = try? dispatcher.tryEnqueue { [weak self] in self?.toggleWindowFullscreen() }
        }
        return true
    }

    /// The window's own full screen, in or out. On the way in Arc says how to leave it, "To exit full screen, press ⎋."
    /// (`WindowFullscreenEscape.entryToast`, #1398); on the way out its hints go with it.
    func toggleWindowFullscreen() {
        guard !closing, let window else { return }
        let entering = !window.isFullscreen
        window.setFullscreen(entering)
        guard window.isFullscreen == entering else { return }
        windowFullscreenEscape.reset()
        if entering {
            // With Exit's own keys (#1512), and Arc's "Edit the shortcut"; none when Exit has no keys.
            if WindowFullscreenEscape.entryToast(enteredForPage: false, restored: false) != nil, let keys = WinShortcutRouting.exitKeys {
                showToast(ExitShortcut.entryText(keys: keys), action: editExitShortcut)
            }
        } else if let text = toast.shownText,
                  text == fullscreenAgainLine || text == ExclusiveAccessNotice.Toast.exitFullscreen.text
                    || text.hasPrefix("To exit full screen, press") {
            toast.hide()
        }
    }

    /// Esc in the window's own full screen, as in Arc (WindowFullscreenEscape, #1398): a press the page left alone, or
    /// that reached the window, shows "⎋ again to exit fullscreen", and one more while that shows leaves; the Library
    /// over a page closes first, and with no page open its Esc leaves at once. A press on its way to the page
    /// (`.reachingPage`) only notes that the page has it. `true`: the press is used up.
    private func fullscreenEscape(_ key: KeyPress, origin: WindowFullscreenEscape.Origin, editingText: Bool = false) -> Bool {
        guard !closing, let window, WinShortcutRouting.isExit(key) else { return false }
        let pageFullscreen = shownPage.map { fullscreenPages.contains(ObjectIdentifier($0)) } ?? false
        let shown = WindowFullscreenEscape.Window(fullscreen: window.isFullscreen, pageFullscreen: pageFullscreen,
                                                  libraryShown: libraryPage != nil, pageShown: shownPage != nil,
                                                  editingText: editingText, hintShown: toast.shownText == fullscreenAgainLine)
        switch windowFullscreenEscape.press(at: clock.now.timeIntervalSinceReferenceDate, offerTime: ToastStyle.visibleFor,
                                            isRepeat: key.isRepeat, origin: origin, window: shown) {
        case .notMine:
            return false
        case .ignore:
            return true
        case .offerAgain:
            _ = try? dispatcher.tryEnqueue { [weak self] in
                guard let self else { return }
                self.showToast(self.fullscreenAgainLine, action: self.editExitShortcut)
            }
            return true
        case .exitFullscreen:
            _ = try? dispatcher.tryEnqueue { [weak self] in
                guard let self, self.window?.isFullscreen == true else { return }
                self.toggleWindowFullscreen()
            }
            return true
        }
    }

    /// "⎋ again to exit fullscreen", with Exit's keys when Settings ▸ Shortcuts changed them (#1512).
    private var fullscreenAgainLine: String {
        guard let keys = WinShortcutRouting.exitKeys, keys != WindowFullscreenEscape.againKeys else { return WindowFullscreenKey.againLine }
        return "\(keys) \(WindowFullscreenEscape.againText)"
    }

    /// Arc's toast accessory on the full-screen hints: Settings ▸ Shortcuts, where Exit's keys are changed.
    private var editExitShortcut: ToastView.Action {
        ToastView.Action(title: ExitShortcut.editTitle) { [weak self] in self?.openSettings(pane: .shortcuts) }
    }

    func showToast(_ text: String, action: ToastView.Action? = nil) {
        guard !closing else { return }
        toast.show(text, action: action, theme: store.focusedSpace(window: windowID).theme, pageBackground: shownPage?.backgroundColor)
    }

    /// The global archive count stays pending while no browser can display it, or onboarding
    /// covers the window. Returning true means the existing toast window actually showed it.
    @discardableResult
    func showAutoArchiveNotice(_ text: String) -> Bool {
        guard !closing, let host = HWND(bitPattern: hwnd), IsWindowVisible(host), !IsIconic(host),
              onboardingWindow?.isVisible != true else { return false }
        showToast(text, action: ToastView.Action(title: "View Archived Tabs") { [weak self] in
            self?.showLibrary(.archive)
        })
        return toast.isShown
    }

    /// The focused pane on screen (the whole page area without a split).
    private func pageOnScreen() -> (left: Int32, top: Int32, right: Int32, scale: Double)? {
        guard let window, let host = HWND(bitPattern: hwnd) else { return nil }
        let frame = shownTabID.flatMap { paneFrames[$0] } ?? window.contentFrame
        var topLeft = POINT(x: frame.x, y: frame.y)
        _ = ClientToScreen(host, &topLeft)
        return (topLeft.x, topLeft.y, topLeft.x + frame.width, window.scale)
    }
}

// MARK: - Sidebar → window

extension BrowserWindow: SpacesManagerActions {
    func openFromLibrary(tab id: UUID) {
        store.selectTab(id, window: windowID)
        closeLibrary()
    }

    func openFromLibrary(space id: UUID) {
        store.focusSpace(id, window: windowID)
        closeLibrary()
    }

    /// The new space's card joins the page, which stays open (the Mac opens the space editor).
    func newSpaceFromLibrary() {
        guard !isIncognito else { return }
        // The Library covers the sidebar, where Create a Space would open.
        sidebar.newSpaceAtOnce()
    }

    func runCommand(_ id: String) { _ = perform(id) }

    /// Rebuild Profiles from Arc… (ArcProfileRebuilder): its sheets over this window, after the
    /// command bar's key or click that asked.
    func rebuildArcProfiles() {
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            ArcProfileRebuilder.run(store: self.store) { [weak self] dialog, done in
                guard let self, !self.closing else { return done(nil) }
                dialog.present(over: self.window, completion: done)
            }
        }
    }

    /// Each space uses a profile or tab containers, never both (Discussion #1749, the Mac's
    /// MainWindowController+SpaceContainers). A space on a profile that still holds tabs in containers (from before it got
    /// the profile, or one just dragged or moved there) asks once, after the refresh that showed it: move them to a space
    /// on Default, where they keep their containers and sign-ins, or keep them here with the space's sign-ins.
    private func askAboutContainerTabsSoon() {
        guard !isStandalone, store.spaceToAskAboutContainers(window: windowID) != nil else { return }
        _ = try? dispatcher.tryEnqueue { [weak self] in self?.askAboutContainerTabs() }
    }

    private func askAboutContainerTabs() {
        guard !closing, !AppDialog.isShowing(over: window),
              let sid = store.spaceToAskAboutContainers(window: windowID), let space = store.space(sid) else { return }
        // Another space's question (a drag) comes from the window in use only.
        guard sid == store.focusedSpaceID(window: windowID) || store.activeWindowID == windowID else { return }
        store.containerQuestionAsked.insert(sid)
        store.containerQuestionDue.remove(sid)
        let tabs = store.containerTabs(inSpace: sid).count
        let containerProfile = store.containerTabsProfile(inSpace: sid)
        let target = store.spaceForContainerTab(window: windowID, make: false, containerProfile: containerProfile)
            .flatMap { store.space($0)?.title }
        let q = SpaceContainerRule.question(space: space.title, profile: store.profileName(space.profileID),
                                            containerProfile: store.profileName(containerProfile), tabs: tabs, target: target)
        print("Cra: container question \(space.title): asked tabs=\(tabs) target=\(target ?? "new")")
        AppDialog(title: q.title, message: q.message, actions: [DialogAction(q.move), DialogAction(q.keep, role: .secondary)])
            .present(over: window) { [weak self] picked in
                guard let self else { return }
                switch picked {
                case 0:
                    // The window stays on the space it was asked in; the tabs are in the other one's sidebar.
                    let to = self.store.moveContainerTabs(ofSpace: sid, window: self.windowID).flatMap { self.store.space($0) }
                    print("Cra: container question \(space.title): moved \(tabs) to \(to?.title ?? "none")")
                case 1:
                    self.store.keepContainerTabs(inSpace: sid)
                    print("Cra: container question \(space.title): kept \(tabs)")
                default:
                    print("Cra: container question \(space.title): not answered")
                }
                self.focusContent()
            }
    }

    /// Delete Space…: Arc's question first, since the space's tabs and folders are archived; the
    /// last space only says it has to stay (SpaceDeleteConfirmation).
    func confirmDeleteSpace(_ id: UUID) {
        guard store.space(id) != nil, !closing, deleteSpaceSheet == nil else { return }
        // An empty space goes at once, as in Arc (#1944); the store takes this window to the space on its left.
        guard let prompt = SpaceDeleteConfirmation.prompt(deleting: id, in: store) else {
            store.deleteSpace(id)
            focusContent()
            return
        }
        // Arc's dialog sheet, as the Mac asks (AppDialog): Delete in red, Cancel with Escape.
        let sheet = AppDialog(title: prompt.title, message: prompt.message ?? "", actions: prompt.actions)
        deleteSpaceSheet = sheet
        // After the click or key that asked, as the quit question shows.
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { self?.deleteSpaceSheet = nil; return }
            sheet.present(over: self.window) { [weak self] picked in
                guard let self else { return }
                self.deleteSpaceSheet = nil
                if prompt.deletes(picked: picked) { self.store.deleteSpace(id) }
                self.focusContent()
            }
        }
    }
}

extension BrowserWindow: LibraryActions {
    /// The Library's gift button: Share Cra with a Friend, the Library left open as on the Mac.
    func shareCra() { showShareCra() }

    func openBoostedSite(_ id: UUID) {
        guard let boost = WinBoosts.shared.boost(id) else { return }
        let open = boost.libraryOpen
        guard let peek = host?.openPeek(url: open.url, over: self, fromTab: nil),
              open.editor, let panel = peek.window else { return }
        BoostEditorWin.shared.open(boost, over: peek, host: panel)
    }

    /// The Library takes over the sidebar, 70 DIPs wider for its rail; its search takes the keys.
    func showLibrary(_ page: LibraryPage) {
        guard !closing else { return }
        lastLibraryPage = page.remembered
        let opening = libraryPage == nil
        libraryPage = page
        library.show(page)
        // Drawn by the redraw, which also watches what the Library reads from now on (the
        // archive, the downloads, their thumbnails): drawn here, a Remove from Archive or a
        // thumbnail arriving went unseen.
        refresh()
        guard opening else { return }
        commandBar.close()
        hideFindBar()
        hideSiteControlCenter()
        setLibraryShown(true)
        // A hidden sidebar comes out with it, and stays out while it is open (keptOut).
        if !sidebarDocked { floatingSidebar.show() }
        window.focusXAML()
        library.focusSearch()
    }

    func previewMedia(_ files: [MediaLibrary.File], at index: Int) {
        guard !closing else { return }
        // Back to the grid's search once it closes, as the Library was.
        MediaPreviewWin.show(files, at: index, over: window, store: store) { [weak self] in self?.focusLibrary() }
    }

    func openEasel(_ id: UUID?) {
        guard let window, !closing else { return }
        if let editor = captureEditor ?? WinEasels.shared.active {
            editor.activate()
            return
        }
        let editor = CaptureEditorWin(host: window, store: store, easel: id)
        guard editor.show() else { showToast(L10n.tr("Couldn’t open this Easel")); return }
        captureEditor = editor
        editor.onClose = { [weak self] in
            guard let self else { return }
            self.captureEditor = nil
            if !self.closing {
                if self.libraryPage != nil { self.focusLibrary() }
                else { self.focusContent() }
            }
        }
    }

    func removeEasel(_ entry: EaselDocuments.Entry) {
        guard let window, !closing else { return }
        if WinEasels.shared.active?.boardID == entry.id {
            showToast(L10n.tr("Close the Easel first"))
            return
        }
        let sheet = AppDialog(title: L10n.tr("Move to Recycle Bin"), message: entry.title,
                              actions: [DialogAction(L10n.tr("Delete"), role: .destructive), DialogAction(L10n.tr("Cancel"), role: .cancel)])
        sheet.present(over: window) { [weak self] index in
            guard let self, index == 0, !self.closing, WinEasels.shared.active?.boardID != entry.id else { return }
            if !WinEasels.shared.recycle(entry) { self.showToast(L10n.tr("Couldn’t remove this Easel")) }
            WinEasels.shared.reload()
        }
    }

    func focusLibrary() {
        guard libraryPage != nil, !closing else { return }
        window.focusXAML()
        library.focusSearch()
    }

    func closeLibrary() {
        guard libraryPage != nil, !closing else { return }
        libraryPage = nil
        setLibraryShown(false)
        if !commandBar.isOpen { focusContent() }
    }

    /// Escape a page didn't use leaves the Library, if the page has the keyboard while it is open.
    /// A shortcut the page left alone runs now (Prefer Websites, Use Both's first press).
    func page(_ page: WebPage, handleUnhandledKey key: KeyPress) -> Bool {
        if fullscreenEscape(key, origin: .pageLeftIt) { return true }
        guard libraryPage != nil, key.keyCode == 0x1B, !key.control, !key.shift, !key.alt, !key.isRepeat else {
            guard !key.isRepeat || key.keyCode == 0x09, let action = WinShortcutRouting.pageLeft(key, browser: self) else { return false }
            return perform(action.id)
        }
        _ = try? dispatcher.tryEnqueue { [weak self] in self?.closeLibrary() }
        return true
    }

    func confirmClearArchive() {
        guard !closing, !store.archive.isEmpty, clearArchiveSheet == nil else { return }
        let sheet = AppDialog(title: L10n.tr("Are you sure you’d like to Clear Archive?"),
                              message: L10n.tr("This action is permanent."),
                              actions: [DialogAction(L10n.tr("Clear Archive"), role: .destructive),
                                        DialogAction(L10n.tr("Cancel"), role: .cancel)])
        clearArchiveSheet = sheet
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            sheet.present(over: self.window) { [weak self] answer in
                guard let self else { return }
                self.clearArchiveSheet = nil
                guard !self.closing else { return }
                if answer == 0 { self.store.clearArchive() }
                self.focusContent()
            }
        }
    }

    func previewArchived(_ id: UUID) {
        guard let archived = store.archive.first(where: { $0.id == id }) else { return }
        guard let url = archived.previewURL else { return restoreArchived(id) }
        // Stock CEF Peeks have a regular request context. Keep a private preview private.
        if isIncognito {
            store.createTab(url: url, window: windowID)
            closeLibrary()
        } else {
            host?.openPeek(url: url, over: self, fromTab: nil)
        }
    }

    func restoreArchived(_ id: UUID) {
        guard let archived = store.archive.first(where: { $0.id == id }) else { return }
        var routed: UUID?
        if let url = archived.previewURL {
            switch store.settings.destination(forRestoredURL: url) {
            case .space(let space)?: routed = space
            case .littleWindow(let space)?:
                let target = space.flatMap { store.space($0) != nil && !store.isStandalone(space: $0) ? $0 : nil }
                // Keep the archived copy if creation failed.
                if host?.openLinkInLittleWindow(url, space: target, fromTab: nil) == true { store.removeFromArchive(id) }
                return
            case .mostRecentSpace?, nil: break
            }
        }
        guard let tab = store.restoreArchived(id, select: false, into: routed) else { return }
        let restored = tab.id
        let title = store.spaceID(ofItem: restored).flatMap { store.space($0)?.title } ?? ""
        showToast(TabRestoredToast.text(spaceTitle: title), action: ToastView.Action(title: L10n.tr("View")) { [weak self] in
            guard let self, self.store.item(restored)?.isTab == true else { return }
            self.closeLibrary()
            let target = self.isStandalone ? self.host?.browserWindows.first(where: { !$0.isStandalone && !$0.closing }) : self
            guard let target else { return }
            self.store.selectTab(restored, window: target.windowID)
            target.activate()
        })
    }
}

extension BrowserWindow: SidebarActions {
    func dragFromEmptySidebar() {
        guard !closing, libraryPage == nil, !window.isFullscreen,
              SidebarWindowDrag.movesWindow(in: .emptySpace, disableEmptySpaceDrag: store.settings.disableSidebarEmptyWindowDrag) else { return }
        cra_window_drag_from_sidebar(hwnd)
    }

    func addSplitView() { addSplitPane() }
    func moveBlankWindow(toSpace id: UUID) {
        let root = store.focusedSpace(window: windowID).todayContainerID
        let rows = store.children(of: root).map(\.id)
        confirmMove(rows, toSpace: id) { [weak self] in
            guard let self, self.store.children(of: root).map(\.id) == rows else { return }
            self.host?.moveBlankWindow(self, toSpace: id)
        }
    }

    private func moveAndFollow(_ id: UUID, to space: UUID, folder: UUID? = nil) {
        let before = libraryPage == nil ? nil : shownForLibraryPick
        let row = store.splitContaining(id)?.id ?? id
        confirmMove([row], toSpace: space) { [weak self] in
            guard let self, (self.store.splitContaining(id)?.id ?? id) == row else { return }
            if let folder {
                guard self.store.spaceID(ofItem: folder) == space else { return }
                guard self.store.moveTabToFolder(id, folder: folder, window: self.windowID) else { return }
            } else {
                guard self.store.moveTabAndFollow(id, toSpace: space, window: self.windowID) else { return }
            }
            if let before { self.closeLibraryAfterPick(before) }
        }
    }

    /// Ask only for user-initiated moves. An automatic redirect has no one to answer it.
    func confirmMove(_ ids: [UUID], toSpace space: UUID, move: @escaping @MainActor () -> Void) {
        guard !closing, store.space(space) != nil,
              ids.allSatisfy({ store.item($0) != nil && store.isIncognito(item: $0) == store.isIncognito(space: space) }) else { return }
        let key = #"Software\Cra"#
        let bypass = "shouldBypassConfirmInterProfileMoveDialog"
        guard let question = store.profileMove(ids, toSpace: space), WinRegistry.string(key, bypass) != "1" else { return move() }
        let destination = store.profilePath(space: space)
        let dialog = AppDialog(title: question.title, message: question.message, actions: [DialogAction(question.confirm), .cancel],
                               suppressionTitle: L10n.tr("Don’t ask again"))
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing, let window = self.window else { return }
            dialog.present(over: window) { [weak self] picked in
                guard let self, !self.closing, picked == 0,
                      self.store.profilePath(space: space) == destination,
                      self.store.profileMove(ids, toSpace: space) == question else { return }
                if dialog.isSuppressed { _ = WinRegistry.setString(key, bypass, "1") }
                move()
            }
        }
    }
    func tearOffTab(_ id: UUID, atScreenX x: Int, y: Int) { host?.tearOffTab(id, atScreenX: x, y: y, from: self) }
    /// Set Profile ▸ New Profile… on a space's menu: the space starts ticked.
    func newProfile(forSpace id: UUID) { showNewProfile(ticked: [id]) }

    /// The tab's mute is saved (`Tab.muted` in sidebar.json), so its next page and a relaunch keep it.
    func toggleMute(_ id: UUID) {
        guard let tab = store.item(id)?.tab else { return }
        store.setMuted(id, !tab.muted)
        pages[id]?.setAudioMuted(!tab.muted)
    }

    /// This window's loaded pages for Pause All Media (a sleeping tab has none), each with how
    /// to bring it on screen.
    func mediaPauseTargets() -> [PauseAllMedia.Target] {
        pages.sorted { $0.key.uuidString < $1.key.uuidString }.map { id, page in
            let space = store.spaceID(ofItem: id, window: windowID)
            return PauseAllMedia.Target(page: MediaPause.Page(id: id, window: windowID, space: space,
                                                              profile: space.flatMap { store.space($0)?.profileID }, loaded: true),
                                        web: page, title: store.item(id)?.displayTitle ?? page.currentTitle,
                                        show: { [weak self] in
                                            guard let self, !self.closing else { return }
                                            self.store.selectTab(id, window: self.windowID)
                                            self.activate()
                                        })
        }
    }

    /// Rename…'s field takes the keyboard with its text selected, as the Mac's does.
    func focusRenameField(_ field: TextBox) {
        window.focusXAML()
        _ = try? field.focus(.programmatic)
        try? field.selectAll()
    }

    /// Return, Escape or a click elsewhere ended a rename: keys back to the page.
    func renameEnded() { focusContent() }

    /// Arc's Back to Pinned Page (resetTab): the pinned tab goes back to its pinned page, with its
    /// name and icon, and its page loads it (MainWindowController.resetPinnedTab).
    func resetPinnedTab(_ id: UUID) {
        guard let home = store.resetPinnedTab(id) else { return }
        pages[id]?.loadURL(home)
    }

    /// Edit Pinned Page ▸ Edit… (the Mac's MainWindowController.editPinnedURL, #54): a tab on its
    /// pinned page goes to the new one; one away from it keeps its page.
    /// Arc's Rename Tab… card (TabRenameDialog, #1372) with the name selected in its field: Rename
    /// (Return) keeps the typed name as the tab's own, an emptied field gives the page's title back,
    /// Cancel (Escape) changes nothing. The name shows on the row once the tab leaves Favorites.
    func nameTodayHeader(_ ids: [UUID]) {
        guard !closing, store.tabsForNewHeader(ids) != nil else { return }
        let dialog = AppDialog(title: L10n.tr("New Tab Header"), actions: [DialogAction(L10n.tr("Create")), .cancel],
                               input: "", placeholder: L10n.tr("Header name"), requiresInput: true)
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            dialog.present(over: self.window) { [weak self, dialog] picked in
                guard let self, !self.closing else { return }
                self.focusContent()
                guard picked == 0, let header = self.store.createTabHeader(named: dialog.input ?? "", with: ids) else { return }
                self.sidebar.picks.clear()
                self.store.setExpanded(header, true, window: self.windowID)
            }
        }
    }

    func renameFavorite(_ id: UUID) {
        guard !closing, let item = store.item(id) else { return }
        let shown = item.displayTitle
        let dialog = AppDialog(title: TabRenameDialog.title, actions: TabRenameDialog.actions, input: shown)
        // After the key or click that asked, as the quit sheet shows.
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            dialog.present(over: self.window) { [weak self, dialog] picked in
                guard let self else { return }
                if let host = HWND(bitPattern: self.hwnd) { _ = SetForegroundWindow(host) }
                self.focusContent()
                guard picked == 0, let now = self.store.item(id),
                      case .rename(let name) = TabRenameDialog.outcome(dialog.input ?? "", shown: shown, hasOwnName: now.title != nil)
                else { return }
                self.store.rename(id, to: name)
            }
        }
    }

    func openInNewTab(_ url: String) {
        store.createTab(url: url, window: windowID)
    }

    /// A plugin's live folder in `space` (the Mac's SidebarMenus.addPluginFolder): a plugin that
    /// needs an address asks for it on Arc's card first, then the folder is made with the plugin's
    /// default filters and its sign-in text, opened, and fetched at once.
    func addLiveFolder(plugin pluginID: String, space: UUID) {
        guard !closing, !store.isStandalone(space: space), let entry = LiveFolderPluginStore.shared.entries[pluginID] else { return }
        let store = store, windowID = windowID
        let create: @MainActor ([String: String]) -> Void = { [weak self] settings in
            Task { @MainActor in
                do {
                    var configuration = try LiveFolderManager.configuration(entry: entry, settings: settings,
                        filters: entry.presentation.filters.filter(\.enabledByDefault).map(\.id))
                    try await LiveFolderManager.shared.updateSignIn(&configuration, entry: entry)
                    guard let folder = store.createPluginFolder(configuration, title: entry.presentation.folderTitle, inSpace: space,
                                                                legacySource: entry.package.manifest.legacySource) else { return }
                    if let interval = entry.presentation.defaultRefreshInterval {
                        store.updateLiveFolder(folder.id) { $0.refreshInterval = interval }
                    }
                    store.setExpanded(folder.id, true, window: windowID)
                    LiveFolderManager.shared.refresh(folder.id, force: true)
                } catch {
                    self?.showMessage("Could not add live folder", error.localizedDescription)
                }
            }
        }
        guard let setup = entry.presentation.setup else { return create([:]) }
        let dialog = AppDialog(title: setup.title, message: setup.message, actions: [DialogAction(L10n.tr("Add Folder")), .cancel],
                               input: "", placeholder: setup.placeholder, width: 496, buttonSpacing: 30, buttonOutset: 0)
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            dialog.present(over: self.window) { [weak self, dialog] picked in
                guard let self, picked == 0 else { return }
                let input = (dialog.input ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard let address = LiveFolderPluginConfiguration.normalizedAddress(input.isEmpty ? setup.defaultValue : input,
                                                                                       allowQuery: setup.allowQuery == true) else {
                    _ = try? self.dispatcher.tryEnqueue { [weak self] in self?.showMessage(setup.invalidTitle, setup.invalidMessage) }
                    return
                }
                create([setup.key: address])
            }
        }
    }

    /// Arc asks first ("Delete your %@ Live Folder?") and says how to get it back.
    func confirmDeleteLiveFolder(_ id: UUID) {
        guard !closing, let item = store.item(id) else { return }
        let dialog = AppDialog(title: "Delete your \(item.title ?? "Pull Requests") Live Folder?",
                               message: "You can restore this folder at any time by right-clicking the sidebar.",
                               actions: [DialogAction(L10n.tr("Delete Folder"), role: .destructive), .cancel])
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            dialog.present(over: self.window) { [weak self] picked in
                if picked == 0 { self?.store.deleteFolder(id) }
            }
        }
    }

    /// Copies a crabrowser.app link (FolderShareLink) after Arc's warning, unless "Never show me this again." was ticked
    /// (the Mac's SidebarMenus.confirmShare), and says `toast`.
    func copyShareLink(_ link: String, kind: String, toast: String) {
        guard !closing, shareLinkSheet == nil else { return }
        let copy: @MainActor () -> Void = { [weak self] in
            guard WinShell.copy(link) else { return }
            self?.showToast(toast)
        }
        let key = #"Software\Cra"#
        if WinRegistry.string(key, ShareLinkPrompt.skipsWarningKey) == "1" { return copy() }
        let sheet = AppDialog.shareLink(kind: kind)
        shareLinkSheet = sheet
        // After the menu's click, as Delete Space's question.
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { self?.shareLinkSheet = nil; return }
            sheet.present(over: self.window) { [weak self] picked in
                guard let self else { return }
                self.shareLinkSheet = nil
                if picked == 0 {
                    if sheet.isSuppressed { _ = WinRegistry.setString(key, ShareLinkPrompt.skipsWarningKey, "1") }
                    copy()
                }
                self.focusContent()
            }
        }
    }

    /// An OK-only card with `title` and `message` over this window.
    private func showMessage(_ title: String, _ message: String) {
        guard !closing else { return }
        AppDialog(title: title, message: message).present(over: window) { _ in }
    }

    /// Arc's Join next video conference (Ctrl+Shift+J on the Mac? none on Windows by default):
    /// the call on now, or the next one today, from a watched Calendar favorite, in a new tab.
    private func joinNextMeeting() {
        guard let url = LiveCalendarWin.shared.nextCall()?.meetingURL else { return }
        openInNewTab(url)
    }

    func open(_ url: String, inTab id: UUID) {
        guard store.item(id)?.tab != nil else { return }
        if let page = pages[id] { page.loadURL(url) } else { store.updateTab(id, url: url) }
        store.selectTab(id, window: windowID)
    }

    func editPinnedURL(_ id: UUID) {
        guard !closing, let window, let tab = store.item(id)?.tab, store.isPinned(id), tab.liveItemURL == nil else { return }
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            self.editPinnedDialog.present(over: window, url: tab.savedURL, onSave: { [weak self] url in
                guard let self, let before = self.store.item(id)?.tab, self.store.setPinnedURL(id, to: url),
                      before.url == before.savedURL, before.url != url else { return }
                self.pages[id]?.loadURL(url)
            }, onDone: { [weak self] in
                guard let self else { return }
                if let host = HWND(bitPattern: self.hwnd) { _ = SetForegroundWindow(host) }
                self.focusContent()
            })
        }
    }

    /// Quick Actions… (Discussion #1686): the aliases' card over this window (the Mac opens it over Settings).
    func showQuickActions() {
        guard !closing, let window else { return }
        if commandBar.isOpen { commandBar.close() }
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            self.quickActionsDialog.present(over: window, onDone: { [weak self] in
                guard let self else { return }
                if let host = HWND(bitPattern: self.hwnd) { _ = SetForegroundWindow(host) }
                self.focusContent()
            })
        }
    }

    /// Arc's Ctrl-click (the Mac's ⌘-click) on the favicon of a pinned tab away from its page,
    /// Separate From Pinned Tab (#139): the page moves to a new Today tab at the top, the pinned
    /// tab goes back to its page and stays open (MainWindowController.separatePinnedTab).
    func separatePinnedTab(_ id: UUID) {
        guard let home = store.separateFromPinnedTab(id)?.home else { return }
        pages[id]?.loadURL(home)
        store.selectTab(id, window: windowID)
    }

    /// Reset all tabs in this Space: every pinned tab of the space in front that is away from its
    /// pinned page, folders included.
    private func resetAllPinnedTabs() {
        let space = store.focusedSpace(window: windowID)
        for t in store.tabs(under: space.pinnedContainerID) where t.tab.map({ $0.url != $0.savedURL }) == true {
            resetPinnedTab(t.id)
        }
    }

    /// Today tabs are archived. Pinned tabs and favorites stay; they unload and return to
    /// their pinned page (Arc's close-on-pinned behaviour, MainWindowController.closeTab).
    func closeTab(_ id: UUID) {
        guard let item = store.item(id), item.isTab else { return }
        if store.isPinned(id) {
            // A pinned split closes as one: every pane unloads and goes back to its page. When it
            // was the open tab, the pages it was on go where Ctrl+Shift+T takes them back from (#566).
            let panes = store.paneTabIDs(for: id)
            let wasSelected = store.selectedTabID(window: windowID).map(panes.contains) ?? false
            for p in store.closePinnedTab(id, wasOpen: wasSelected) {
                pages[p]?.close()
                pages[p] = nil
            }
            // Arc goes back to the tab shown before this one if its page is still loaded, and
            // otherwise shows nothing (CloseSuccessor). The panes were just unloaded, so they
            // don't count.
            if wasSelected { store.selectTab(store.closeSuccessor(ofPinned: id, window: windowID), window: windowID) }
        } else {
            store.archiveTab(id, reason: .manual)
        }
    }

    /// "+ New Tab", Ctrl+T: the command bar, making a new tab.
    func beginNewTab() {
        // New tab opens ▸ Home Page: a New Tab showing the page, the bar on its box (CraCore HomePage.newTab).
        if HomePage.newTab(opens: store.settings.newTabOpens, homeShown: homeShown, forGroup: false, standalone: isStandalone) == .homeTab {
            if commandBar.isOpen { commandBar.close() }
            openHomeTab()
            return
        }
        openCommandBar(.newTab)
    }

    /// New Tab in Group (Open folders on cards): the bar for a new tab, which opens at the group's end.
    func newTabInGroup(_ id: UUID) {
        pendingBarGroup = id
        openCommandBar(.newTab)
    }

    func addPane(toSplit id: UUID) {
        guard let last = store.children(of: id).last(where: \.isTab) else { return }
        store.selectTab(last.id, window: windowID)
        addSplitPane()
    }
}

// MARK: - Chromium → window

extension BrowserWindow: WebPageDelegate {
    /// A page went into or out of its own full screen (a video): Esc and F11 are its meanwhile.
    func page(_ page: WebPage, didChangeFullscreen fullscreen: Bool) {
        if fullscreen { fullscreenPages.insert(ObjectIdentifier(page)) } else { fullscreenPages.remove(ObjectIdentifier(page)) }
    }

    func rendererEnded(_ page: WebPage) {
        _ = try? dispatcher.tryEnqueue { [weak self, weak page] in
            guard let self, !self.closing, let page, page === self.shownPage,
                  let (text, action) = page.crashNotice() else { return }
            self.showToast(text, action: action)
        }
    }

    func page(_ page: WebPage, didChangeTitle title: String) {
        guard let id = tabID(of: page) else { return }
        store.updateTab(id, title: title)
        // A title set while the page loads or just after (Linear's issue, put in by its script) goes in its
        // visit (HistoryTitle, the Mac's BrowserManager).
        if !page.isIncognito, historyTitles[id, default: HistoryTitle()].takes(at: Date()) {
            store.retitleVisit(url: historyTitles[id]?.visit ?? page.currentURL, title: title)
        }
    }

    func page(_ page: WebPage, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {
        if let id = tabID(of: page) {
            if loading { historyTitles[id, default: HistoryTitle()].started() } else { historyTitles[id]?.stopped() }
        }
        if !loading { savePageList(page) }
        // Every page's clock, shown or not: a tab the window comes to mid-load shows the bar as far along.
        _ = loadClocks[ObjectIdentifier(page), default: LoadingIndicator.Clock()].update(isLoading: loading, now: clock.now)
        if page === shownPage { syncToolbar() } else { syncPaneBars() }
        if page === shownPage { syncLoadingBar(animated: true) }
        // Whether the page can go back is only known now (SidebarAddressField.address).
        if page === shownPage, !loading { showAddress(shownAddress) }
    }

    /// The link under the pointer, or "" as it leaves (CEF's OnStatusMessage): the preview over
    /// that page's pane, as the Mac's sits over the pane of the link in a split.
    func page(_ page: WebPage, didChangeStatusMessage message: String) {
        guard !closing, let id = tabID(of: page), pages[id] === page else { return }
        if message.isEmpty {
            // linkPreviewTab stays: the preview waits and fades out over that page's pane.
            guard linkPreviewTab == id else { return }
            linkPreview?.hide()
            return
        }
        guard paneIDs.contains(id) || id == shownTabID else { return }
        linkPreviewTab = id
        linkPreview?.show(status: message)
    }

    private func makeLinkPreview() {
        let preview = LinkPreviewView(owner: hwnd)
        // ⇧ says "in Peek" only where a Shift-click peeks: never in a private window, which has none.
        preview.peekOnShiftClick = { [weak self] in
            guard let self else { return false }
            return !self.isIncognito && self.store.settings.peekOnShiftClick
        }
        preview.optionCommandOpensLittleWindow = { [weak self] in
            guard let self else { return false }
            return !self.isIncognito && self.store.settings.littleWindowOnOptionCommandClick
        }
        // A dark shade of the focused space's colour, as Arc's (#1771).
        preview.themeColor = { [weak self] in
            guard let self else { return nil }
            return self.store.focusedSpace(window: self.windowID).theme.resolved(systemDark: WinAppearance.isDark).paletteSource
        }
        preview.page = { [weak self] in
            guard let self, let window = self.window, let host = HWND(bitPattern: self.hwnd), !IsIconic(host) else { return nil }
            let frame = self.linkPreviewTab.flatMap { self.paneFrames[$0] } ?? window.contentFrame
            var bottomLeft = POINT(x: frame.x, y: frame.y + frame.height)
            _ = ClientToScreen(host, &bottomLeft)
            return (bottomLeft.x, bottomLeft.y, frame.width, window.scale)
        }
        linkPreview = preview
    }

    func page(_ page: WebPage, didReportBackgroundColor hex: String) {
        if page === shownPage { placeLoadingBar() }
    }

    /// Arc's loading bar follows the page in front (LoadingIndicator.Clock): a pulsing pill for
    /// a load's first 3 s, then the sweeping track, whether or not the page answered (#942), and
    /// the flash once it's done.
    private func syncLoadingBar(animated: Bool) {
        guard let loadingBar, !closing else { return }
        loadingBarCheck?.cancel()
        loadingBarCheck = nil
        // Pages that went take their clocks along.
        var live = Set(pages.values.map(ObjectIdentifier.init))
        if let page = shownPage { live.insert(ObjectIdentifier(page)) }
        loadClocks = loadClocks.filter { live.contains($0.key) }
        var phase = LoadingIndicator.Phase.hidden
        if let page = shownPage {
            let update = loadClocks[ObjectIdentifier(page), default: LoadingIndicator.Clock()]
                .update(isLoading: page.isLoading, now: clock.now)
            phase = update.phase
            // The pill widens on its own 3 s in, with no event from the page.
            if let after = update.recheck {
                loadingBarCheck = clock.after(after) { [weak self] in self?.syncLoadingBar(animated: true) }
            }
        }
        placeLoadingBar()
        loadingBar.set(phase, animated: animated)
    }

    /// Settings ▸ Advanced ▸ Power saving mode (#1068): while it saves power, only the window in
    /// use moves its loading bar, and one behind holds it still (LoadingIndicator.animates). An
    /// activation change refreshes the window, and so does the setting; the battery is read then.
    private func syncLoadingBarMotion() {
        guard let loadingBar, let window else { return }
        let saving = store.settings.powerSaving.isActive(onBattery: WinPower.onBattery)
        loadingBar.moving = LoadingIndicator.animates(isKey: window.activeLook, isMain: false, powerSaving: saving)
    }

    /// Centred over the page area in the window's top 10 DIPs (LoadingIndicator.topBand), over
    /// the developer bar while it shows, else over the page, in ink that shows on it.
    private func placeLoadingBar() {
        guard let loadingBar, !closing, let window, let host = HWND(bitPattern: hwnd) else { return }
        let area = window.contentFrame
        var top = POINT(x: area.x + area.width / 2, y: 0)
        _ = ClientToScreen(host, &top)
        let remembered = store.selectedTab(window: windowID)?.tab?.themeColor
        let ground: LoadingIndicator.Ground = switch topBar {
        case .developer: .developerBar
        case .toolbar: .toolbar(ToolbarColor.hex(reported: nil, remembered: remembered))
        case .none: .page(shownPage?.backgroundColor)
        }
        let light = LoadingIndicator.lightInk(on: ground, themeDark: store.focusedSpace(window: windowID).theme.isDark,
                                              canvasDark: WinAppearance.isDark)
        loadingBar.place(centreX: top.x, top: top.y, scale: window.scale, lightInk: light, visible: !IsIconic(host))
    }

    // MARK: Back and Forward history

    /// The menu opens with the rows read last for this page (none for another page), then fills
    /// in from Chromium's answer (DevTools `Page.getNavigationHistory`, as on the Mac).
    private func openHistoryMenu(_ direction: BackForwardMenu.Direction) {
        fillHistoryMenu(direction)
        guard let page = shownPage else { return }
        page.sendDevToolsMethod("Page.getNavigationHistory") { [weak self, weak page] json, _ in
            guard let self, let page, page === self.shownPage, let json else { return }
            let id = ObjectIdentifier(page)
            if self.historyPage != id {
                self.historyPage = id
                self.historyRows = [:]
            }
            let rows = BackForwardMenu.rows(history: json, direction: direction)
            guard rows != self.historyRows[direction] else { return }
            self.historyRows[direction] = rows
            self.fillHistoryMenu(direction)
        }
    }

    private func fillHistoryMenu(_ direction: BackForwardMenu.Direction) {
        let menu = direction == .back ? backMenu : forwardMenu
        menu.items.clear()
        let current = shownPage.map(ObjectIdentifier.init)
        let rows = current != nil && current == historyPage ? historyRows[direction] ?? [] : []
        guard !rows.isEmpty else {
            let none = UI.menuItem(direction == .back ? "No Earlier Pages" : "No Later Pages") {}
            none.isEnabled = false
            menu.items.append(none)
            return
        }
        for row in rows {
            menu.items.append(UI.menuItem(row.title) { [weak self] in self?.goToHistoryEntry(row.entryID) })
        }
    }

    private func goToHistoryEntry(_ entryID: Int) {
        shownPage?.sendDevToolsMethod("Page.navigateToHistoryEntry", params: #"{"entryId":\#(entryID)}"#) { _, _ in }
    }

    // MARK: Reader

    /// View ▸ Show Reader (Ctrl+Alt+R; MainWindowController.toggleReader): the shown tab's article
    /// over its page, or the page again if Reader shows.
    private func toggleReader() {
        guard let id = shownTabID, let page = pages[id], let window else { return }
        if readers[id] != nil { return closeReader(id) }
        let url = page.currentURL
        guard ReaderArticle.readable(url: url) else { return showToast(L10n.tr("No article to read on this page")) }
        page.sendDevToolsMethod("Runtime.evaluate", params: ReaderArticle.evaluateParams(ReaderArticle.jsonScript)) { [weak self, weak page] reply, _ in
            guard let self, !self.closing, let page, self.pages[id] === page, self.readers[id] == nil else { return }
            guard let article = ReaderArticle(devToolsReply: reply) else {
                if id == self.shownTabID { self.showToast(L10n.tr("No article to read on this page")) }
                return
            }
            let reader = ReaderOverlay(tabID: id, article: article, settings: self.store.settings.reader, owner: window, parent: self.hwnd,
                                       frame: self.paneFrames[id] ?? self.contentFrame(), profilePath: page.profilePath, sourceURL: url)
            reader.onClose = { [weak self] in self?.closeReader(id) }
            reader.onLink = { [weak self] link, newTab in self?.followReaderLink(link, newTab: newTab, from: id) }
            reader.onSettings = { [weak self] settings in
                guard let self, self.store.settings.reader != settings else { return }
                self.store.settings.reader = settings  // every window's readers take it in their refresh
            }
            reader.onKey = { [weak self, weak page] key in
                guard let self, let page else { return false }
                return self.page(page, handleKey: key)
            }
            reader.onUnhandledKey = { [weak self, weak page] key in
                guard let self, let page else { return false }
                return self.page(page, handleUnhandledKey: key)
            }
            self.readers[id] = reader
            print("Cra: reader open: \(article.text.count) characters")
            self.syncReaders()
            if id == self.shownTabID { reader.focus() }
        }
    }

    private func closeReader(_ id: UUID) {
        guard let reader = readers.removeValue(forKey: id) else { return }
        reader.close()
        // The keys go back to the page it covered.
        if id == shownTabID, let page = pages[id] { page.setFocused(true) }
    }

    /// A link in the article: it opens in the tab, which leaves Reader, or with Ctrl in a new tab behind.
    private func followReaderLink(_ url: String, newTab: Bool, from id: UUID) {
        if newTab {
            store.openLinkTab(url, from: id, inBackground: true, window: windowID)
            return
        }
        closeReader(id)
        pages[id]?.loadURL(url)
    }

    /// Readers over the pages on screen, at their panes; hidden with their tab; gone with their
    /// page. Each takes the app's reading settings (the Aa menu in any window). Run from refresh(),
    /// so the settings are observed, and as the window moves or lays out.
    private func syncReaders() {
        guard !readers.isEmpty, !closing else { return }
        let settings = store.settings.reader
        guard let window else { return }
        for (id, reader) in readers {
            guard let page = pages[id], !page.isClosed else {
                closeReader(id)
                continue
            }
            reader.apply(settings)
            let onScreen = page.isVisible && (id == shownTabID || paneIDs.contains(id)) && libraryPage == nil
            reader.place(onScreen ? (paneFrames[id] ?? contentFrame()) : nil, host: hwnd, scale: window.scale)
        }
    }

    // MARK: Boosts

    /// Whether the page at `url` lights the site controls button (BoostSparks.lit): a Boost of the
    /// user's own is on for its site, with Boosts on. Cra's built-in Boosts don't.
    private func boostLit(_ url: String) -> Bool {
        guard store.settings.boostsEnabled, !url.isEmpty else { return false }
        return BoostSparks.lit(url: url, boosts: WinBoosts.shared.boosts, isBuiltIn: BuiltInBoosts.isBuiltIn)
    }

    func page(_ page: WebPage, didChangeCommittedLoad committed: Bool) {
        // Another page starts: its titles wait for its own visit.
        if !committed, let id = tabID(of: page) { historyTitles[id]?.leaves() }
        if page === shownPage { syncLoadingBar(animated: true) }
    }

    func page(_ page: WebPage, didChangeURL url: String) {
        guard let id = tabID(of: page) else { return }
        if siteOrigin?.tab == id, siteOriginHost != AppSettings.filterHost(url) { hideSiteControlCenter() }
        store.updateTab(id, url: url)
        routeNewTab(id, page: page, url: url)
        if !store.isIncognito(item: id) { LiveFolderManager.shared.pageChanged(tab: id, to: url) }
        if page === shownPage { showAddress(url) }
        page.applyStyles(store.settings, newDocument: true)
        // The page went elsewhere: its Reader goes (BrowserManager.leaveReader on the Mac).
        if let reader = readers[id], reader.sourceURL != url { closeReader(id) }
        // The translate button waits for the new page to say its language.
        if translations[id]?.url != url, translations[id] != nil {
            translations[id] = nil
            syncTranslate()
        }
        // A quiet page that navigates leaves the player; a playlist moving on keeps its card.
        playerPages[id] = nil
        playerAwaitingPip[id] = nil
        nowPlaying.navigated(id, audible: sidebar.audibleTabIDs.contains(id))
        syncNowPlaying()
    }

    func page(_ page: WebPage, didFinishLoadingURL url: String, statusCode: Int) {
        if let id = tabID(of: page) {
            // A new tab's first page is in: the redirect grace starts (LinkRedirectState).
            if url.hasPrefix("http") { redirectStates[id]?.noteLoadFinished(at: Date()) }
            detectLanguage(page, tab: id)
            page.applyStyles(store.settings, newDocument: true, runScript: true)
        }
        guard let id = tabID(of: page), !store.isIncognito(item: id) else { return }
        historyTitles[id, default: HistoryTitle()].finished(at: Date(), visit: url)
        for gone in Array(historyTitles.keys) where store.item(gone) == nil { historyTitles[gone] = nil }
        // Not in a container's tab (#1535): Cra's history isn't kept per container, so emptying one container would
        // take every space's pages out of the command bar (TabContainerRule.clearsCommandBarHistory).
        if TabContainerRule.clearsCommandBarHistory(inContainer: store.container(ofItem: id)) {
            if url.hasPrefix("chrome://settings") { watchClearBrowsingData(page) }
            if DeletedHistoryPages.watches(url) { page.watchDeletedPages(in: store, dispatcher: dispatcher) }
        }
        store.recordVisit(url: url, title: page.currentTitle, profile: store.profileID(item: id))
    }

    /// Chrome's Delete browsing data dialog runs in the page; the command bar's history is Cra's.
    /// Hear its Delete and clear the same history (BrowserManager.watchClearBrowsingData).
    private func watchClearBrowsingData(_ page: WebPage) {
        page.sendDevToolsMethod("Runtime.evaluate", params: BrowsingDataClear.watchParams) { [weak self, weak page] result, _ in
            guard let self, let page, let message = BrowsingDataClear.stringResult(result) else { return }
            if let range = BrowsingDataClear.historyRange(messageJSON: message, now: Date()) { self.store.clearHistory(range) }
            if page.currentURL.hasPrefix("chrome://settings") { self.watchClearBrowsingData(page) }
        }
    }

    /// Kept under the page's host and the tab's own key, as the Mac's BrowserManager does: the tab
    /// takes its own, so tabs on one host keep their icons, across a relaunch too (#211, #291).
    func page(_ page: WebPage, didLoadFavicon png: Data, forURL iconURL: String) {
        guard let id = tabID(of: page), let tab = store.item(id)?.tab,
              let site = FaviconKey.sectionKey(for: tab.url) ?? tab.faviconKey.map(FaviconKey.siteKey(of:)) else { return }
        let key = FaviconKey.key(site: site, tabID: id)
        let persist = !page.isIncognito && !store.isIncognito(item: id)
        let keys = persist ? Array(FaviconKey.chain(of: key).reversed()) : [key]
        Favicons.shared.store(png: png, forKeys: keys, persist: persist)
        store.setFaviconKey(id, key)
    }

    func page(_ page: WebPage, didReportThemeColor hex: String) {
        if let id = tabID(of: page) { store.setThemeColor(id, hex) }
    }

    /// In the space of the tab it came from, right below it when that is a Today tab
    /// (SidebarStore.openLinkTab, #202).
    /// Air Traffic Control first (#868): a link whose address a route sends to another space opens
    /// there, behind and unread for a background tab. A link tab that stays may still move when its
    /// first page redirects to a routed address (routeNewTab).
    func page(_ page: WebPage, requestsNewTabWithURL url: String, inBackground background: Bool) {
        openLinkTab(url, from: tabID(of: page), inBackground: background)
    }

    /// A link's new tab, from tab `source` of this window (BrowserManager.openLinkTab); one behind the page loads at once.
    func openLinkTab(_ url: String, from source: UUID?, inBackground background: Bool) {
        // cra:// is Cra's scripting scheme; a page must not drive it.
        guard !url.lowercased().hasPrefix("cra:") else { return }
        let space = source.flatMap { store.spaceID(ofItem: $0) } ?? store.focusedSpaceID(window: windowID)
        let target = linkRouteSpace(url, incognito: isIncognito, space: space)
        if !isStandalone, let existing = store.reusableTab(for: url, in: target ?? space, referrer: source, window: windowID) {
            store.selectTab(existing, in: target ?? space, window: windowID)
            return
        }
        if let target {
            let tab = store.createTab(url: url, in: target, select: !background, window: windowID, referrer: source)
            if background {
                store.markUnread(tab.id, true)
                loadBehind(tab.id)
            }
            return
        }
        let tab = store.openLinkTab(url, from: source, inBackground: background, window: windowID)
        if !isIncognito { beginRedirectRouting(for: tab.id, space: space) }
        if background { loadBehind(tab.id) }
    }

    // MARK: Air Traffic Control for new tabs (#868)

    /// The space a route sends a link from a page in `space` to, nil where it opens in that space: no
    /// route, or a private or Blank Window's page (BrowserManager.linkRouteSpace).
    private func linkRouteSpace(_ url: String, incognito: Bool, space: UUID) -> UUID? {
        let standalone = incognito || store.isStandalone(window: windowID) || store.isStandalone(space: space)
        return store.settings.space(forLinkURL: url, currentSpaceID: space, isStandalone: standalone,
                                    spaceAvailable: { [store] in store.space($0) != nil && !store.isStandalone(space: $0) })
    }

    /// A new tab (a link's, or one the command bar opened) may move once, while its first page loads and
    /// for LinkRedirectState's grace after, when it redirects to a routed address (BrowserManager's).
    func beginRedirectRouting(for tabID: UUID, space: UUID?) {
        guard let space, !store.isStandalone(window: windowID), !store.isStandalone(space: space),
              !store.isPinned(tabID) else { return }
        for id in Array(redirectStates.keys) where store.item(id)?.isTab != true { redirectStates[id] = nil }
        redirectStates[tabID] = LinkRedirectState()
    }

    /// The tab's address changed: a redirect to a routed address moves a new tab to the route's space
    /// (LinkRedirectRouting). The window follows a tab it shows; one behind moves alone and is marked unread.
    private func routeNewTab(_ id: UUID, page: WebPage, url: String) {
        guard var state = redirectStates[id] else { return }
        let current = store.spaceID(ofItem: id) ?? store.focusedSpaceID(window: windowID)
        let decision = LinkRedirectRouting.decision(
            for: url, currentSpaceID: current,
            isStandalone: page.isIncognito || store.isStandalone(window: windowID) || store.isStandalone(space: current),
            isPinnedOrFavorite: store.isPinned(id) || store.isFavorite(id), inSplit: store.splitContaining(id) != nil,
            isInFront: store.selectedTabID(window: windowID) == id, state: &state, routes: store.settings.linkRoutes,
            spaceAvailable: { [store] in store.space($0) != nil && !store.isStandalone(space: $0) }, now: Date())
        redirectStates[id] = state.isTransient ? state : nil
        guard case .moveTab(let target, let follow) = decision else { return }
        // Not from inside Chromium's navigation callback: refresh() then gives the tab a page on the
        // route's profile when that differs.
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing, self.store.item(id)?.isTab == true else { return }
            if follow {
                self.store.rerouteTab(id, toSpace: target, window: self.windowID)
            } else {
                self.store.moveTab(id, toSpace: target)
                self.store.markUnread(id, true)
                // On another profile its page closes, and it loads there.
                if !self.inRightProfile(page, tab: id) { self.loadBehind(id) }
            }
        }
    }

    /// Back (Alt+Left, the header's ←, the toolbar's): the page's own history, else a tab a link
    /// opened, with no page behind, closes and the tab it came from shows again (Arc's
    /// navigateBackToReferrer, #273; MainWindowController.goBack on the Mac).
    private func goBack() {
        guard let page = shownPage else { return }
        guard let id = tabID(of: page) else { return page.goBack() }
        // The saved pages from before a relaunch come before closing to the source tab.
        if savedBack(page) { return }
        switch store.backStep(id, canGoBack: page.canGoBack) {
        case .history: page.goBack()
        case .close(let referrer):
            print("Cra: back closes tab \(id) to the tab it came from")
            store.closeToReferrer(id, referrer: referrer, window: windowID)
        case .none: break
        }
    }

    /// The link menu's Open Link in Split View and, outside a private window, in Little Window.
    func linkMenuExtras(for page: WebPage) -> [LinkMenuExtra] {
        guard let id = tabID(of: page), pages[id] === page else { return [] }
        return LinkMenuExtra.offered(splits: true, incognito: isIncognito)
    }

    /// Open Link in Split View (#257): a pane beside the page's tab, as Alt+Return does from the
    /// command bar (MainWindowController.browserManagerOpenLinkInSplit); Little Window: one for the
    /// link, in the tab's space.
    func page(_ page: WebPage, opensLink url: String, in extra: LinkMenuExtra) {
        // cra:// is Cra's scripting scheme; a page must not drive it.
        guard !url.isEmpty, !url.lowercased().hasPrefix("cra:"), let id = tabID(of: page), store.item(id) != nil else { return }
        // Arc's Ctrl+Alt-click (Chromium's split view, LittleWindowTrigger): a Little Window with Settings ▸ Tabs ▸ "Open
        // Little Window when clicking on links with Ctrl+Alt held", not from a private window. The page menu's Open Link
        // in Split View comes with no click of the page's, and stays a split.
        let click = page.lastClick
        let littleWindow = extra == .splitView
            && LittleWindowTrigger.opens(url, clickModifiers: click.modifiers, clickAge: click.age,
                                         enabled: store.settings.littleWindowOnOptionCommandClick && !isIncognito)
        if littleWindow { page.takeClick() }
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            switch littleWindow ? LinkMenuExtra.littleWindow : extra {
            case .splitView:
                self.openLinkInSplit(url, fromTab: id)
            case .littleWindow:
                self.host?.openLinkInLittleWindow(url, space: self.isIncognito ? nil : self.store.spaceID(ofItem: id), fromTab: nil)
            }
        }
    }

    /// The link in Split View beside tab `id`, the link focused; "Cannot Add New Pane" when the split is full (an
    /// Alt-click, the page menu, a Peek's Alt-click closing into the split).
    func openLinkInSplit(_ url: String, fromTab id: UUID) {
        guard !closing else { return }
        guard store.openLinkInSplit(url, from: id, window: windowID) != nil else {
            showToast(L10n.tr("Cannot Add New Pane"))
            return
        }
        refresh()
    }

    /// A blank Peek's page that only downloaded (PeekDownload, #1756), its Peek closing: kept out of sight here until
    /// its download ends, as a tab's that only downloaded (DownloadOnlyTabs), since Chromium reports the download only
    /// to it.
    func holdForDownload(_ page: WebPage, download: DownloadInfo) {
        guard !closing else { return page.close() }
        let key = ObjectIdentifier(page)
        page.delegate = self
        page.isVisible = false
        page.move(toParent: hwnd, frame: contentFrame())
        livePages.insert(key)
        let step = downloadOnly.hold(key, download: download.identifier, running: download.state == .inProgress)
        if step == .none { downloadOnlyPages[key] = page }
        self.page(page, didUpdateDownload: download)
        if step == .closePage { _ = try? dispatcher.tryEnqueue { page.close() } }
    }

    /// Arc's Peek (PeekTrigger, Settings ▸ Tabs ▸ Links): the link opens over the window and the
    /// tab stays put. Never in a private window.
    func page(_ page: WebPage, opensPeekForURL url: String, shiftClick: Bool, newTab: Bool) -> Bool {
        guard !isIncognito, !closing, !url.lowercased().hasPrefix("cra:"), let id = tabID(of: page), pages[id] === page else { return false }
        let from = page.currentURL.isEmpty ? (store.item(id)?.tab?.url ?? "") : page.currentURL
        guard PeekTrigger.opens(url, from: from, shiftClick: shiftClick, newTab: newTab, fromPinned: store.isPinned(id),
                                settings: store.settings) else { return false }
        // Not from inside Chromium's navigation callback.
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing else { return }
            // The clicked link's capsule goes with the click: the page under the Peek never hears the pointer leave
            // the link, so it stayed, beside the Peek's own (#246, PC test 18 Dec 2026).
            self.linkPreviewTab = nil
            self.linkPreview?.hideNow()
            self.host?.openPeek(url: url, over: self, fromTab: id)
        }
        return true
    }

    func page(_ page: WebPage, popupHostForURL url: String, inBackground background: Bool) -> WebPage? {
        // The popup gets a tab of its own; its page is the host Chromium opens it in.
        // Its tab keeps the one it came from, for Back (#273).
        let source = tabID(of: page)
        let space = source.flatMap { store.spaceID(ofItem: $0) }
        if !page.isIncognito, !isStandalone, store.settings.reuseExistingTabs {
            let origin = space ?? store.focusedSpaceID(window: windowID)
            let target = linkRouteSpace(url, incognito: false, space: origin) ?? origin
            if let existing = store.reusableTab(for: url, in: target, referrer: source, window: windowID) {
                // Cancel the new popup. Adopting its CEF host would replace the live tab.
                store.selectTab(existing, in: target, window: windowID)
                return nil
            }
        }
        let tab = store.createTab(url: url, in: space, select: false, window: windowID, referrer: source)
        let host = WebPage(popupHostIn: hwnd, frame: contentFrame(), url: url, incognito: page.isIncognito,
                           profilePath: page.profilePath, delegate: self)
        livePages.insert(ObjectIdentifier(host))
        host.userInfo = tab.id
        host.isVisible = false
        pages[tab.id] = host
        if !background { store.selectTab(tab.id, window: windowID) }
        return host
    }

    /// Before the page sees a key: the shortcuts that prefer Cra, and Use Both's second press of one the
    /// page kept (Settings ▸ Shortcuts, #374). The rest go to the page and come back through
    /// handleUnhandledKey if it leaves them alone (the Mac's handleReservedKey).
    func page(_ page: WebPage, handleKey key: KeyPress) -> Bool {
        if tabSwitcher?.isOpen == true { return switcherKey(key) }
        if cancelPaneMove(key) || sidebar.takeDragEscape(key) || fullscreenKey(key, page: page) || dropPicks(key) { return true }
        // Only noted: the page has it first, and hands it back (handleUnhandledKey) if it doesn't use it.
        _ = fullscreenEscape(key, origin: .reachingPage)
        switch commandBar.routeSelectionKey(key, visible: commandBarHasFront) {
        case .move: return true
        case .pass: return false
        case .shortcuts: break
        }
        // An extension's shortcut on a key Cra has no command for comes before the page, as in Chrome (#744).
        if WinShortcutRouting.action(for: key, browser: self) == nil, runExtensionShortcut(key) { return true }
        let action = WinShortcutRouting.beforePage(key, browser: self) { [weak self] action, at in self?.watchUseBoth(action, pressedAt: at) }
        guard let action else { return false }
        return perform(action.id)
    }

    /// Use Both: a press the page hasn't handed back by `UseBothPresses.answerTime` was the page's.
    /// Arc's toast says so ("Press Ctrl+W again to Close Tab", Edit the shortcut) and the next press is Cra's.
    private func watchUseBoth(_ action: KeyAction, pressedAt: TimeInterval) {
        useBothWatch = clock.after(UseBothPresses.answerTime) { [weak self] in
            guard let self, !self.closing, let text = WinShortcutRouting.keptText(action, pressedAt: pressedAt) else { return }
            self.showToast(text, action: ToastView.Action(title: "Edit the shortcut") { [weak self] in
                self?.openSettings(pane: .shortcuts)
            })
        }
    }

    /// In DevTools only their own commands, on the page they inspect: every other key is the
    /// frontend's (Ctrl+F searches the panel, Ctrl+R reloads the page from there, as in Chrome).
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

    func page(_ page: WebPage, didFindMatches count: Int, activeMatch: Int) {
        guard findVisible, page === shownPage else { return }
        findBar.report(matches: count, active: activeMatch)
    }

    func page(_ page: WebPage, didUpdateDownload download: DownloadInfo) {
        // The extension a Web Store install fetches: not the user's download, and its tab isn't one that only
        // downloaded (WebStoreTabClose.isInstallDownload).
        let pageURL = tabID(of: page).flatMap { store.item($0)?.tab?.url } ?? page.currentURL
        if WebStoreTabClose.isInstallDownload(pageURL: pageURL, downloadURL: download.url,
                                             path: download.fullPath.isEmpty ? download.suggestedName : download.fullPath) { return }
        let first = windowDownloads.insert(download.identifier).inserted
        if first {
            // Chrome's glyph would fly from the page's top left to a toolbar Cra hides; the
            // sidebar's downloads button shows the progress (ChromeDownloadAnimation on the Mac).
            cra_hide_download_started_animation()
            if download.state == .inProgress, page.isIncognito == isIncognito { throwDownloadGlyph() }
        }
        // Little Window callbacks can reach a different window: privacy belongs to the source page.
        record(download, incognito: page.isIncognito)
        // A tab whose page only downloaded closes, as Chrome's does (DownloadOnlyTabs).
        let key = ObjectIdentifier(page)
        switch downloadOnly.report(download.identifier, from: key, first: first, pageHasDocument: page.hasDocument,
                                   running: download.state == .inProgress) {
        case .none: break
        case .holdAndCloseTab:
            guard let id = tabID(of: page), pages[id] === page else { return downloadOnly.forget(key) }
            pages[id] = nil
            page.isVisible = false
            downloadOnlyPages[key] = page
            // After this callback, which comes from inside Chromium's download code.
            _ = try? dispatcher.tryEnqueue { [weak self] in self?.closeTab(id) }
        case .closeTab:
            guard let id = tabID(of: page), pages[id] === page else { return }
            _ = try? dispatcher.tryEnqueue { [weak self] in self?.closeTab(id) }
        case .closePage:
            downloadOnlyPages[key] = nil
            _ = try? dispatcher.tryEnqueue { page.close() }
        }
    }

    /// A docked or floated sidebar has a Library button. With it hidden, a temporary
    /// one appears over the page, except on a page which owns the whole screen.
    private func throwDownloadGlyph() {
        guard !closing, libraryPage == nil, let host = HWND(bitPattern: hwnd), IsWindowVisible(host), !IsIconic(host),
              GetForegroundWindow() == host, let window else { return }
        var from = POINT(x: 0, y: 0)
        guard GetCursorPos(&from) else { return }
        downloadLanding?.close()
        downloadLanding = nil
        let fullscreen = shownPage.map { fullscreenPages.contains(ObjectIdentifier($0)) } ?? false
        switch DownloadLandingButton.target(sidebarOnScreen: window.columnShows, pageFullScreen: fullscreen) {
        case .none: return
        case .page:
            let target = DownloadLandingWin(owner: window, dispatcher: dispatcher, available: { [weak self] in
                guard let self, let window = self.window, !self.closing, !window.columnShows, self.libraryPage == nil else { return false }
                return self.shownPage.map { !self.fullscreenPages.contains(ObjectIdentifier($0)) } ?? true
            }, open: { [weak self] in
                guard let self, !self.closing else { return }
                self.window.activate()
                self.showLibrary(.downloads)
            })
            downloadLanding = target
            target?.launch(from: from)
        case .sidebar:
            guard let centre = downloads.glyphCenter else { return }
            let scale = window.scale, column = window.columnOrigin
            var to = POINT(x: Int32((Double(centre.x) * scale).rounded()) + column.x,
                           y: Int32((Double(centre.y) * scale).rounded()) + column.y)
            _ = ClientToScreen(host, &to)
            let delay = DownloadFlight.launch(owner: hwnd, from: from, to: to, scale: scale, dispatcher: dispatcher)
            downloads.land(after: delay)
        }
    }

    /// Progress and failures show in the downloads list, as in Arc (it has no download toast);
    /// a finished file joins its session list (MainWindowController.browserManager(download:)).
    private func record(_ download: DownloadInfo, incognito: Bool) {
        let path = download.fullPath
        let name = path.isEmpty ? download.suggestedName : URL(fileURLWithPath: path).lastPathComponent
        let history = DownloadHistory.shared
        history.report(id: download.identifier, name: name, path: path, received: download.receivedBytes,
                       total: download.totalBytes, percent: download.percent, complete: download.state == .complete,
                       cancelled: download.state == .cancelled, failed: download.state == .interrupted,
                       paused: download.paused, incognito: incognito)
        if download.state == .complete, !path.isEmpty, finishedDownloads.insert(download.identifier).inserted {
            history.add(path: path, incognito: incognito)
        }
        if download.state == .inProgress, downloadWatchdog == nil {
            downloadWatchdog = try? dispatcher.createTimer()
            downloadWatchdog?.interval = TimeSpan(duration: 2 * 10_000_000)
            downloadWatchdog?.isRepeating = true
            downloadWatchdog?.tick.addHandler { [weak self] _, _ in self?.checkStalledDownloads() }
            try? downloadWatchdog?.start()
        }
    }

    /// Chromium goes quiet about a download whose tab closed; the disk says how it ended
    /// (DownloadHistory.settledStalled).
    private func checkStalledDownloads() {
        let history = DownloadHistory.shared
        guard history.isRunning(anyOf: windowDownloads) else {
            try? downloadWatchdog?.stop()
            downloadWatchdog = nil
            return
        }
        let fm = FileManager.default
        func size(_ path: String) -> Int64? {
            guard let value = (try? fm.attributesOfItem(atPath: path))?[.size] else { return nil }
            if let n = value as? UInt64 { return Int64(n) }
            if let n = value as? Int64 { return n }
            return (value as? NSNumber)?.int64Value
        }
        let settled = history.settledStalled(among: windowDownloads, now: Date(), fileSize: size,
                                             partialExists: { fm.fileExists(atPath: $0 + ".crdownload") })
        for (t, outcome) in settled {
            let size: Int64, state: DownloadInfo.State
            switch outcome {
            case .complete(let n): (size, state) = (n, .complete)
            case .cancelled: (size, state) = (0, .cancelled)
            }
            record(DownloadInfo(identifier: t.id, url: "", fullPath: t.path, suggestedName: t.name, receivedBytes: size,
                                totalBytes: t.total, percent: state == .complete ? 100 : t.percent, state: state), incognito: t.incognito)
        }
    }

    func page(_ page: WebPage, requestsPermissionForOrigin origin: String, kinds: PermissionKinds,
              answer: @escaping (Bool) -> Void) {
        guard !closing else { return answer(false) }
        let request = PagePermission(page: WeakPage(page), origin: origin, kinds: kinds, answer: answer)
        if permissions.add(request, tabShown: page.isVisible) { showAskingPermission() }
    }

    /// A click into another pane focuses it (Arc: the split's focusItemID follows the click). The
    /// bridge reports every mouse press in a page as well as Chromium's focus, since a page that
    /// once focused itself reports no focus on the next click into it.
    /// Not while a redraw is waiting: the panes on screen are then the old selection's, and a
    /// stale page taking the keyboard would select its tab again over the one just picked.
    /// A new page's own first focus, without a click, gives the keyboard back to the focused pane.
    func pageDidReceiveFocus(_ page: WebPage) {
        guard !closing else { return }
        if findBarKeepsKeys(from: page) { return }
        if newPages[ObjectIdentifier(page)] == nil, handKeyboardToPeek() { return }
        if let made = newPages.removeValue(forKey: ObjectIdentifier(page)), Date().timeIntervalSince(made) < Self.newPageFocusWindow,
           !Self.mouseButtonDown, page !== shownPage {
            // After any redraw already waiting, which may change the focused pane.
            _ = try? dispatcher.tryEnqueue { [weak self, weak page] in
                guard let self, !self.closing, let shown = self.shownPage, shown !== page else { return }
                shown.setFocused(true)
            }
            return
        }
        guard !refreshQueued, let id = tabID(of: page), id != store.selectedTabID(window: windowID),
              paneIDs.contains(id) else { return }
        store.selectTab(id, window: windowID)
    }

    /// The find bar keeps the keyboard when the page it searches takes it without a press, as Chromium's new view does
    /// when the page navigates or reloads: the next letter went to the page (FindBarKeys, #1927). The bar is a window of
    /// its own here, so the page taking the keys is this window becoming the active one in the bar's place.
    private func findBarKeepsKeys(from page: WebPage) -> Bool {
        guard let took = window.takeActivation(), findVisible, let findWindow, took.from == findWindow.hwnd,
              FindBarKeys.barKeeps(fromItsOwnPage: page === shownPage, onPress: took.onPress || Self.mouseButtonDown) else { return false }
        // Not from inside Chromium's focus callback.
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing, self.findVisible, UInt(bitPattern: GetForegroundWindow()) == self.hwnd else { return }
            findWindow.show { [weak self] in self?.findBar.refocusField() }
        }
        return true
    }

    /// A Peek over the window keeps the keyboard while it is up: the window or a page of its
    /// taking it (a redraw, Chromium's own focus) gives it back, a turn later, so Escape and the
    /// shortcuts go to the card. Not while a button is down (a click: the title bar's, or the Peek's catcher
    /// over a page), nor for a page just made, whose tab the Peek opened as it goes (Ctrl+O).
    private func handKeyboardToPeek() -> Bool {
        guard host?.hasShowingPeek(over: self) == true, !Self.mouseButtonDown else { return false }
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing, !Self.mouseButtonDown else { return }
            self.host?.focusPeek(over: self)
        }
        return true
    }

    /// The left, right or middle button is down: the focus came from a click.
    private static var mouseButtonDown: Bool { [Int32(0x01), 0x02, 0x04].contains { GetAsyncKeyState($0) < 0 } }

    /// How long after it is made a page's unasked focus is still Chromium's own.
    private static let newPageFocusWindow: TimeInterval = 2

    func pageDidClose(_ page: WebPage) {
        livePages.remove(ObjectIdentifier(page))
        pageLists[ObjectIdentifier(page)] = nil
        pageEntryCounts[ObjectIdentifier(page)] = nil
        newPages[ObjectIdentifier(page)] = nil
        downloadOnly.forget(ObjectIdentifier(page))
        downloadOnlyPages[ObjectIdentifier(page)] = nil
        if closing {
            // After this callback: it comes from inside CEF's OnBeforeClose, and destroying the
            // pages' parent window there crashed libcef.
            if canFinishClosing {
                _ = try? dispatcher.tryEnqueue { [weak self] in self?.finishClosing() }
            }
            return
        }
        // Chromium dismissed its requests; the prompt moves on if it was asking for this page.
        if permissions.remove(where: { $0.page.page === page }).wasAsking {
            permissionWindow?.hide()
            askNextPermission()
        }
        guard let id = tabID(of: page), pages[id] === page else { return }
        pages[id] = nil
        // window.close(): the page's tab goes as a closed tab would. Not a Web Store tab, which
        // Chromium closed itself during an install (PC test, 18 Dec 2026): the tab stays and its
        // page is made again (WebStoreTabClose).
        guard page.closedByPage else { return }
        let url = store.item(id)?.tab?.url ?? ""
        if WebStoreTabClose.closesTab(pageURL: url) {
            // A turn later, as Little Windows do: this comes from inside CEF's OnBeforeClose.
            _ = try? dispatcher.tryEnqueue { [weak self] in
                guard let self, !self.closing else { return }
                self.closeTab(id)
            }
        } else {
            print("Cra: Chromium closed a Web Store page; its tab stays: \(url)")
            queueRefresh()
        }
    }
}

/// A page held without keeping it alive (a permission request waiting its turn).
struct WeakPage {
    weak var page: WebPage?
    init(_ page: WebPage) { self.page = page }
}

/// A page's permission request waiting in `BrowserWindow.permissions`.
struct PagePermission {
    let page: WeakPage
    let origin: String
    let kinds: PermissionKinds
    let answer: (Bool) -> Void
}

// MARK: - A sidebar tab dropped onto the page

/// Arc's drag-to-split (the Mac's PageSplitDrop): a sidebar tab dragged over the panes proposes a
/// split where it would land (CraCore's SplitDropProposal), shown by a tinted window over that
/// part of the page, and letting go makes it (SplitDrop.drop). The sidebar follows the drag
/// (SidebarDrag.swift) and asks here while the pointer is off the sidebar.
extension BrowserWindow {
    /// The region id the proposal's layout gives the drop region.
    private static let splitDropRegion = UUID()

    /// The panes laid out in DIPs with the drop region where `target` would put the page (the split
    /// as it shows, a row, a grid or stacks: SplitArrangement.previewing, as the Mac's ShellView lays
    /// out its preview). `flipped` false: from the page area's bottom left, y up (the proposal's
    /// coordinates); true: from its top left, as the window places things.
    /// The panes' frames as they show, y up (SplitPaneFocus's coordinates).
    func splitPaneFrames() -> [UUID: CGRect] { splitDropFrames(nil, flipped: false) }

    private func splitDropFrames(_ target: SplitDropProposal.Target?, flipped: Bool) -> [UUID: CGRect] {
        let split = paneIDs.first.flatMap { store.splitContaining($0) }
        let grid = store.settings.splitGrid ? (split?.split?.grid ?? SplitGridFactors()) : nil
        let preview = paneArrangement().previewing(target, region: Self.splitDropRegion, in: paneGeometry(flipped: flipped), gridFactors: grid)
        return preview.arrangement.layout(preview.geometry).frames
    }

    /// The pointer moved with sidebar tab `id` off the sidebar: whether the panes offer a split
    /// there (and the window shows it). `before`: the tab open before the press that started the
    /// drag (the press opened the dragged one).
    func splitDragMoved(tab id: UUID, before: UUID?) -> Bool {
        guard let window, !closing, store.item(id)?.isTab == true, !paneIDs.isEmpty, let host = HWND(bitPattern: hwnd) else {
            clearSplitDrop()
            return false
        }
        var p = POINT()
        guard GetCursorPos(&p) else { return false }
        _ = ScreenToClient(host, &p)
        let area = window.contentFrame, scale = window.scale
        let size = CGSize(width: Double(area.width) / scale, height: Double(area.height) / scale)
        let point = CGPoint(x: Double(p.x - area.x) / scale, y: size.height - Double(p.y - area.y) / scale)
        var swapTo: UUID?
        if splitDropSwap == nil {
            switch SplitDrop.showing(dragging: id, panes: paneIDs, before: before, store: store) {
            case .refused:
                clearSplitDrop()
                return false
            case .swap(let to):
                swapTo = to
            case .asIs:
                break
            }
        }
        let region = splitDropTarget.flatMap { $0.opensRegion ? splitDropFrames($0, flipped: false)[Self.splitDropRegion] : nil }
        // Links ▸ "Stack panes in a split": a pane's top and bottom stack the page with it, but not in a grid.
        let arrangement = paneArrangement()
        var lines: [[UUID]]?
        if case .stacks(let stacks) = arrangement { lines = stacks.lines }
        guard let proposal = SplitDropProposal.propose(at: point, ids: paneIDs, frames: splitDropFrames(nil, flipped: false), orientation: paneOrientation,
                                                       area: CGRect(origin: .zero, size: size), region: region, current: splitDropTarget,
                                                       sidebarSide: true, sidebarOn: window.sidebarSide,
                                                       stacking: store.settings.splitStacks && !arrangement.isGrid, lines: lines) else {
            clearSplitDrop()
            return false
        }
        if let swapTo {
            // Arc shows the page from before the press again and splits with it.
            splitDropSwap = (id, swapTo)
            store.selectTab(swapTo, window: windowID)
            refresh()
        }
        splitDropTarget = proposal
        showSplitDropRegion(proposal)
        return true
    }

    /// The drag left the page, or ended: `drop` lets go of tab `id` where the split was offered.
    func splitDragEnded(tab id: UUID, drop: Bool) {
        let target = splitDropTarget
        if drop, let target, store.item(id) != nil {
            splitDropTarget = nil
            let space = store.focusedSpaceID(window: windowID)
            let panes = paneIDs, orientation = paneOrientation
            splitDropSwap = nil
            removeSplitDropOverlay()
            confirmMove([id], toSpace: space) { [weak self] in
                guard let self, self.store.focusedSpaceID(window: self.windowID) == space, self.paneIDs == panes,
                      self.paneOrientation == orientation else { return }
                if SplitDrop.drop(.tab(id), at: target, panes: panes, splitOrientation: orientation,
                                  store: self.store, window: self.windowID) != nil { self.refresh() }
            }
            return
        }
        clearSplitDrop()
    }

    /// Takes the region away and shows the dragged tab again.
    private func clearSplitDrop() {
        splitDropTarget = nil
        removeSplitDropOverlay()
        guard let swap = splitDropSwap else { return }
        splitDropSwap = nil
        if store.item(swap.dragged) != nil {
            store.selectTab(swap.dragged, window: windowID)
            refresh()
        }
    }

    private func removeSplitDropOverlay() {
        guard splitDropOverlay != 0 else { return }
        cra_overlay_destroy(splitDropOverlay)
        splitDropOverlay = 0
    }

    /// Tints the region a new pane would take, or the pane a drop would replace.
    private func showSplitDropRegion(_ target: SplitDropProposal.Target) {
        guard let window, let host = HWND(bitPattern: hwnd) else { return }
        let area = window.contentFrame, scale = window.scale
        var rect: PixelRect?
        switch target {
        case .insert, .stack:
            // The region a new pane, or one stacked with a pane, would take, laid out y down.
            if let r = splitDropFrames(target, flipped: true)[Self.splitDropRegion] {
                func px(_ v: CGFloat) -> Int32 { Int32((Double(v) * scale).rounded()) }
                rect = PixelRect(x: area.x + px(r.minX), y: area.y + px(r.minY), width: px(r.width), height: px(r.height))
            }
        case .replace(let index):
            rect = paneIDs.indices.contains(index) ? paneFrames[paneIDs[index]] : nil
        }
        guard let rect else { return removeSplitDropOverlay() }
        var origin = POINT(x: rect.x, y: rect.y)
        _ = ClientToScreen(host, &origin)
        if splitDropOverlay == 0 {
            // Cra's blue (brand), see-through, over the page; it takes no clicks while the drag holds the mouse.
            splitDropOverlay = cra_overlay_create(UInt(hwnd), 0x3F6DF5, 70, nil, nil)
        }
        cra_overlay_place(splitDropOverlay, origin.x, origin.y, rect.width, rect.height, 0)
    }
}


// MARK: - The home page (CraCore HomePage)

extension BrowserWindow {
    /// The page's callbacks: its search is this window's command bar, its sites open here.
    private func makeHomePage() {
        if !Self.homeBackgroundsTidied {
            Self.homeBackgroundsTidied = true
            HomeBackgroundFiles.removeUnused(spaces: Array(store.spaces.values))
        }
        homePage.onSearch = { [weak self] in self?.openHomeSearchFromPage() }
        homePage.onDictate = { [weak self] in self?.dictateOnHome() }
        homePage.onType = { [weak self] text in
            guard let self else { return }
            self.homeSearchFromPage = true
            defer { self.homeSearchFromPage = false }
            self.openCommandBar(.newTab, query: text)
        }
        homePage.onKey = { [weak self] key in self?.handleShortcut(key) ?? false }
        homePage.onOpen = { [weak self] site, behind in self?.openHomeSite(site, behind: behind) }
        homePage.onAction = { [weak self] action in self?.homeAction(action) }
        homePage.otherTabs = { [weak self] in
            guard let self else { return [] }
            let selected = self.store.selectedTabID(window: self.windowID)
            return self.store.recentTabs(in: self.store.focusedSpaceID(window: self.windowID), limit: 13, window: self.windowID)
                .filter { $0 != selected }
                .compactMap { id in
                    guard let item = self.store.item(id), !item.isEmptyTab, let tab = item.tab else { return nil }
                    return (id, item.displayTitle, tab.iconKey)
                }
        }
        homePage.onSwitchTab = { [weak self] id in
            guard let self else { return }
            if self.commandBar.isOpen { self.commandBar.close() }
            self.store.selectTab(id, window: self.windowID)
        }
        homePage.onOpenFile = { [weak self] in
            guard let self else { return }
            if self.commandBar.isOpen { self.commandBar.close() }
            guard let url = WinShell.pickFile(owner: self.hwnd, title: "Open File") else { return }
            self.openHomeAddress(url.absoluteString)
        }
        homePage.askSite = { [weak self] title, button, url, name, done in
            guard let self, let window = self.window else { return }
            if self.commandBar.isOpen { self.commandBar.close() }
            let dialog = AppDialog(title: title, message: "It shows in the row of sites under the search.",
                                   actions: [DialogAction(button), .cancel], input: url, placeholder: "example.com",
                                   requiresInput: true, nameInput: name, namePlaceholder: "Name (optional)")
            dialog.present(over: window) { [weak dialog] index in
                guard let dialog, index == 0 else { return }
                done(dialog.input ?? "", dialog.nameInput ?? "")
            }
        }
    }

    /// After the panes are set: the page goes in the card that has nothing to show, or comes out of it. A New Tab
    /// Ctrl+T made and the person left while it was still empty closes (the Mac's syncHomePage).
    private func syncHomePage(panes: [UUID]) {
        guard let window, !closing else { return }
        let opens = store.settings.newTabOpens
        let selected = store.selectedTabID(window: windowID)
        let inSplit = panes.count > 1 || panes.first.flatMap { store.splitContaining($0) } != nil
        // An empty tab on its own restored from before quitting is a New Tab all the same, unless it was named or given
        // an icon (HomePage.adoptsRestoredEmptyTab).
        if homeTabID == nil, let id = selected, let item = store.item(id),
           HomePage.adoptsRestoredEmptyTab(opens: opens, inSplit: inSplit, lone: panes == [id], emptyTab: item.isEmptyTab,
                                           named: item.title?.isEmpty == false, customIcon: item.tab?.customIconKey != nil) {
            homeTabID = id
        }
        if let id = homeTabID {
            if store.item(id)?.isEmptyTab != true || store.splitContaining(id) != nil {
                homeTabID = nil
            } else if HomePage.closesLeftTab(homeTab: id, selected: selected, stillEmpty: true) {
                homeTabID = nil
                _ = try? dispatcher.tryEnqueue { [weak self] in
                    guard let self, !self.closing, self.store.item(id)?.isEmptyTab == true,
                          self.store.selectedTabID(window: self.windowID) != id, self.store.splitContaining(id) == nil else { return }
                    self.closeTab(id)
                }
            }
        }
        let lone = panes.count == 1 ? store.item(panes[0]) : nil
        let shows = HomePage.shows(opens: opens, panes: panes.count, noTab: panes.isEmpty, emptyTab: lone?.isEmptyTab == true, inSplit: inSplit)
        let wasShown = homeShown
        homeShown = shows
        guard shows else {
            homeFrame = nil
            homePage.stopIntro()
            window.setCard(nil, frame: nil)
            // The page went (a site loaded, another space): its search goes with it.
            if wasShown, commandBarOnHome, commandBar.isOpen { commandBar.close() }
            return
        }
        let frame = panes.first.flatMap { paneFrames[$0] } ?? window.contentFrame
        homeFrame = frame
        let space = store.focusedSpace(window: windowID)
        let colors = space.theme.resolved(systemDark: WinAppearance.isDark).colors
        let appearanceLight = !sidebar.isDark
        let dimmed = HomePage.dimsCard(newTabPage: opens == .homePage, onTab: !panes.isEmpty, appearanceLight: appearanceLight)
        let ground = HomePage.ground(colors: colors, appearanceLight: appearanceLight, dimmed: dimmed)
        let isPrivate = isStandalone || store.isIncognito(space: space.id)
        var model = HomePageView.Model()
        model.light = HomePage.drawsLight(appearanceLight: appearanceLight, colors: colors, dimmed: dimmed)
        model.fill = RGB(ground.r, ground.g, ground.b)
        let accent = colors.first.flatMap(HexColor.components) ?? (r: 0.71, g: 0.33, b: 0.42)
        model.accent = RGB(accent.r, accent.g, accent.b)
        model.palette = colors.compactMap(HexColor.components).map { RGB($0.r, $0.g, $0.b) }
        model.choices = store.settings.homePage
        model.sites = isPrivate || !model.choices.sites ? [] : HomeSites.row(added: homeRow.pinned, order: homeRow.order)
        model.greeting = HomeGreeting.text(hour: Calendar.current.component(.hour, from: Date()))
        model.spaceTitle = [space.emoji, space.title].filter { !$0.isEmpty }.joined(separator: " ")
        model.isPrivate = isPrivate
        if !wasShown { homeShows += 1 }
        homeExtras(&model)
        // The page's menus count the row it shows: the space's own or the shared one (#1920).
        model.choices.pinnedSites = homeRow.pinned
        model.choices.siteOrder = homeRow.order
        model.ownSites = space.homeSites != nil
        model.backgroundChoice = space.homeBackground
        model.background = homeBackgroundSource(space: space, isPrivate: isPrivate)
        let scale = window.scale
        homePage.show(model, width: Double(frame.width) / scale, height: Double(frame.height) / scale, scale: scale)
        window.setCard(homePage.root, frame: frame)
        if !wasShown {
            let key = "\(space.id)|\(selected?.uuidString ?? "none")"
            homePage.appear(first: homeIntroSeen.insert(key).inserted)
        }
        if commandBarOnHome, commandBar.isOpen { placeCommandBar() }
        if !wasShown {
            // The page just came in: its search opens on the box once the window is in use, so the caret is where typing
            // goes (the Mac's startHomeSearch); meanwhile it takes the keys.
            homeSearchWaits = true
            if !commandBar.isOpen, GetForegroundWindow() == HWND(bitPattern: hwnd) { focusHomePage() }
            _ = try? dispatcher.tryEnqueue { [weak self] in self?.startHomeSearch() }
        }
    }

    /// The page that just came in opens its search on the box, once per showing, in the window in front with nothing
    /// else holding its keys.
    private func startHomeSearch() {
        guard homeSearchWaits, !closing else { return }
        guard homeShown else { homeSearchWaits = false; return }
        guard !commandBar.isOpen, libraryPage == nil, GetForegroundWindow() == HWND(bitPattern: hwnd) else { return }
        homeSearchWaits = false
        openHomeSearchFromPage()
    }

    /// The page's own box or a key opened its search: not Arc's bar over it.
    private func openHomeSearchFromPage() {
        if commandBar.isOpen, commandBarOnHome {
            commandBar.focusField()
            return
        }
        homeSearchFromPage = true
        defer { homeSearchFromPage = false }
        openCommandBar(.newTab)
    }

    /// The mic (the Mac's dictate, which starts macOS Dictation in the field): the search opens on the box and Windows'
    /// own voice typing (Win+H) types into it. The keys go once the search's window has the front, a turn or two later.
    private func dictateOnHome() {
        openHomeSearchFromPage()
        try? homeDictation?.stop()
        guard let timer = try? dispatcher.createTimer() else { return }
        homeDictation = timer
        timer.interval = TimeSpan(duration: 50 * 10_000)
        timer.isRepeating = true
        var turns = 0
        timer.tick.addHandler { [weak self] _, _ in
            guard let self else { return }
            turns += 1
            let inFront = self.commandBar.isOpen && self.commandWindow.map { GetForegroundWindow() == HWND(bitPattern: $0.hwnd) } == true
            guard inFront || turns >= 20 else { return }
            try? self.homeDictation?.stop()
            self.homeDictation = nil
            guard inFront, !self.closing else { return }
            let windows: BYTE = 0x5B, h: BYTE = 0x48, up: DWORD = 2  // VK_LWIN, H, KEYEVENTF_KEYUP
            keybd_event(windows, 0, 0, 0)
            keybd_event(h, 0, 0, 0)
            keybd_event(h, 0, up, 0)
            keybd_event(windows, 0, up, 0)
        }
        try? timer.start()
    }

    /// Keys to the page (with no page to take them), so typing starts its search.
    private func focusHomePage() {
        window.focusCard()
        homePage.focus()
    }

    /// The page's box on screen, in physical pixels.
    private func homeBoxOnScreen() -> (x: Int32, y: Int32, width: Int32)? {
        guard homeShown, let frame = homeFrame, let window, let host = HWND(bitPattern: hwnd) else { return nil }
        let box = homePage.boxOnCard
        guard box.width > 0 else { return nil }
        let scale = window.scale
        var corner = POINT(x: frame.x + Int32((Double(box.minX) * scale).rounded()), y: frame.y + Int32((Double(box.minY) * scale).rounded()))
        _ = ClientToScreen(host, &corner)
        return (corner.x, corner.y, Int32((Double(box.width) * scale).rounded()))
    }

    /// Ctrl+T with Home Page chosen: a New Tab, selected; the bar opens on its box once the card shows it.
    private func openHomeTab() {
        let tab = store.createTab(url: "", window: windowID, fresh: true)
        homeTabID = tab.id
        homeSearchWaits = false
        refresh()
        _ = try? dispatcher.tryEnqueue { [weak self] in
            guard let self, !self.closing, self.store.selectedTabID(window: self.windowID) == tab.id else { return }
            self.openHomeSearchFromPage()
        }
    }

    /// The bar closed. Escape with nothing typed on the New Tab closes the tab, so Ctrl+T then Escape leaves things as
    /// they were; otherwise the page takes the keys back. True when it handled the keys.
    private func homeBarClosed(escaped: Bool, typed: String) -> Bool {
        let wasOnHome = commandBarOnHome
        commandBarOnHome = false
        guard wasOnHome else { return false }
        if escaped, let id = homeTabID, store.selectedTabID(window: windowID) == id, store.item(id)?.isEmptyTab == true,
           HomePage.escapeClosesTab(onHomeTab: true, typed: typed) {
            homeTabID = nil
            closeTab(id)
            return false
        }
        guard homeShown, !commandBarDeactivated else { return false }
        if let host = HWND(bitPattern: hwnd) { _ = SetForegroundWindow(host) }
        focusHomePage()
        return true
    }

    /// A site, or a file: in the New Tab on screen, else in a new tab.
    private func openHomeAddress(_ url: String) {
        if store.selectedTab(window: windowID)?.isEmptyTab == true {
            if store.selectedTabID(window: windowID) == homeTabID { homeTabID = nil }
            loadInSelectedTab(url)
        } else {
            store.createTab(url: url, window: windowID, fresh: true)
        }
    }

    /// A tile: the site in the New Tab on screen, else in a new tab; Ctrl (or Open in New Tab) behind.
    private func openHomeSite(_ site: FrequentSites.Site, behind: Bool) {
        if commandBar.isOpen { commandBar.close() }
        if behind {
            store.createTab(url: site.url, select: false, window: windowID, fresh: true)
            return
        }
        openHomeAddress(site.url)
    }

    /// What the space's page draws behind it (#1684): nothing in an incognito or Blank Window (the Mac's
    /// homeBackgroundSource).
    private func homeBackgroundSource(space: Space, isPrivate: Bool) -> HomeBackgroundLayer.Source? {
        guard !isPrivate, let kind = space.homeBackground?.shown else { return nil }
        switch kind {
        case .picture:
            return .init(kind: kind, file: HomeBackgroundFiles.path(space.homeBackground?.file), palette: [])
        case .wallpaper:
            return .init(kind: kind, file: HomeBackgroundFiles.wallpaper, palette: [])
        case .spaceColors:
            let palette = space.theme.resolved(systemDark: WinAppearance.isDark).colors.compactMap(HexColor.components).map { RGB($0.r, $0.g, $0.b) }
            return .init(kind: kind, file: nil, palette: palette)
        default:
            return .init(kind: kind, file: nil, palette: [])
        }
    }

    /// Background ▸ Choose a Picture…: an image file, copied into the data folder for the space.
    private func chooseHomeBackgroundPicture() {
        if commandBar.isOpen { commandBar.close() }
        let id = store.focusedSpaceID(window: windowID)
        guard let url = WinShell.pickPicture(owner: hwnd) else { return }
        guard let name = HomeBackgroundFiles.copy(url) else {
            _ = MessageBeep(0xFFFFFFFF)
            return
        }
        let chosen = HomeBackground.choosingPicture(name, over: store.space(id)?.homeBackground)
        store.setHomeBackground(chosen.background, forSpace: id)
        if chosen.replaced != nil { HomeBackgroundFiles.removeUnused(spaces: Array(store.spaces.values)) }
        refresh()
    }

    /// What's New, the Default Browser bar and the tip for the page now (the Mac's homeExtrasData).
    private func homeExtras(_ model: inout HomePageView.Model) {
        let now = Date()
        // The version Cra just updated to: its What's New line stays until dismissed, past this launch and the sidebar's
        // "Cra updated!" card.
        if let updated = WinUpdater.shared.updatedTo, store.settings.homePage.whatsNewVersion != updated {
            store.settings.homePage.noteUpdate(to: updated)
        }
        // Try It for a Week: the week starts once Windows has made Cra the default.
        let isDefault = DefaultBrowser.isDefault
        if let pending = Self.homeTrialPending, isDefault {
            Self.homeTrialPending = nil
            store.settings.homePage.defaultBrowserTrial = DefaultBrowserTrial(started: now, previousApp: pending.previous)
        }
        let choices = store.settings.homePage
        model.choices = choices
        model.whatsNewVersion = choices.whatsNew ? HomeWhatsNew.version(updatedTo: WinUpdater.shared.updatedTo, choices: choices) : nil
        // An incognito or Blank Window asks nothing of the kind. On Windows the trial keeps the other browser's name
        // (DefaultBrowser.currentName), not its app's path: Switch Back opens Default apps for the person to pick it.
        model.defaultBar = model.isPrivate ? .none
            : HomeDefaultBrowser.bar(isDefault: isDefault, snoozedUntil: choices.defaultBrowserSnoozedUntil, trial: choices.defaultBrowserTrial,
                                     previousName: choices.defaultBrowserTrial?.previousApp ?? DefaultBrowser.currentName, now: now)
        // The first showing gets the list's first tip.
        model.tip = HomeTips.tip(max(0, homeShows - 1)) { WinKeyBindings.shared.action($0)?.primary?.windowsCaps }
            .map { HomePageView.Tip(keys: $0.keys, text: $0.text) }
    }

    /// The row the focused space's page shows and edits (#1920; the Mac's homeRow): its own once Sites for This Space
    /// Only is ticked there, otherwise the shared one in settings.json.
    private var homeRow: HomeSpaceSites {
        get { HomeSpaceSites.row(own: store.focusedSpace(window: windowID).homeSites, shared: store.settings.homePage) }
        set {
            let space = store.focusedSpace(window: windowID)
            if space.homeSites != nil {
                store.setHomeSites(newValue, forSpace: space.id)
            } else {
                var choices = store.settings.homePage
                choices.pinnedSites = newValue.pinned
                choices.siteOrder = newValue.order
                store.settings.homePage = choices
            }
        }
    }

    /// The page's switches and its sites' menus (the Mac's homeExtra).
    private func homeAction(_ action: HomePageView.Action) {
        switch action {
        case .whatsNew:
            openHomeAddress(UpdatedCardRow.whatsNew.url)
        case .dismissWhatsNew(let version):
            store.settings.homePage.whatsNewDismissed = version
        case .setDefault:
            if commandBar.isOpen { commandBar.close() }
            // Cra chosen outright: a week's try left from before ends with it.
            Self.homeTrialPending = nil
            store.settings.homePage.choseCraAsDefault()
            if !DefaultBrowser.makeDefault() { _ = MessageBeep(0xFFFFFFFF) }
        case .tryDefault:
            if commandBar.isOpen { commandBar.close() }
            Self.homeTrialPending = PendingTrial(previous: DefaultBrowser.currentName)
            if !DefaultBrowser.makeDefault() {
                Self.homeTrialPending = nil
                _ = MessageBeep(0xFFFFFFFF)
            }
        case .dismissDefault:
            // Away for a week, then it asks again: it can't be switched off.
            Self.homeTrialPending = nil
            store.settings.homePage.defaultBrowserSnoozedUntil = HomeDefaultBrowser.snooze(from: Date())
            store.settings.homePage.defaultBrowserTrial = nil
        case .keepDefault:
            store.settings.homePage.defaultBrowserTrial = nil
        case .editTheme:
            if commandBar.isOpen { commandBar.close() }
            sidebar.showStyleEditor(space: store.focusedSpaceID(window: windowID))
            return
        case .background(let kind):
            let id = store.focusedSpaceID(window: windowID)
            store.setHomeBackground(HomeBackground.choosing(kind, over: store.space(id)?.homeBackground), forSpace: id)
        case .chooseBackgroundPicture:
            chooseHomeBackgroundPicture()
            return
        case .switchBack:
            store.settings.homePage.defaultBrowserTrial = nil
            store.settings.homePage.defaultBrowserSnoozedUntil = HomeDefaultBrowser.snooze(from: Date())
            // Windows lets only the person pick the default: its Default apps page, where they choose the other browser.
            if commandBar.isOpen { commandBar.close() }
            Shell.open("ms-settings:defaultapps")
        case .toggle(let extra):
            store.settings.homePage.set(extra, !store.settings.homePage.shows(extra))
        case .addWebsite(let url, let name):
            guard let site = HomePage.site(typed: url, name: name), homeRow.canAdd(site) else {
                _ = MessageBeep(0xFFFFFFFF)
                return
            }
            homeRow.add(site)
            // The row turns on to show it (HomePageChoices.add).
            store.settings.homePage.sites = true
            store.settings.homeHiddenSites.removeAll { $0 == site.host }
        case .editSite(let old, let url, let name):
            guard let site = HomePage.site(typed: url, name: name) else {
                _ = MessageBeep(0xFFFFFFFF)
                return
            }
            let e = HomeSites.edit(old, to: site, row: homePage.model.sites.map(\.host), pinned: homeRow.pinned,
                                   hidden: store.settings.homeHiddenSites)
            homeRow = HomeSpaceSites(pinned: e.pinned, order: e.order)
            store.settings.homeHiddenSites = e.hidden
        case .removeSite(let site):
            let r = HomeSites.remove(site, pinned: homeRow.pinned, hidden: store.settings.homeHiddenSites)
            homeRow.pinned = r.pinned
            store.settings.homeHiddenSites = r.hidden
        case .moveSite(let host, let step):
            guard let order = HomeSites.move(host, by: step, in: homePage.model.sites.map(\.host)) else { return }
            homeRow.order = order
        case .reorder(let hosts):
            homeRow.order = hosts
        case .ownSites:
            let space = store.focusedSpace(window: windowID)
            guard !isStandalone, !store.isIncognito(space: space.id) else { return }
            store.setHomeSites(HomeSpaceSites.toggled(space.homeSites, shared: store.settings.homePage), forSpace: space.id)
        }
        refresh()
    }
}
