import CraCEFWin
import CraCore
import Foundation
import Observation
import UWP
import WinAppSDK
import WinSDK
import WindowsFoundation
import WinUI

/// What the sidebar asks of its window: things that touch pages, not only the store.
@MainActor
protocol SidebarActions: AnyObject {
    func dragFromEmptySidebar()
    /// ✕ on a row: Today tabs are archived, pinned tabs and favorites unload (MainWindowController.closeTab).
    func closeTab(_ id: UUID)
    /// "+ New Tab": the command bar, making a new tab.
    func beginNewTab()
    /// A split row's "Add Tab…": an empty pane after its panes, the command bar asking for its page.
    func addPane(toSplit id: UUID)
    /// A pane's "Close": the pane's tab goes and the split keeps the others.
    func closeSplitPane(_ id: UUID)
    /// Set Profile ▸ New Profile…: Create a new Profile, with this space ticked.
    func newProfile(forSpace id: UUID)
    /// A rename field is up: it takes the keyboard (Win32 focus into the XAML first).
    func focusRenameField(_ field: TextBox)
    /// A rename ended (Return, Escape or a click elsewhere): the keyboard goes back to the page.
    func renameEnded()
    /// The open tab's "Add Split View": an empty pane beside it, the command bar asking for its page.
    func addSplitView()
    /// Another tab's "Open in Split View": it joins the open tab in a split.
    func openInSplitView(_ id: UUID)
    /// Mutes or unmutes the tab and its page (the speaker on its row, its menu, Mute / Unmute Tab).
    func toggleMute(_ id: UUID)
    /// Back to Pinned Page: the pinned tab returns to its pinned page.
    func resetPinnedTab(_ id: UUID)
    /// Unload Tab: the tab's page closes and the tab stays (TabUnload).
    func unloadTab(_ id: UUID)
    /// Edit Pinned Page ▸ Edit…: the Edit Pinned URL card for a pinned tab or favorite.
    func editPinnedURL(_ id: UUID)
    /// Rename… on a favorite (or Rename Tab while one is open): Arc's Rename Tab… dialog.
    func renameFavorite(_ id: UUID)
    func nameTodayHeader(_ ids: [UUID])
    /// A preview card's link: `url` loads in that tab, which opens.
    func open(_ url: String, inTab id: UUID)
    /// A Calendar card's Join: the call opens in a new tab.
    func openInNewTab(_ url: String)
    /// A group's New Tab in Group (Open folders on cards): the command bar, its tab at the group's end.
    func newTabInGroup(_ id: UUID)
    /// The window's toast at the bottom of the page (Copied item links).
    func showToast(_ text: String, action: ToastView.Action?)
    /// Share Folder…, Share N Items… and Share Split View…: Arc's warning, then `link` on the clipboard and `toast`.
    func copyShareLink(_ link: String, kind: String, toast: String)
    /// Ctrl-click on a pinned tab's favicon away from its page: the page moves to a new Today
    /// tab and the pinned tab goes home (Separate From Pinned Tab).
    func separatePinnedTab(_ id: UUID)
    /// Manage Spaces…: the Library's Spaces page.
    func showLibrary(_ page: LibraryPage)
    /// Delete Space…: Arc asks first.
    func confirmDeleteSpace(_ id: UUID)
    /// A move that would reload pages in another profile needs the person's agreement first.
    func confirmMove(_ ids: [UUID], toSpace space: UUID, move: @escaping @MainActor () -> Void)
    /// A command by its id (KeyBindingDefaults), as the command bar runs it.
    func runCommand(_ id: String)
    /// A Blank Window's "Move to…": its tabs into that space, the window closing.
    func moveBlankWindow(toSpace id: UUID)
    /// A tab dragged out of every Cra window and let go at that screen point (pixels): it opens
    /// in a new Blank Window there.
    func tearOffTab(_ id: UUID, atScreenX x: Int, y: Int)
    /// A sidebar tab dragged off the sidebar, over the page: whether the panes offer a split at
    /// the pointer (the window shows it). `before`: the tab open before the press.
    func splitDragMoved(tab id: UUID, before: UUID?) -> Bool
    /// That drag left the page or ended; `drop` makes the split it offered.
    func splitDragEnded(tab id: UUID, drop: Bool)
    /// Live Folders ▸ a plugin: its setup card when it asks for an address, then the folder in `space`.
    func addLiveFolder(plugin id: String, space: UUID)
    /// Delete Live Folder (or a ticked plugin in Live Folders ▸): Arc asks first.
    func confirmDeleteLiveFolder(_ id: UUID)
}

/// The row or space header whose name is being edited (the Mac's SidebarUIState.renamingID and
/// renamingSpaceID). Observed, so setting it draws the sidebar again with a field in its place.
@Observable
@MainActor
final class SidebarRenaming {
    var itemID: UUID?
    var spaceID: UUID?
}

/// Arc's sidebar on the shared SidebarStore: favorites as tiles, the space's name, its pinned
/// tabs and folders, a New Tab row, its Today tabs, and the spaces along the bottom. Rebuilt
/// from the store on every change it read (BrowserWindow.refresh observes `build`).
@MainActor
final class SidebarView {
    let root = Grid()
    let favorites = Grid()
    private let header = Grid()
    let list = StackPanel()
    /// Where rows go as they are drawn: the list, or the card of the open folder being drawn
    /// (Open folders on cards), and the depth that card's rows are indented from.
    private(set) lazy var rowsHost: StackPanel = list
    private var rowDepthBase = 0
    private var cardLevel = 0
    /// Where the last card drawn ended: the panel it is in and that panel's row count after it.
    private var cardEnd: (host: StackPanel, count: Int)?
    let scroll = ScrollViewer()
    let spacesBar = StackPanel()
    /// The downloads button on the left (Arc's Library button) over the same cell as the spaces,
    /// so they stay centred whatever the button shows.
    let footer = Grid()
    /// Arc's update banners above the dock (UpdateBannerView), and the column holding them over it.
    private let updateBanner = UpdateBannerView()
    private let bottom = StackPanel()
    /// Arc's + at the dock's right end: a new space.
    private let plusGlyph = UI.text("+", trimmed: false)
    private(set) lazy var plusButton = UI.button(plusGlyph) {}
    /// Its hover fade and press (#1750).
    private var plusMotion: SidebarPressMotion?
    /// The dock's cells as drawn, the space under the pointer, and Shift + wheel's running total.
    var dockCells: [SidebarDockCell] = []
    var dockHovered: UUID?
    var wheel = WheelSpaceSwitch()
    /// Arc's "+" past the last space, the sideways wheel's pull that brings it out, and the timer
    /// that looks for the pull's end (NewSpacePlus.swift).
    let newSpacePlus = NewSpacePlusView()
    var newSpacePull = NewSpaceWheelPull()
    var newSpaceLiftTimer: WinAppSDK.DispatcherQueueTimer?
    /// The space header's name button, where Change Space Icon… points its picker, and the open picker.
    var headerTitle: FrameworkElement?
    var iconPicker: SpaceIconPickerView?
    var styleEditor: SpaceStyleEditorView?
    var creationMenu: MenuFlyout?
    /// Arc's Create a Space page while it is up (SpaceCreationPage.swift), over the space's part.
    var creationPage: SpaceCreationPageView?
    /// Where the page goes: over the favorites, the header and the list, empty while it is down.
    private let creationHost = Border()
    let store: SidebarStore
    /// The window it draws: its space, its selected tab (SidebarStore.WindowSession).
    let windowID: UUID
    let favicons: Favicons
    weak var actions: SidebarActions?
    private(set) var palette = SidebarPalette(SpaceTheme.presets[0])
    private(set) var displayedTheme = SpaceTheme.presets[0]
    private let regularTitles = WinTabTitles()
    private let boldTitles = WinTabTitles()
    private var pageColors: [UUID: String] = [:]
    private var renameHintItem: UUID?
    /// The window's active look (HostWindow.activeLook): a one-colour or editor-made space goes
    /// to Arc's flat inactive grey under its colour while another app or window is in front.
    var windowActive = true
    /// Controls a handler reaches weakly: a WinRT control made in Swift is only a wrapper, freed
    /// (and its weak references nil) once Swift lets go of it, however long XAML shows it.
    private var kept: [AnyObject] = []
    /// Turns a live folder's refresh glyph while it refreshes.
    private let liveSpinner = LiveFolderSpinner()
    /// Arc badges the tab a Peek came from with the peeked page's favicon (modalIcon), at the
    /// row's end. Set by the browser window, which builds the sidebar again.
    var peekBadge: (tabID: UUID, iconKey: String?)?
    /// The badge on a favorite's tile, and the tile it's on (or leaving).
    let favoritePeek = FavoritePeekBadgeWin()
    var favoritePeekCell: (id: UUID, row: Int, column: Int)?
    /// The tabs whose page makes sound, or did in the last 2 s (the Mac's audibleTabIDs): their
    /// row shows the speaker and Clear keeps them. Set by the browser window.
    var audibleTabIDs: Set<UUID> = []
    /// The tabs whose page makes sound now, without the speaker's 2 s hold (the Mac's
    /// soundPlayingTabIDs): music notes stop with the sound. Set by the browser window.
    var soundPlayingTabIDs: Set<UUID> = []
    /// The notes over each favorite playing music, kept across redraws so they keep rising.
    private var musicNotes: [UUID: FavoriteMusicNotes] = [:]
    /// A press on the favicon of a pinned tab away from its page (Arc's icon region), and when.
    private var iconPress: (id: UUID, at: UInt64)?
    /// The last click on a tab row and whether it went back home (PinnedIconClick: a double-click
    /// on the icon goes back once, then neither clicks again nor renames, #345).
    private var lastTabClick: (id: UUID, at: UInt64, wentBack: Bool)?
    /// The model identity survives a redraw that replaces a row between mouse presses.
    var clickTracker = SidebarClick()
    private var rowClickCount = 1
    /// What is being renamed (Rename…, Rename Space…, a new folder, a double-click).
    let renaming = SidebarRenaming()
    /// The rows picked with Ctrl- or Shift-click.
    let picks: SidebarPicks

    // MARK: Drag and drop (SidebarDrag.swift)

    /// Over everything else, never hit: the insertion line, a combine's outline, the dragged row's
    /// stand-in by the pointer.
    let overlay = Canvas()
    /// "Add to Favorites" where the tiles go while a tab is dragged and the space has none.
    let favoritesCard = Border()
    /// The item rows as drawn, top to bottom, and the line between pinned and Today.
    var rowMeta: [SidebarRowMeta] = []
    var divider: FrameworkElement?
    /// The favorite tiles and the space icons as drawn.
    var favoriteTiles: [(element: FrameworkElement, id: UUID)] = []
    /// Which favorites showed Arc's unread badge last time the grid was drawn (FavoriteBadge), so
    /// a dot that comes or goes fades rather than popping.
    private var favoriteBadges: [UUID: Bool] = [:]
    /// The app each favorite's dot was last for, so one fading out keeps its colour.
    private var lastBadgeApp: [UUID: FavoriteBadge.App] = [:]
    var spaceCells: [(element: FrameworkElement, id: UUID)] = []
    /// ⌃Space's ring (SidebarKeyRing, #1387): the stop it stands on while the window's address
    /// pill has the keys, nil while it's off. Setting it draws the sidebar again.
    var keyRing: SidebarKeyRing.Stop? {
        didSet { if keyRing != oldValue { build() } }
    }
    /// The Share rows of the folders' and splits' menus as drawn, dimmed as their menu opens (shareRow).
    private var shareRows: [UUID: MenuFlyoutItem] = [:]
    /// The list's rows as the ring passes them, top to bottom (noteRow and the New Tab row).
    var keyRingRows: [SidebarKeyRing.Stop?] = []
    /// The row or tile wearing the ring, brought into view once drawn.
    private var keyRingElement: FrameworkElement?
    /// The pointer in the XAML's coordinates (DIPs from the island's top left), and the mouse
    /// held for a drag so no page sees it: set by the window.
    var pointer: () -> (x: Double, y: Double)? = { nil }
    var captureMouse: () -> Void = {}
    let drag = SidebarDragState()

    /// Emoji a new space picks from, in turn.
    private static let spaceEmoji = ["🌱", "💼", "🎮", "📚", "🎨", "🏠", "✈️", "🧪"]
    /// The sidebar's content width before its first layout (the default 328 DIPs, WindowPrefs, less 10 each side).
    private static let restingWidth = 308.0
    /// The close button's square and the unread dot centred where it shows (Arc 1.171, #139).
    private static let closeSize = 24.0, unreadDotSize = 6.0
    /// Each folder's row as drawn, for Change Icon…'s picker to hang under.
    private var folderRows: [UUID: FrameworkElement] = [:]
    func folderRow(_ id: UUID) -> FrameworkElement? { folderRows[id] }
    /// Arc's round button back to the open tab while its row is scrolled away (SidebarJumpPill.swift).
    let jumpPill = SidebarJumpPill()
    /// The button's scroll to the open tab, 0 to 1 over Arc's 0.2 s.
    var jumpScroll: Tween?
    /// The favorites', header's and list's shift while a space switch slides (SpaceSwitchSlide).
    private let slideShifts = [TranslateTransform(), TranslateTransform(), TranslateTransform()]
    /// Arc's folder preview: a closed folder's tabs on a card beside the sidebar.
    private(set) lazy var folderPreview = FolderPreview(sidebar: self)
    /// Dia's card beside a resting tab row (Settings ▸ Tabs ▸ Tab card on hover).
    private(set) lazy var tabCard = TabHoverCardView(sidebar: self)
    /// Arc's Previews card on a Gmail or Google Calendar favorite (Show Previews).
    private(set) lazy var favoritePreview = FavoritePreviewWin(sidebar: self)
    /// The favorites' columns as drawn, nil with none.
    private var favoritesColumns: Int?

    init(store: SidebarStore, windowID: UUID, actions: SidebarActions, favicons: Favicons = .shared) {
        self.store = store
        self.windowID = windowID
        picks = SidebarPicks(store: store, windowID: windowID)
        self.favicons = favicons
        self.actions = actions
        for height in [UI.auto, UI.auto, UI.star, UI.auto] { root.rowDefinitions.append(UI.row(height)) }
        favorites.margin = Thickness(left: 0, top: 0, right: 0, bottom: 8)
        favorites.columnSpacing = Double(FavoritesLayout.gap)
        favorites.rowSpacing = Double(FavoritesLayout.gap)
        header.margin = Thickness(left: 0, top: 4, right: 0, bottom: 4)
        list.orientation = .vertical
        list.spacing = 1
        list.verticalAlignment = .top
        scroll.content = list
        spacesBar.orientation = .horizontal
        spacesBar.spacing = 0
        spacesBar.horizontalAlignment = .center
        footer.margin = Thickness(left: 0, top: 8, right: 0, bottom: 0)
        // A clear fill so a right-click past the dock's icons reaches its Spaces menu.
        footer.background = UI.clear
        footer.children.append(spacesBar)
        plusButton.horizontalAlignment = .right
        plusButton.verticalAlignment = .center
        // Arc 1.172.1: + opens the creation menu, with no tooltip.
        plusButton.click.addHandler { [weak self] _, _ in self?.showCreationMenu() }
        try? AutomationProperties.setName(plusButton, L10n.tr("New"))
        plusMotion = SidebarPressMotion(plusButton) { [weak self] in self?.palette.isDark ?? true }
        footer.children.append(plusButton)
        // A narrower or wider sidebar can squeeze the dock into dots or give them room again.
        footer.sizeChanged.addHandler { [weak self] _, _ in self?.refreshDock() }
        bottom.orientation = .vertical
        bottom.children.append(updateBanner.root)
        bottom.children.append(footer)
        updateBanner.onOpen = { [weak self] url in self?.actions?.openInNewTab(url) }
        let parts: [FrameworkElement] = [favorites, header, scroll, bottom]
        for (i, part) in parts.enumerated() {
            root.children.append(part)
            try? Grid.setRow(part, Int32(i))
        }
        // The space's own part slides on a switch (slideSpace); the dock stays put, as on the Mac.
        for (part, shift) in zip([favorites, header, scroll] as [FrameworkElement], slideShifts) { part.renderTransform = shift }
        root.children.append(jumpPill.body)
        try? Grid.setRow(jumpPill.body, 2)
        try? Canvas.setZIndex(jumpPill.body, 50)
        jumpPill.onClick = { [weak self] in self?.jumpToSelectedRow() }
        scroll.viewChanged.addHandler { [weak self] _, _ in
            self?.updateJumpPill()
            // Rows slide under a pointer that stays put: the tab card goes (TabHoverCard.Row.scrolling).
            self?.tabCard.dismiss()
        }
        scroll.sizeChanged.addHandler { [weak self] _, _ in self?.updateJumpPill() }
        creationHost.visibility = .collapsed
        root.children.append(creationHost)
        root.children.append(newSpacePlus.root)
        try? Grid.setRowSpan(newSpacePlus.root, 4)
        try? Canvas.setZIndex(newSpacePlus.root, 90)
        try? Grid.setRowSpan(creationHost, 3)
        makeDragChrome()
        watchEmptySidebarPress()
        makeLinkDropTarget()
        root.sizeChanged.addHandler { [weak self] _, _ in self?.favoritesWidthChanged() }
        // A mouse's back and forward buttons over the sidebar switch spaces (Arc's
        // SidebarView.otherMouseUp:, #233); over a page they stay Chromium's. A clear fill so the
        // sidebar's empty space takes the press too.
        root.background = UI.clear
        root.pointerReleased.addHandler { [weak self] _, args in
            guard let self, let args, let point = try? args.getCurrentPoint(nil), let properties = point.properties else { return }
            let kind = properties.pointerUpdateKind
            let xButton = kind == .xbutton1Released ? 1 : kind == .xbutton2Released ? 2 : 0
            guard let offset = MouseButtonSpaceSwitch.buttonNumber(windowsXButton: xButton).flatMap(MouseButtonSpaceSwitch.offset(buttonNumber:))
            else { return }
            args.handled = true
            self.store.focusSpace(offset: offset, window: self.windowID)
        }
        // Shift + wheel or a sideways wheel switches spaces (#93); a plain wheel scrolls the list.
        root.pointerWheelChanged.addHandler { [weak self] _, args in
            guard let self, let args, let point = try? args.getCurrentPoint(nil), let properties = point.properties else { return }
            if self.wheelOverSidebar(delta: Int(properties.mouseWheelDelta), horizontal: properties.isHorizontalMouseWheel) {
                args.handled = true
            }
        }
        root.pointerExited.addHandler { [weak self] _, _ in self?.hoverDock(nil) }
    }

    /// Draws the focused space. Everything it reads from the store is what a change redraws.
    func build() {
        // Observe the switch so disabling it cancels a pending "+" pull in every sidebar at once (#1003).
        if !store.settings.swipeBetweenSpaces { cancelSidebarWheelNavigation() }
        let space = store.focusedSpace(window: windowID)
        // An Auto theme shows its light or dark half by View ▸ Appearance (WinAppearance.forcedDark,
        // set from this setting): reading it here redraws the sidebar when it changes.
        _ = store.settings.websiteAppearance
        let tint = store.settings.sidebarFollowsPage
        if tint, let item = store.selectedTab(window: windowID), !item.isEmptyTab, let tab = item.tab {
            let current = PageTint.colors(enabled: true, fronts: [space.id: (nil, tab.themeColor)], keeping: pageColors)
            pageColors[space.id] = current[space.id]
        } else if tint {
            pageColors[space.id] = nil
        } else {
            pageColors = [:]
        }
        displayedTheme = PageTint.theme(space: space.theme, pageColor: pageColors[space.id], enabled: tint)
        palette = SidebarPalette(displayedTheme, active: windowActive)
        if let hint = renameHintItem, store.item(hint)?.tab == nil || store.item(hint)?.title != nil { renameHintItem = nil }
        let shorten = store.settings.responsiveTabTitles
        let fontSize = Double(store.settings.tabSize.textSize)
        regularTitles.begin(enabled: shorten, fontSize: fontSize, bold: false)
        boldTitles.begin(enabled: shorten, fontSize: fontSize, bold: true)
        defer { regularTitles.end(); boldTitles.end() }
        plusGlyph.foreground = palette.text
        let shownTheme = displayedTheme.resolved(systemDark: WinAppearance.isDark)
        updateBanner.apply(palette: palette, themeHex: shownTheme.accent ?? shownTheme.colors.first)
        for case let hover as PinnedIconHoverRow in kept { hover.stop() }
        kept = []
        liveSpinner.reset()
        folderRows = [:]
        shareRows = [:]
        rowMeta = []
        keyRingRows = []
        keyRingElement = nil
        divider = nil
        // A Blank Window's sidebar is "This Window" over its tabs (BlankWindowChrome, #220).
        let chrome = BlankWindowChrome.sidebar(blank: store.isBlank(space: space.id))
        if chrome.favorites || store.shownFavoritesID(of: space) != space.favoritesContainerID {
            buildFavorites(space)
        } else {
            clearFavorites()
        }
        buildHeader(space)
        list.children.clear()
        rowsHost = list
        rowDepthBase = 0
        cardLevel = 0
        cardEnd = nil
        if chrome.pinned {
            for item in store.listedPinnedItems(in: space, window: windowID) { addRow(item, depth: 0) }
        }
        if chrome.divider { addDivider() }
        if let card = store.oldTabsCard(window: windowID) { addOldTabsCard(card) }
        // Settings ▸ Tabs ▸ "Show the New Tab button above tabs": else it follows Today's last tab.
        let newTabAtTop = store.settings.newTabButtonAtTop
        if newTabAtTop { addNewTabRow(space) }
        for item in store.children(of: space.todayContainerID) { addRow(item, depth: 0) }
        if !newTabAtTop { addNewTabRow(space) }
        showCreationPage(space)
        buildSpacesBar(space)
        watchJumpPillRow()
        if let ringed = keyRingElement {
            _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [ringed] in try? ringed.startBringIntoView() }
        }
    }

    /// The ring's stops as the sidebar is drawn now: the favorites, then the list's rows.
    var keyRingStops: [SidebarKeyRing.Stop] {
        SidebarKeyRing.stops(favorites: favoriteTiles.map(\.id), rows: keyRingRows)
    }

    /// ⌃Space's ring round a row or tile in `grid`: one solid 2 DIP line in the space's ink, as Arc
    /// 1.176 draws it (FocusRingLayer's ink ring on the Mac), never hit.
    private func addKeyRing(_ stop: SidebarKeyRing.Stop, to grid: Grid, element: FrameworkElement, row: Int? = nil, column: Int? = nil) {
        guard keyRing == stop else { return }
        let ring = WinUI.Rectangle()  // not GDI's Rectangle
        ring.stroke = palette.text
        ring.strokeThickness = 2
        ring.radiusX = 6
        ring.radiusY = 6
        ring.isHitTestVisible = false
        grid.children.append(ring)
        if let row { try? Grid.setRow(ring, Int32(row)) }
        if let column { try? Grid.setColumn(ring, Int32(column)) }
        let columns = grid.columnDefinitions.count
        if row == nil, columns > 1 { try? Grid.setColumnSpan(ring, Int32(columns)) }
        try? Canvas.setZIndex(ring, 12)
        kept.append(ring)
        keyRingElement = element
    }

    // MARK: Create a Space

    /// New Space: Arc's Create a Space page takes the space's place in the sidebar, and the
    /// window shows no tab until it is left. Asked again while it is up, its name field takes the
    /// keys. A window with no spaces of its own makes the space at once.
    /// `created` runs with the space once it is made (Move to ▸ New Space…).
    func beginSpaceCreation(created: (@MainActor (UUID) -> Void)? = nil) {
        if let page = creationPage { return page.focusName() }
        guard !store.isStandalone(window: windowID) else {
            if let made = newSpaceAtOnce() { created?(made.id) }
            return
        }
        let page = SpaceCreationPageView(store: store, window: windowID, anchor: root) { [weak self] field in
            self?.actions?.focusRenameField(field)
        } onDraft: { [weak self] in
            self?.refreshDock()
        } onEnd: { [weak self] in
            self?.endCreationPage()
        }
        page.created = created
        creationPage = page
        creationHost.child = page.root
        creationHost.visibility = .visible
        build()
    }

    /// The page was left (Create Space or Cancel): the space's part comes back.
    private func endCreationPage() {
        guard creationPage != nil else { return }
        creationPage = nil
        creationHost.child = nil
        creationHost.visibility = .collapsed
        build()
        actions?.renameEnded()
    }

    /// While the page is up the space's favorites, header and list make way for it. Another space
    /// picked (the dock, a key, the wheel) cancels it, as on the Mac.
    private func showCreationPage(_ space: Space) {
        let page = creationPage
        let shown: Visibility = page == nil ? .visible : .collapsed
        header.visibility = page == nil && !store.hidesSpaceHeader(space.id) ? .visible : .collapsed
        scroll.visibility = shown
        if page != nil { favorites.visibility = .collapsed }
        guard let page else { return }
        page.apply(palette: palette, width: favoritesWidth)
        if space.id != page.origin {
            // Not while the store is being read for this drawing.
            _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [weak page] in page?.cancelCreation() }
        }
    }

    /// The now-playing player over the bottom of the tab list, under the downloads list
    /// (attached after it): the Mac's downloads list keeps the cards resting.
    func attachNowPlaying(_ tray: FrameworkElement) {
        root.children.append(tray)
        try? Grid.setRow(tray, 2)
        try? Canvas.setZIndex(tray, 40)
    }

    /// The room the resting player takes: the list's last rows can scroll out from under it.
    func reserveBottom(_ height: Double) {
        list.padding = Thickness(left: 0, top: 0, right: 0, bottom: height)
    }

    /// The downloads button goes in the footer, its list over the bottom of the tab list.
    func attachDownloads(button: FrameworkElement, list tray: FrameworkElement) {
        footer.children.append(button)
        root.children.append(tray)
        try? Grid.setRow(tray, 2)
    }

    /// The space's part `offset` sidebar widths from its place (+ to the right), while a switch slides.
    func slideSpace(offset: Double) {
        let x = offset * (root.actualWidth > 0 ? root.actualWidth : Self.restingWidth)
        for shift in slideShifts { shift.x = x }
    }

    var fill: Brush { palette.fill }
    var isDark: Bool { palette.isDark }
    var textColor: Brush { palette.text }
    var secondaryTextColor: Brush { palette.secondaryText }

    // MARK: Favorites

    /// Arc's grid (FavoritesLayout, #29): up to four columns that keep a tile at least as wide as
    /// it is tall, then the fewest that need no more rows; a short last row keeps the tile width.
    /// A tile's own colour (Tile Color) fills it, with a shade while it's open.
    /// No favorites grid (a Blank Window's sidebar).
    private func clearFavorites() {
        favorites.children.clear()
        favorites.columnDefinitions.clear()
        favorites.rowDefinitions.clear()
        favoriteTiles = []
        favoritesColumns = nil
        favorites.visibility = .collapsed
        favoritesCard.visibility = .collapsed
    }

    private func buildFavorites(_ space: Space) {
        favorites.children.clear()
        favorites.columnDefinitions.clear()
        favorites.rowDefinitions.clear()
        favoriteTiles = []
        var badges: [UUID: Bool] = [:]
        defer { favoriteBadges = badges }
        let list = store.shownFavoritesID(of: space)
        let fromSource = list != space.favoritesContainerID
        let items = store.children(of: list).filter { $0.isTab || (!fromSource && $0.isSplit) }
        favorites.visibility = items.isEmpty ? .collapsed : .visible
        showFavoritesCard()
        let grid = FavoritesLayout(count: items.count, width: CGFloat(favoritesWidth))
        favoritesColumns = items.isEmpty ? nil : grid.columns
        let ids = Set(items.map(\.id))
        for (id, notes) in musicNotes where !ids.contains(id) {
            notes.stop()
            musicNotes[id] = nil
        }
        guard !items.isEmpty else { return }
        let perRow = grid.columns
        for _ in 0..<perRow { favorites.columnDefinitions.append(UI.column(UI.star)) }
        // Settings ▸ Tabs ▸ Tab size: the tiles follow the rows' height and the corners (TabSize).
        let size = store.settings.tabSize
        let tileCorner = Double(size.tileCorner)
        for _ in 0..<grid.rows { favorites.rowDefinitions.append(UI.row(UI.pixels(Double(size.tileHeight)))) }
        let open = store.selectedTabID(window: windowID).map { store.splitContaining($0)?.id ?? $0 }
        for (i, item) in items.enumerated() {
            let tileColor = item.isSplit ? nil : item.tab?.tileColor
            let dark = FavoriteTileColors.isDark(tileColor: tileColor, spaceIsDark: palette.isDark)
            let label = tileIcon(item, dark: dark, colored: tileColor != nil)
            label.horizontalAlignment = .center
            let selected = fromSource ? store.showsDraggedOutFavorite(item.id, window: windowID) : item.id == open
            if store.settings.fadeUnloadedFavorites {
                let awake = store.paneTabIDs(for: item.id).contains { LoadedPages.shared.isAwake($0) }
                label.opacity = UnloadedTabFade.favoriteOpacity(fadeFavorites: true, awake: awake, selected: selected)
            }
            // The Mac's FavoriteTileView: the pill at rest, its hover under the pointer, lighter while
            // open; a coloured tile keeps its hue with a shade over it.
            func fill(hovered: Bool) -> Brush {
                FavoriteTileColors.fill(tileColor: tileColor, selected: selected, hovered: hovered).map { UI.brush($0) }
                    ?? UI.brush(SidebarTones.favoriteTile(dark: palette.isDark, selected: selected, hovered: hovered))
            }
            let rest = fill(hovered: false), hover = fill(hovered: true)
            // Away from its pinned page, the second click of a double-click goes back there (#264).
            let away = item.tab.map { $0.url != $0.savedURL } == true
            let tile = UI.button(label, fill: rest) { [weak self] in
                guard let self else { return }
                if fromSource {
                    _ = self.store.openDraggedOutFavorite(item.id, window: self.windowID)
                    return
                }
                let clicks = self.mouseClickCount(.item(item.id))
                self.dragPressed(.item(item.id))
                let held = Self.clickModifiers
                let modifiers: KeyChord.Modifiers = held == 4 ? .option : held == 1 ? .command : []
                let canSplit = self.store.selectedTabID(window: self.windowID).map {
                    $0 != item.id && self.store.item($0)?.isEmptyTab == false
                } ?? false
                switch FavoriteClick.action(clickCount: clicks, navigatedAway: away,
                                            modifiers: modifiers.rawValue, canSplit: canSplit) {
                case .openInSplit: self.actions?.openInSplitView(item.id)
                case .separateFromFavorite: self.actions?.separatePinnedTab(item.id)
                case .backToPinnedPage:
                    self.actions?.resetPinnedTab(item.id)
                    self.select(item.id)
                case .select: self.select(item.id)
                case .ignore: break
                }
            }
            _ = tile.resources.insert("ButtonBackgroundPointerOver", hover)
            _ = tile.resources.insert("ButtonBackgroundPressed", hover)
            let rim: Brush = selected ? favoriteRim(item, dark: dark) : UI.clear
            tile.borderThickness = Thickness(left: 2, top: 2, right: 2, bottom: 2)
            tile.cornerRadius = CornerRadius(topLeft: tileCorner, topRight: tileCorner, bottomRight: tileCorner, bottomLeft: tileCorner)
            tile.borderBrush = rim
            for key in ["ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed"] { _ = tile.resources.insert(key, rim) }
            favoriteTiles.append((tile, item.id))
            tile.horizontalAlignment = .stretch
            tile.verticalAlignment = .stretch
            if !fromSource { tile.contextFlyout = tabMenu(item) }
            let tileID = item.id
            // A Calendar favorite keeps its Live Calendar fresh for the card and Join Meeting (Arc).
            if store.settings.liveCalendar, let url = item.tab?.url, CalendarPreview.isCalendar(url) {
                LiveCalendarWin.shared.watch(favorite: url, profilePath: store.profilePath(item: item.id))
            }
            if let url = item.tab?.url, favoritePreview.previews(url) {
                // The card takes the name tip's place (Arc).
                tile.pointerEntered.addHandler { [weak self] _, _ in
                    guard let self, let tile = self.favoriteTiles.first(where: { $0.id == tileID })?.element else { return }
                    self.favoritePreview.entered(tileID, tile: tile)
                }
                tile.pointerExited.addHandler { [weak self] _, _ in self?.favoritePreview.exited(tileID) }
                tile.pointerPressed.addHandler { [weak self] _, _ in self?.favoritePreview.dismiss() }
            } else {
                ArcTip.set(tile, item.displayTitle, placement: .cursor)
            }
            favorites.children.append(tile)
            try? Grid.setRow(tile, Int32(i / perRow))
            try? Grid.setColumn(tile, Int32(i % perRow))
            addBadge(item, dark: dark, row: i / perRow, column: i % perRow, seen: &badges)
            addKeyRing(.item(item.id), to: favorites, element: tile, row: i / perRow, column: i % perRow)
            addMusicNotes(item, dark: dark, row: i / perRow, column: i % perRow)
        }
        placePeekBadge(items, perRow: perRow)
    }

    /// Arc's Peek badge on the favorite a Peek opened from (FavoritePeekBadgeWin, #1767): put on, kept,
    /// or on its way back into the tile it was on.
    private func placePeekBadge(_ items: [SidebarItem], perRow: Int) {
        let on = peekBadge.flatMap { b in items.firstIndex { $0.id == b.tabID || ($0.isSplit && $0.children.contains(b.tabID)) } }
        if let i = on { favoritePeekCell = (items[i].id, i / perRow, i % perRow) }
        guard let cell = favoritePeekCell, let i = items.firstIndex(where: { $0.id == cell.id }) else {
            favoritePeekCell = nil
            return
        }
        let tile = favoriteTiles.first { $0.id == cell.id }?.element
        let tileColor = items[i].isSplit ? nil : items[i].tab?.tileColor
        let dark = FavoriteTileColors.isDark(tileColor: tileColor, spaceIsDark: palette.isDark)
        favoritePeek.place(on: on == nil ? nil : cell.id, tile: tile, row: i / perRow, column: i % perRow,
                           iconKey: peekBadge?.iconKey, dark: dark, favicons: favicons, in: favorites)
        if favoritePeek.tileID == nil { favoritePeekCell = nil }
    }

    /// Arc's Top App badge (FavoriteBadge): a 5 DIP dot in the tile's bottom right corner while a
    /// Gmail, X, WhatsApp or Messenger page counts something unread in its title, unless the
    /// favorite's ✓Show Unread Badge is off for its host. A split's tile wears it when any pane's
    /// page does. It fades in and out over 0.3 s from where it was; a tile drawn for the first
    /// time with the dot on just shows it.
    private func addBadge(_ item: SidebarItem, dark: Bool, row: Int, column: Int, seen: inout [UUID: Bool]) {
        let panes = item.isSplit ? store.children(of: item.id).filter(\.isTab) : [item]
        let app = FavoriteBadge.badge(pages: panes.compactMap { p in p.tab.map { (url: $0.url, title: $0.savedTitle) } },
                                      offHosts: store.settings.favoriteBadgeOffHosts ?? [])
        let was = favoriteBadges[item.id]
        let shown = app != nil
        seen[item.id] = shown
        // Nothing to draw: no dot now, and none to fade out.
        guard shown || was == true else { return }
        let dot = WinUI.Ellipse()  // not GDI's Ellipse
        let side = Double(FavoriteBadge.side)
        dot.width = side
        dot.height = side
        // A dot fading out keeps its colour.
        let hex = (app ?? lastBadgeApp[item.id]).map { FavoriteBadge.color($0, dark: dark) } ?? "#EA4335"
        if let app { lastBadgeApp[item.id] = app }
        dot.fill = UI.brush(hex)
        dot.isHitTestVisible = false
        dot.horizontalAlignment = .right
        dot.verticalAlignment = .bottom
        let inset = Double(FavoriteBadge.centreInset) - side / 2
        dot.margin = Thickness(left: 0, top: 0, right: inset, bottom: inset)
        favorites.children.append(dot)
        try? Grid.setRow(dot, Int32(row))
        try? Grid.setColumn(dot, Int32(column))
        try? Canvas.setZIndex(dot, 5)
        guard let was, was != shown else { return }
        // From where it was to where it goes (Arc: opacity, 0.3 s), once the dot is on screen.
        dot.opacity = was ? 1 : 0
        let fade = ScalarTransition()
        fade.duration = TimeSpan(duration: Int64(FavoriteBadge.fadeDuration * 10_000_000))
        dot.opacityTransition = fade
        kept.append(dot)
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [dot] in
            dot.opacity = shown ? 1 : 0
        }
    }

    /// Arc's notes over a favorite that plays music (MusicNotes.plays: a music site, sound
    /// now): a split's when any of its tabs does. They finish rising once the sound stops.
    private func addMusicNotes(_ item: SidebarItem, dark: Bool, row: Int, column: Int) {
        let panes = item.isSplit ? store.children(of: item.id).filter(\.isTab) : [item]
        let plays = panes.contains { p in
            p.tab.map { MusicNotes.plays(url: $0.url, soundPlaying: soundPlayingTabIDs.contains(p.id)) } ?? false
        }
        guard plays || musicNotes[item.id]?.isActive == true else { return }
        let notes = musicNotes[item.id] ?? FavoriteMusicNotes()
        musicNotes[item.id] = notes
        notes.dark = dark
        notes.emitting = plays
        favorites.children.append(notes.canvas)
        try? Grid.setRow(notes.canvas, Int32(row))
        try? Grid.setColumn(notes.canvas, Int32(column))
        // Over the tiles round it.
        try? Canvas.setZIndex(notes.canvas, 10)
    }

    /// The open favorite's 2 DIP rim: Arc's neutral one, or with Settings ▸ Tabs ▸ Colorful
    /// favorite outline on, its logo's colours at 72 % (FavoriteSelectionTint). The Mac sweeps
    /// them round the tile; XAML has no conic brush, so they run corner to corner.
    private func favoriteRim(_ item: SidebarItem, dark: Bool) -> Brush {
        guard store.settings.favoriteLogoOutline else { return UI.brush(SidebarTones.favoriteRim(dark: dark)) }
        let tab = item.isSplit ? store.children(of: item.id).first?.tab : item.tab
        let stops = FavoriteSelectionTint.colors(iconColors: favicons.selectionColors(forKey: tab?.iconKey), dark: dark)
        let brush = LinearGradientBrush()
        brush.startPoint = WindowsFoundation.Point(x: 0, y: 0)
        brush.endPoint = WindowsFoundation.Point(x: 1, y: 1)
        for (i, hex) in stops.enumerated() {
            let stop = GradientStop()
            stop.color = UI.brush(hex).color
            stop.offset = stops.count > 1 ? Double(i) / Double(stops.count - 1) : 0
            brush.gradientStops.append(stop)
        }
        brush.opacity = SidebarTones.favoriteLogoRimOpacity
        return brush
    }

    /// The grid's width: the sidebar's, or its fixed width before the first layout.
    var favoritesWidth: Double {
        root.actualWidth > 0 ? root.actualWidth : Self.restingWidth
    }

    /// The grid again when the sidebar's width changes its columns.
    private func favoritesWidthChanged() {
        guard let columns = favoritesColumns else { return }
        let count = favoriteTiles.count
        guard FavoritesLayout(count: count, width: CGFloat(favoritesWidth)).columns != columns else { return }
        buildFavorites(store.focusedSpace(window: windowID))
    }

    /// A tile's favicon at 20 DIPs (FavoriteTileView), or its site's first letter until the
    /// icon has loaded. A split's tile shows its first tab's. On a coloured tile the icon and
    /// letter take the tile's tone, not the space's.
    private func tileIcon(_ item: SidebarItem, dark: Bool, colored: Bool) -> FrameworkElement {
        let tab = item.isSplit ? store.children(of: item.id).first?.tab : item.tab
        if let bitmap = favicons.bitmap(forKey: tab?.iconKey, onDark: dark) {
            return UI.image(bitmap, size: 20)
        }
        let ink = colored ? (dark ? UI.brush(255, 255, 255) : UI.brush(20, 20, 24)) : palette.text
        return UI.text(Self.tileLabel(item), size: 15, color: ink, trimmed: false)
    }

    private static func tileLabel(_ item: SidebarItem) -> String {
        let name = item.tab.flatMap { URL(string: $0.url)?.host }.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
            ?? item.displayTitle
        return name.first.map { String($0).uppercased() } ?? "•"
    }

    // MARK: Header

    private func buildHeader(_ space: Space) {
        header.children.clear()
        headerTitle = nil
        // Arc's single-space mode (Settings ▸ Tabs ▸ Spaces, or the space's menu).
        header.visibility = store.hidesSpaceHeader(space.id) ? .collapsed : .visible
        if renaming.spaceID == space.id {
            let spaceID = space.id
            let field = renameField(space.title, size: 14) { [weak self] text in
                self?.store.renameSpace(spaceID, to: text)
            } isCurrent: { [weak self] in self?.renaming.spaceID == spaceID } end: { [weak self] in self?.renaming.spaceID = nil }
            field.margin = Thickness(left: 2, top: 0, right: 2, bottom: 0)
            header.children.append(field)
            return
        }
        if BlankWindowChrome.sidebar(blank: store.isBlank(space: space.id)).moveTo { return buildBlankHeader(space) }
        let name = UI.text("\(space.emoji) \(space.title)".trimmingCharacters(in: .whitespaces), size: 14, color: palette.text)
        // Arc: clicking the space's name folds its pinned tabs away.
        let spaceID = space.id
        let title = UI.button(name, padding: Thickness(left: 6, top: 4, right: 6, bottom: 4)) { [weak self] in
            guard let self else { return }
            if self.mouseClickCount(.space(spaceID)) == 2, Self.clickModifiers == 0 {
                self.beginRename(space: spaceID)
                return
            }
            self.store.togglePinnedCollapsed(self.store.focusedSpaceID(window: self.windowID))
        }
        title.horizontalAlignment = .stretch
        title.horizontalContentAlignment = .left
        title.contextFlyout = spaceMenu(space)
        headerTitle = title
        header.children.append(title)
    }

    /// A Blank Window's header (Arc 1.172): "This Window", which does nothing on a click, and
    /// "Move to…" in grey at its end, listing the spaces; picking one moves the window's tabs to
    /// the top of that space's Today and closes the window (SpaceColumnView.moveToMenu).
    private func buildBlankHeader(_ space: Space) {
        let row = Grid()
        row.columnDefinitions.append(UI.column(UI.star))
        row.columnDefinitions.append(UI.column(UI.auto))
        let name = UI.text(BlankWindow.title, size: 14, color: palette.text)
        name.margin = Thickness(left: 6, top: 4, right: 6, bottom: 4)
        name.verticalAlignment = .center
        row.children.append(name)
        let label = UI.text(L10n.tr("Move to…"), size: 11, color: palette.secondaryText)
        label.fontWeight = UWP.FontWeight(weight: 500)
        let move = UI.button(label, padding: Thickness(left: 6, top: 3, right: 6, bottom: 3)) {}
        move.verticalAlignment = .center
        let menu = MenuFlyout()
        menu.shouldConstrainToRootBounds = false
        let spaceID = space.id
        for target in BlankWindowChrome.moveTargets(store.orderedSpaces, standalone: { [store] in store.isStandalone(space: $0) }) {
            let emoji = target.icon.emoji
            let item = UI.menuItem(emoji.isEmpty ? target.title : "\(emoji)  \(target.title)") { [weak self] in
                guard let self, self.store.isBlank(space: spaceID) else { return }
                self.actions?.moveBlankWindow(toSpace: target.id)
            }
            if let symbol = target.icon.symbol, let glyph = WinGlyph.known(symbol) {
                let icon = FontIcon()
                icon.glyph = glyph
                item.icon = icon
            }
            menu.items.append(item)
        }
        move.flyout = menu
        try? AutomationProperties.setName(move, L10n.tr("Move to"))
        row.children.append(move)
        try? Grid.setColumn(move, 1)
        header.children.append(row)
    }

    // MARK: Renaming

    /// Rename… on a tab or folder row (renameTab): its name turns into a field.
    func beginRename(item id: UUID) {
        renaming.spaceID = nil
        renaming.itemID = id
    }

    /// Rename Space…: the header's name turns into a field, on the space shown.
    func beginRename(space id: UUID) {
        if store.focusedSpaceID(window: windowID) != id { store.focusSpace(id, window: windowID) }
        // A header Arc's single-space mode hides has no name to edit.
        guard !store.hidesSpaceHeader(id) else { return }
        renaming.itemID = nil
        renaming.spaceID = id
    }

    /// A field over a name: Return keeps what was typed, Escape the old name, and leaving the
    /// field keeps it too, as the Mac's field ends editing. `isCurrent` says whether this field
    /// is still the rename (a redraw drops it and fires its LostFocus); `end` clears it.
    private func renameField(_ text: String, size: Double = 13, commit: @escaping @MainActor (String) -> Void,
                             isCurrent: @escaping @MainActor () -> Bool, end: @escaping @MainActor () -> Void) -> TextBox {
        let field = TextBox()
        field.text = text
        field.fontSize = size
        field.minHeight = 0
        field.padding = Thickness(left: 6, top: 3, right: 6, bottom: 3)
        field.isSpellCheckEnabled = false
        field.isTextPredictionEnabled = false
        field.verticalAlignment = .center
        field.horizontalAlignment = .stretch
        try? AutomationProperties.setName(field, L10n.tr("Name"))
        kept.append(field)
        let finish: @MainActor (Bool) -> Void = { [weak self, weak field] keep in
            guard isCurrent() else { return }
            let typed = field?.text ?? text
            end()
            if keep { commit(typed) }
            self?.actions?.renameEnded()
        }
        field.previewKeyDown.addHandler { _, args in
            guard let args else { return }
            switch Int32(truncatingIfNeeded: args.key.rawValue) {
            case 0x0D: args.handled = true; finish(true)   // Return
            case 0x1B: args.handled = true; finish(false)  // Escape
            default: break
            }
        }
        field.lostFocus.addHandler { _, _ in finish(true) }
        field.loaded.addHandler { [weak self, weak field] _, _ in
            guard let self, let field, isCurrent() else { return }
            self.actions?.focusRenameField(field)
        }
        return field
    }

    // MARK: Rows

    private func addRow(_ item: SidebarItem, depth: Int) {
        let before = rowsHost.children.count
        defer { if !item.isFolder { noteRow(item, depth: depth, at: before) } }
        if item.isFolder {
            addFolderRow(item, depth: depth)
        } else if item.isSplit {
            let titles = store.splitRowTitle(item.id)
            let selected = store.selectedTabID(window: windowID).map { store.splitContaining($0)?.id == item.id } ?? false
            // A click opens the split on the pane last focused in it (Arc: focusItemID).
            let panes = store.paneTabIDs(for: item.children.first ?? item.id)
            let focus = item.split?.focusTabID.flatMap { panes.contains($0) ? $0 : nil } ?? panes.first
            let settings = store.settings
            let fade = settings.fadeUnloadedPinnedTabs || settings.fadeUnloadedTodayTabs
                ? UnloadedTabFade.splitOpacity(fadePinned: settings.fadeUnloadedPinnedTabs, fadeToday: settings.fadeUnloadedTodayTabs,
                                               pinned: store.isPinned(item.id), selected: selected,
                                               awake: panes.map { LoadedPages.shared.isAwake($0) }).name : 1
            let row = appendRow(icon: .text("⧉"), title: titles, depth: depth, selected: selected, unread: false, closable: nil, fade: fade,
                                menu: splitMenu(item, open: selected), renames: item.id) { [weak self] in
                self?.dragPressed(.item(item.id))
                if let focus { self?.select(focus) }
            }
            addKeyRing(.item(item.id), to: row, element: row)
        } else if item.isTab {
            let closable = item.id
            let selected = store.isSelected(item.id, window: windowID)
            // A site in Developer Mode: its host and port under the title, a ring round the open tab.
            let developer = item.tab.map { store.settings.isDeveloperMode(url: $0.url) } ?? false
            // Arc: the favicon of a pinned tab away from its pinned page takes it back there (#139).
            let away = store.isPinned(item.id) && item.tab.map { $0.url != $0.savedURL } == true
            // Resting on that favicon shows the pinned page's icon (PinnedIconHover).
            let homeKey = item.tab.flatMap { PinnedIconHover.iconKey(overIcon: true, separating: false, own: $0.iconKey,
                                                                     customIconKey: $0.customIconKey, savedURL: $0.savedURL) }
            // "Fade pinned tabs / Today tabs that aren't loaded" (UnloadedTabFade): read only with a switch on, so the
            // sidebar doesn't redraw for every page made or closed otherwise.
            let settings = store.settings
            let fade = settings.fadeUnloadedPinnedTabs || settings.fadeUnloadedTodayTabs
                ? UnloadedTabFade.opacity(fadePinned: settings.fadeUnloadedPinnedTabs, fadeToday: settings.fadeUnloadedTodayTabs,
                                          pinned: store.isPinned(item.id), awake: LoadedPages.shared.isAwake(item.id), selected: selected)
                : 1
            // A live folder's item shows its plugin's mark (the Mac's liveIcon), unless the tab has an icon of its own.
            let live = item.tab.flatMap { $0.liveItemURL != nil && $0.customIconKey == nil ? item.parentID : nil }
                .flatMap { store.liveFolder(containing: $0)?.liveFolder }
                .flatMap { LiveFolderPluginStore.shared.entry(for: $0) != nil ? $0 : nil }
            // "Renamed pinned tabs show the page you're on" (RenamedTabTitle, #1560): away from its pinned page a renamed
            // pinned tab shows the page's title; off, as in Arc, it keeps its name.
            let title = RenamedTabTitle.showsPage(enabled: settings.renamedPinnedTabsShowPage, renamed: item.title != nil,
                                                  pinned: store.isPinned(item.id), navigatedAway: away) ? item.pageTitle : item.displayTitle
            // A New Tab's row wears the Cra mark where a favicon goes, with New tab opens ▸ Home Page (HomePage.rowShowsMark).
            let homeMark = HomePage.rowShowsMark(opens: settings.newTabOpens, emptyTab: item.isEmptyTab, customIcon: item.tab?.customIconKey != nil)
            let row = appendRow(icon: live.map { .plugin($0) } ?? (homeMark ? .homeMark : .favicon(item.tab?.iconKey)), title: title,
                      subtitle: item.tab?.sidebarSubtitle(developerMode: developer),
                      depth: depth, selected: selected, ring: developer && selected, unread: item.isUnread, closable: closable, fade: fade,
                      sound: TabSound.button(muted: item.tab?.muted ?? false, audible: audibleTabIDs.contains(item.id), editing: renaming.itemID == item.id).map { (item.id, $0) },
                      peek: peekBadge?.tabID == item.id ? .favicon(peekBadge?.iconKey) : nil, menu: pickedMenu(on: item.id) ?? tabMenu(item), renames: item.id,
                      homeIcon: away ? (item.id, homeKey) : nil,
                      restFill: settings.tabColors ? item.tabColor.map { UI.brush($0.swatch(dark: palette.isDark), alpha: selected ? 104 : 51) } : nil,
                      look: SidebarRowPicks.look(picked: picks.ids.contains(item.id), open: selected, picking: !picks.ids.isEmpty)) { [weak self] in
                self?.pressTab(item.id, awayFromHome: away)
            }
            if let hex = store.container(ofItem: item.id)?.color.hex { addContainerBar(hex, to: row) }
            addKeyRing(.item(item.id), to: row, element: row)
            let id = item.id
            // The row by its id: a weak capture of a WinRT wrapper made in Swift would come back nil.
            // A pull request in a live folder gets Arc's Previews card instead of Dia's tab card
            // (the Mac's tabPreviewHover, which comes first): not on the open tab.
            if !selected, favoritePreview.previewsRow(id) {
                row.pointerEntered.addHandler { [weak self] _, _ in
                    guard let self, let row = self.rowMeta.first(where: { $0.itemID == id })?.element else { return }
                    self.favoritePreview.entered(id, tile: row)
                }
                row.pointerExited.addHandler { [weak self] _, _ in self?.favoritePreview.exited(id) }
                row.pointerPressed.addHandler { [weak self] _, _ in self?.favoritePreview.dismiss() }
            } else {
                row.pointerEntered.addHandler { [weak self] _, _ in
                    guard let self, let row = self.rowMeta.first(where: { $0.itemID == id })?.element else { return }
                    self.tabCard.entered(id, row: row)
                }
                row.pointerExited.addHandler { [weak self] _, _ in self?.tabCard.exited(id) }
                row.pointerPressed.addHandler { [weak self] _, _ in self?.tabCard.dismiss() }
            }
        }
    }

    /// A folder's row (the Mac's FolderRowView and SidebarMenus.folder): its glyph open or closed,
    /// with its symbol (Change Icon…) and colour (Icon Color ▸). A closed folder still lists the
    /// open tab, and any tab peeked out of it, under itself (FolderPeek, #85).
    private func addFolderRow(_ folder: SidebarItem, depth: Int) {
        let open = store.isExpanded(folder.id, window: windowID)
        let id = folder.id
        // Open folders on cards (SidebarFolderCards, #971): an open folder and its rows sit on
        // Dia's card, a folder open inside it on one of its own; the header is Dia's.
        let cards = store.settings.folderCards
        let group: TabGroupCards.Group = folder.isLiveFolder ? .liveFolder : folder.isTabGroup ? .tidyTabs
            : folder.isLinkGroup ? .linkGroup : .folder
        let header = TabGroupCards.header(group, expanded: open, cards: cards)
        let color = GroupColor.drawn(id, cards: cards, item: { [store] in store.item($0) })
        let outer = (host: rowsHost, base: rowDepthBase)
        let carded = cards && open
        if carded { openCard(depth: depth, color: color) }
        defer {
            if carded {
                rowsHost = outer.host
                rowDepthBase = outer.base
                cardLevel -= 1
                cardEnd = (outer.host, outer.host.children.count)
            }
        }
        // On cards a group's menu is Dia's (a live folder's keeps Arc's, under Color ▸).
        let menu = folder.isLiveFolder ? liveFolderMenu(folder, cards: cards)
            : folder.isTabGroup && !cards ? todayHeaderMenu(id)
            : cards ? cardsGroupMenu(folder, group: group) : arcFolderMenu(folder, open: open, cards: cards)
        let peeked = open ? [] : store.peekedTabs(in: id, window: windowID)
        let tones = color.tones(dark: palette.isDark)
        let row = appendRow(icon: .folder(open: open, look: FolderIconLook.drawn(folder, enabled: store.settings.moreFolderIcons),
                                         style: folder.folderIcon, peeking: header.peekDots && !peeked.isEmpty, plugin: folder.liveFolder),
                  title: folder.displayTitle, depth: depth, selected: false, unread: false, closable: nil,
                  menu: pickedMenu(on: id) ?? menu, renames: folder.isLiveFolder ? nil : id,
                  header: cards ? (semibold: header.semibold, chevron: header.chevron, color: tones.title.map { UI.brush($0) }) : nil,
                  restFill: header.showsBox(color: color, hovered: false) ? UI.brush(tones.box, alpha: UI.byte(tones.boxAlpha)) : nil,
                  look: picks.ids.contains(id) ? .picked : .plain) { [weak self] in
            // Ctrl and Shift pick the folder, which stays open or closed (#1972). A live folder isn't picked.
            guard let self else { return }
            self.folderPreview.pressed(id)
            if !folder.isLiveFolder, self.pickPressed(id) { return }
            self.dragPressed(.item(id), .folder(id, store: self.store, window: self.windowID))
        }
        noteRow(folder, depth: depth, at: rowsHost.children.count - 1)
        addKeyRing(.item(id), to: row, element: row)
        if folder.isLiveFolder { addLiveFolderAccessory(folder, to: row) }
        folderRows[id] = row
        if !open {
            row.pointerEntered.addHandler { [weak self] _, _ in self?.folderPreview.entered(id) }
            // The row's button keeps a left press to itself (its action above tells the preview); this is a right one.
            row.pointerPressed.addHandler { [weak self] _, _ in self?.folderPreview.pressed(id) }
        }
        guard open else {
            for tab in peeked { addRow(tab, depth: depth + 1) }
            return
        }
        let children = store.children(of: id)
        if children.isEmpty {
            let empty = UI.text("Empty", size: 12, color: palette.secondaryText)
            empty.margin = Thickness(left: Double(depth + 1 - rowDepthBase) * 16 + 10, top: 2, right: 0, bottom: 4)
            rowsHost.children.append(empty)
        }
        for child in children { addRow(child, depth: depth + 1) }
    }

    /// Opens or closes a folder in this window only, as in Arc (#1664): another window keeps its own.
    private func setExpanded(_ id: UUID, _ open: Bool) {
        store.setExpanded(id, open, window: windowID)
    }

    /// Dia's tab group card under an open folder (the Mac's SpaceListView.paintCard): the color's
    /// box (white 12 % over a dark space, black 7 % over a light one when neutral) edged in white or
    /// black 10 %, SidebarFolderCards.pad inside, rounding `pad` less per level. The folder's rows
    /// go on it, indented from the folder's depth; a card right after another keeps `between` from it.
    private func openCard(depth: Int, color: GroupColor) {
        let pad = Double(SidebarFolderCards.pad)
        let tones = color.tones(dark: palette.isDark)
        let card = Border()
        card.background = UI.brush(tones.box, alpha: UI.byte(tones.boxAlpha))
        let edge: UInt8 = palette.isDark ? 255 : 0
        card.borderBrush = UI.brush(edge, edge, edge, alpha: 26)
        card.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        let r = Double(SidebarFolderCards.cornerRadius(level: cardLevel, roundness: store.settings.tabSize.roundness))
        card.cornerRadius = CornerRadius(topLeft: r, topRight: r, bottomRight: r, bottomLeft: r)
        card.padding = Thickness(left: pad - 1, top: pad - 1, right: pad - 1, bottom: pad - 1)
        let follows = cardEnd.map { $0.host === rowsHost && $0.count == rowsHost.children.count } ?? false
        // The pad is inside the card: its edge sits where the folder's row would start without it.
        card.margin = Thickness(left: Double(depth - rowDepthBase) * 16, top: follows ? Double(SidebarFolderCards.between) : 0,
                                right: 0, bottom: 0)
        let inner = StackPanel()
        card.child = inner
        rowsHost.children.append(card)
        kept += [card, inner]
        rowsHost = inner
        rowDepthBase = depth
        cardLevel += 1
    }

    /// Arc's folder menu (the Mac's SidebarMenus.folder); on cards a live folder's, under Color ▸.
    private func appendOpenFolderTabs(to menu: MenuFlyout, id: UUID) {
        guard PinnedTabOpening.isInPinned(id, item: store.item) else { return }
        let entry = UI.menuItem(L10n.tr("Open All in New Tabs")) { [weak self] in
            guard let self else { return }
            self.store.openPinnedFolderInToday(id, window: self.windowID)
        }
        entry.isEnabled = !PinnedTabOpening.folderTabs(id, item: store.item).isEmpty
        menu.items.append(entry)
    }

    private func todayHeaderMenu(_ id: UUID) -> MenuFlyout {
        let menu = MenuFlyout()
        menu.items.append(UI.menuItem(L10n.tr("Rename…")) { [weak self] in self?.beginRename(item: id) })
        menu.items.append(UI.menuItem(L10n.tr("New Tab in Group")) { [weak self] in self?.actions?.newTabInGroup(id) })
        menu.items.append(UI.menuItem(L10n.tr("Move to Folder")) { [weak self] in
            guard let self, let folder = self.store.folderFromGroup(id) else { return }
            self.beginRename(item: folder.id)
        })
        menu.items.append(UI.menuItem(L10n.tr("Remove header")) { [weak self] in self?.store.removeGroupHeader(id) })
        return menu
    }

    private func arcFolderMenu(_ folder: SidebarItem, open: Bool, cards: Bool) -> MenuFlyout {
        let id = folder.id
        let menu = MenuFlyout()
        if cards { appendColorMenu(to: menu, folder) }
        menu.items.append(UI.menuItem(open ? "Collapse" : "Expand") { [weak self] in self?.setExpanded(id, !open) })
        if !folder.isLiveFolder {
            menu.items.append(UI.menuItem(L10n.tr("Change Icon…")) { [weak self] in self?.showFolderIconPicker(id) })
            menu.items.append(UI.menuItem(L10n.tr("Rename…")) { [weak self] in self?.beginRename(item: id) })
            menu.items.append(UI.menuItem(L10n.tr("New Folder Inside")) { [weak self] in
                guard let self else { return }
                // Arc names a new folder at once, first inside the folder, which opens.
                let inner = self.store.createFolder(named: "New Folder", in: id, index: 0)
                self.setExpanded(id, true)
                self.beginRename(item: inner.id)
            })
            menu.items.append(folderIconColorMenu(folder))
            appendOpenFolderTabs(to: menu, id: id)
        }
        if !folder.isLiveFolder {
            menu.items.append(MenuFlyoutSeparator())
            menu.items.append(shareRow(TabGroupEdits.shareRow(cards: cards), in: menu, for: id, kind: TabGroupEdits.containerName(cards: cards)))
        }
        // Arc's Move to ▸ (upstream #662): the folder goes to the end of that space's Pinned with
        // all it holds.
        if let move = moveToMenu(id) { menu.items.append(move) }
        menu.items.append(MenuFlyoutSeparator())
        menu.items.append(UI.menuItem(L10n.tr("Delete Folder (archives tabs)")) { [weak self] in self?.store.deleteFolder(id) })
        return menu
    }

    /// A Share row that copies `id`'s link (FolderShareLink, #357), dimmed with no web page to share. The folder is read as
    /// the menu opens, not as the sidebar draws: a closed folder's tabs would redraw it with every title they get.
    private func shareRow(_ title: String, in menu: MenuFlyout, for id: UUID, kind: String) -> MenuFlyoutItem {
        let row = UI.menuItem(title) { [weak self] in
            guard let self, let link = self.sharedItem(id).flatMap(FolderShareLink.url(for:)) else { return }
            self.actions?.copyShareLink(link, kind: kind, toast: ShareLinkPrompt.toast(kind: kind))
        }
        // Held here: the menu's own handler holding the row would keep both for good.
        shareRows[id] = row
        menu.opening.addHandler { [weak self] _, _ in
            guard let self else { return }
            self.shareRows[id]?.isEnabled = (self.sharedItem(id)?.linkCount ?? 0) > 0
        }
        return row
    }

    /// What a row's link carries: a split's panes as the pages they are on, a folder with all it holds.
    private func sharedItem(_ id: UUID) -> FolderShareLink.Folder? {
        guard let item = store.item(id) else { return nil }
        return item.isSplit ? FolderShareLink.picked(store.children(of: id)) : FolderShareLink.folder(item) { store.children(of: $0) }
    }

    // MARK: Live folders

    /// A live folder's refresh button at the row's end (the Mac's FolderRowView accessory): on
    /// hover at rest, always while it runs (dimmed, nothing to click) or after a failure, when it
    /// is Arc's warning instead (a key for single sign-on): a click signs in, or tries again.
    private func addLiveFolderAccessory(_ folder: SidebarItem, to row: Grid) {
        guard let live = folder.liveFolder else { return }
        let id = folder.id
        let manager = LiveFolderManager.shared
        let busy = manager.refreshing.contains(id)
        let alert = busy ? nil : live.alert
        let glyph = FontIcon()
        glyph.glyph = alert.map { $0.symbol == "key" ? "\u{E8D7}" : "\u{E7BA}" } ?? "\u{E72C}"  // Permissions, Warning, Refresh
        glyph.fontSize = 12
        glyph.foreground = palette.secondaryText
        let signIn = alert?.url
        let button = UI.button(glyph, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
            if let signIn { self?.actions?.openInNewTab(signIn) } else { LiveFolderManager.shared.refresh(id) }
        }
        button.width = Self.closeSize
        button.height = Self.closeSize
        button.horizontalAlignment = .right
        button.verticalAlignment = .center
        button.margin = Thickness(left: 0, top: 0, right: Double(TabRowTrailing.endInset), bottom: 0)
        if busy {
            // The Mac's spinner where the button sits: the glyph turns until the refresh is back.
            glyph.width = 12
            glyph.height = 12
            glyph.renderTransform = liveSpinner.transform(size: 12)
        }
        let help: String
        if busy {
            help = "Updating…"
        } else if let alert {
            if case .failed(let error) = alert { help = "\(manager.status(error, live: live)). Click to try again." } else { help = alert.help ?? "" }
        } else {
            help = live.lastFetch == nil ? "Refresh" : "Refresh · \(manager.lastUpdate(live))"
        }
        try? AutomationProperties.setName(button, help)
        ArcTip.set(button, help)
        let always = busy || alert != nil
        button.visibility = always ? .visible : .collapsed
        row.children.append(button)
        try? Grid.setColumn(button, 0)
        kept += [button, glyph]
        if !always {
            row.pointerEntered.addHandler { [weak button] _, _ in button?.visibility = .visible }
            row.pointerExited.addHandler { [weak button] _, _ in button?.visibility = .collapsed }
        }
    }

    private func toggleItem(_ title: String, on: Bool, enabled: Bool = true, _ action: @escaping @MainActor () -> Void) -> ToggleMenuFlyoutItem {
        let item = ToggleMenuFlyoutItem()
        item.text = title
        item.isChecked = on
        item.isEnabled = enabled
        item.click.addHandler { _, _ in action() }
        return item
    }

    private func noteItem(_ title: String) -> MenuFlyoutItem {
        let item = UI.menuItem(title) {}
        item.isEnabled = false
        return item
    }

    /// The live folder's menu (the Mac's SidebarMenus.liveFolder, Arc's liveFolderContextMenu): the
    /// plugin's submenu (when it last updated, Fetch Interval, Refresh, its filters, option groups,
    /// groups to hide, its sign-in switch and links), Move to ▸, Icon Color ▸, Rename…, Copy All
    /// Links as Markdown and Delete Live Folder. On cards, Color ▸ first.
    private func liveFolderMenu(_ item: SidebarItem, cards: Bool) -> MenuFlyout {
        let id = item.id
        let manager = LiveFolderManager.shared
        let live = item.liveFolder ?? LiveFolderData()
        let menu = MenuFlyout()
        if cards { appendColorMenu(to: menu, item) }
        let entry = LiveFolderPluginStore.shared.entry(for: live)
        let requests = MenuFlyoutSubItem()
        requests.text = entry?.presentation.menuTitle ?? item.title ?? "Live Folder"
        menu.items.append(requests)
        requests.items.append(noteItem(manager.refreshing.contains(id) ? "Updating…" : manager.lastUpdate(live)))
        if let detail = live.plugin?.detailLabel { requests.items.append(noteItem(detail)) }
        if let intervals = entry?.presentation.refreshIntervals, !intervals.isEmpty {
            let sub = MenuFlyoutSubItem()
            sub.text = L10n.tr("Fetch Interval")
            let current = live.effectiveRefreshInterval(default: entry?.presentation.defaultRefreshInterval ?? LiveFolderManager.refreshInterval)
            for seconds in intervals {
                sub.items.append(toggleItem(LiveFolderRefreshInterval.title(for: seconds), on: abs(current - seconds) < 1) { [weak self] in
                    self?.store.updateLiveFolder(id) { $0.refreshInterval = seconds }
                    LiveFolderManager.shared.refreshStale()
                })
            }
            requests.items.append(sub)
        }
        requests.items.append(UI.menuItem(L10n.tr("Refresh")) { LiveFolderManager.shared.refresh(id) })
        if let filters = entry?.presentation.filters, !filters.isEmpty {
            requests.items.append(MenuFlyoutSeparator())
            for filter in filters {
                let on = live.plugin?.filters.contains(filter.id) == true
                requests.items.append(toggleItem(filter.title, on: on) { [weak self] in
                    self?.store.updateLiveFolder(id) { live in
                        if on { live.plugin?.filters.removeAll { $0 == filter.id } } else { live.plugin?.filters.append(filter.id) }
                    }
                    LiveFolderManager.shared.refresh(id, force: true)
                })
            }
        }
        if let groups = entry?.presentation.optionGroups, !groups.isEmpty {
            requests.items.append(MenuFlyoutSeparator())
            for group in groups {
                let selected = live.plugin?.selectedOption(for: group)
                let sub = MenuFlyoutSubItem()
                sub.text = group.title
                for choice in group.choices {
                    sub.items.append(toggleItem(choice.title, on: selected == choice.id) { [weak self] in
                        self?.store.updateLiveFolder(id) { $0.plugin?.settings[group.id] = choice.id }
                        LiveFolderManager.shared.refresh(id, force: true)
                    })
                }
                requests.items.append(sub)
            }
        }
        let repos = store.liveRepositories(id, fetched: manager.repositories[id])
        if !repos.isEmpty, let groups = entry?.presentation.groups {
            requests.items.append(MenuFlyoutSeparator())
            let sub = MenuFlyoutSubItem()
            sub.text = groups.title
            sub.items.append(noteItem(groups.description))
            sub.items.append(MenuFlyoutSeparator())
            for repo in repos {
                let shown = !live.filter.isRepositoryHidden(repo)
                sub.items.append(toggleItem(repo, on: shown) { [weak self] in
                    self?.store.updateLiveFolder(id) { $0.filter.setRepository(repo, hidden: shown) }
                    LiveFolderManager.shared.refresh(id, force: true)
                })
            }
            requests.items.append(sub)
        }
        // Arc's Single Sign-On ▸ Required, shown while some items wait for it and while it's off.
        if let toggle = entry?.presentation.signInSwitch, let plugin = live.plugin,
           !plugin.signInRequired || plugin.snapshot?.warning != nil || plugin.snapshot?.actions.isEmpty == false {
            requests.items.append(MenuFlyoutSeparator())
            let sub = MenuFlyoutSubItem()
            sub.text = toggle.title
            if let message = toggle.note { sub.items.append(noteItem(message)) }
            let required = plugin.signInRequired
            sub.items.append(toggleItem(toggle.item, on: required) { [weak self] in
                self?.store.updateLiveFolder(id) { $0.plugin?.signInRequired = !required }
                LiveFolderManager.shared.refresh(id, force: true)
            })
            requests.items.append(sub)
        }
        if live.lastError == .notSignedIn, let signIn = live.plugin?.signIn {
            requests.items.append(MenuFlyoutSeparator())
            requests.items.append(UI.menuItem(signIn.title) { [weak self] in self?.actions?.openInNewTab(signIn.url) })
        } else if let plugin = live.plugin, !plugin.heldBackActions.isEmpty {
            requests.items.append(MenuFlyoutSeparator())
            if let message = plugin.snapshot?.actionMessage { requests.items.append(noteItem(message)) }
            for action in plugin.heldBackActions {
                requests.items.append(UI.menuItem(action.title) { [weak self] in self?.actions?.openInNewTab(action.url) })
            }
        }
        menu.items.append(MenuFlyoutSeparator())
        if let move = moveToMenu(id) { menu.items.append(move) }
        menu.items.append(MenuFlyoutSeparator())
        menu.items.append(folderIconColorMenu(item))
        menu.items.append(UI.menuItem(L10n.tr("Rename…")) { [weak self] in self?.beginRename(item: id) })
        let copy = UI.menuItem(L10n.tr("Copy All Links as Markdown")) { [weak self] in
            guard let self else { return }
            let lines = self.store.tabs(under: id).compactMap { c in c.tab.map { "- [\(c.displayTitle)](\($0.liveItemURL ?? $0.url))" } }
            _ = cra_clipboard_set_text(lines.joined(separator: "\n"))
        }
        copy.isEnabled = !item.children.isEmpty
        menu.items.append(copy)
        menu.items.append(MenuFlyoutSeparator())
        menu.items.append(UI.menuItem(L10n.tr("Delete Live Folder")) { [weak self] in self?.actions?.confirmDeleteLiveFolder(id) })
        return menu
    }

    /// Live Folders ▸ in the space menu (the Mac's SidebarMenus.addLiveFolderPlugins): a plugin with
    /// no setup is ticked while the space has its folder (a click asks to delete it); one that asks
    /// for an address lists each folder made from it, ticked, then "Name…" to add another.
    private func liveFoldersMenu(_ space: Space) -> MenuFlyoutSubItem {
        let sub = MenuFlyoutSubItem()
        sub.text = L10n.tr("Live Folders")
        let standalone = store.isStandalone(space: space.id)
        for entry in LiveFolderPluginStore.shared.sortedEntries {
            let plugin = entry.package.manifest.id
            let existing = store.liveFolders.filter { store.isInSpace($0.id, space.id) && $0.liveFolder?.plugin?.id == plugin }
                .sorted { ($0.liveFolder?.plugin?.instanceLabel ?? "") < ($1.liveFolder?.plugin?.instanceLabel ?? "") }
            if entry.presentation.setup == nil {
                sub.items.append(toggleItem(entry.package.manifest.name, on: !existing.isEmpty, enabled: !standalone) { [weak self] in
                    if let folder = existing.first { self?.actions?.confirmDeleteLiveFolder(folder.id) }
                    else { self?.actions?.addLiveFolder(plugin: plugin, space: space.id) }
                })
            } else {
                for folder in existing {
                    let folderID = folder.id
                    sub.items.append(toggleItem(folder.liveFolder?.plugin?.instanceLabel ?? entry.package.manifest.name, on: true) { [weak self] in
                        self?.actions?.confirmDeleteLiveFolder(folderID)
                    })
                }
                let add = UI.menuItem(entry.package.manifest.name + "…") { [weak self] in
                    self?.actions?.addLiveFolder(plugin: plugin, space: space.id)
                }
                add.isEnabled = !standalone
                sub.items.append(add)
            }
        }
        if sub.items.count == 0 {
            sub.items.append(noteItem(LiveFolderPluginStore.shared.loaded ? "No Plugins" : "Loading…"))
        }
        return sub
    }

    /// A group's menu on Open folders on cards (the Mac's SidebarMenus.cardsGroup): Dia's rows in
    /// Dia's order (TabGroupEdits.menu), a separator between sections, opening with Color ▸.
    private func cardsGroupMenu(_ item: SidebarItem, group: TabGroupCards.Group) -> MenuFlyout {
        let menu = MenuFlyout()
        let id = item.id, pinned = store.isPinned(id)
        for (i, section) in TabGroupEdits.menu(group).enumerated() {
            if i > 0 { menu.items.append(MenuFlyoutSeparator()) }
            for row in section {
                switch row {
                case .color: appendColorMenu(to: menu, item, separator: false)
                case .rename: menu.items.append(UI.menuItem(L10n.tr("Rename…")) { [weak self] in self?.beginRename(item: id) })
                case .changeIcon: menu.items.append(UI.menuItem(L10n.tr("Change Icon…")) { [weak self] in self?.showFolderIconPicker(id) })
                case .pin:
                    // A Blank Window has no Pinned to go to, and a live folder in a group never moves into Today.
                    let entry = UI.menuItem(pinned ? "Unpin" : "Pin") { [weak self] in
                        guard let self else { return }
                        if pinned { self.store.unpinGroup(id) } else { _ = self.store.pinGroup(id) }
                    }
                    entry.isEnabled = pinned ? TabGroupEdits.canUnpin(id, item: { [store] in store.item($0) })
                        : !store.isBlank(space: store.spaceID(ofItem: id))
                    menu.items.append(entry)
                case .newTabInGroup:
                    if pinned { appendOpenFolderTabs(to: menu, id: id) }
                    menu.items.append(UI.menuItem(L10n.tr("New Tab in Group")) { [weak self] in self?.actions?.newTabInGroup(id) })
                case .newGroup:
                    let entry = UI.menuItem(L10n.tr("New Group")) { [weak self] in
                        guard let self, let made = self.store.newGroup(inside: id) else { return }
                        self.beginRename(item: made)
                    }
                    entry.isEnabled = store.newGroupPlace(inside: id) != nil
                    menu.items.append(entry)
                case .separateTabs: menu.items.append(UI.menuItem(L10n.tr("Separate Tabs")) { [weak self] in self?.store.separateTabs(id) })
                case .duplicate:
                    menu.items.append(UI.menuItem(L10n.tr("Duplicate")) { [weak self] in
                        guard let self else { return }
                        _ = self.store.duplicateGroup(id, window: self.windowID)
                    })
                case .copyAllLinks:
                    let urls = store.tabs(under: id).compactMap { $0.tab?.url }
                    let entry = UI.menuItem(L10n.tr("Copy All Links")) { [weak self] in
                        _ = WinShell.copy(CleanURL.links(urls))
                        self?.actions?.showToast(L10n.tr("Copied item links"), action: nil)
                    }
                    entry.isEnabled = !urls.isEmpty
                    menu.items.append(entry)
                case .shareGroup:
                    menu.items.append(shareRow(TabGroupEdits.shareRow(cards: true), in: menu, for: id, kind: TabGroupEdits.containerName(cards: true)))
                case .moveTo: if let move = moveToMenu(id) { menu.items.append(move) }
                case .remove:
                    menu.items.append(UI.menuItem(TabGroupEdits.removeRow(belowLine: !pinned, cards: true)) { [weak self] in
                        self?.store.deleteFolder(id, closing: TabGroupEdits.closesWhole(belowLine: !pinned, cards: true))
                    })
                }
            }
        }
        return menu
    }

    /// Dia's color swatches as Color ▸ (a menu flyout holds no row of swatches): Dia's 8, the
    /// drawn one ticked, a second pick of the group's own color removing it (GroupColor.clicked),
    /// then Other Color… (Windows' colour dialog) for a color of the person's own.
    private func appendColorMenu(to menu: MenuFlyout, _ item: SidebarItem, separator: Bool = true) {
        let id = item.id, tab = item.isTab
        let own = tab ? item.tabColor : item.groupColor
        let drawn = tab ? (own ?? .neutral) : GroupColor.drawn(id, cards: true, item: { [store] in store.item($0) })
        let sub = MenuFlyoutSubItem()
        sub.text = tab ? L10n.tr("Tab Color") : L10n.tr("Color")
        func set(_ color: GroupColor?, in store: SidebarStore) {
            if tab { store.setTabColor(color, for: id) } else { store.setGroupColor(color, for: id) }
        }
        for color in GroupColor.dias {
            let entry = ToggleMenuFlyoutItem()
            entry.text = color.rawValue.prefix(1).uppercased() + color.rawValue.dropFirst()
            entry.isChecked = tab ? own == color : color == drawn
            let dot = FontIcon()
            dot.glyph = "\u{E91F}"  // Segoe Fluent Icons' filled circle
            dot.foreground = UI.brush(color.swatch(dark: palette.isDark))
            entry.icon = dot
            entry.click.addHandler { [weak self] _, _ in
                guard let self else { return }
                let current = self.store.item(id)
                set(GroupColor.clicked(color, own: tab ? current?.tabColor : current?.groupColor), in: self.store)
            }
            sub.items.append(entry)
        }
        sub.items.append(MenuFlyoutSeparator())
        let other = ToggleMenuFlyoutItem()
        other.text = "Other Color…"
        other.isChecked = drawn.isCustom
        other.click.addHandler { [weak self] _, _ in
            guard let self else { return }
            if GroupColor.ringRemoves(own: own) { return set(nil, in: self.store) }
            var picked: UInt32 = 0
            let owner = UInt(bitPattern: GetActiveWindow())
            let start = drawn.isCustom ? FavoriteTileColors.dialogRGB(tileColor: drawn.rawValue) : -1
            guard cra_choose_color(owner, Int32(start), &picked) != 0,
                  let color = GroupColor(rawValue: FavoriteTileColors.hex(rgb: picked)) else { return }
            set(color, in: self.store)
        }
        sub.items.append(other)
        if tab {
            let remove = UI.menuItem(L10n.tr("Remove Color")) { [weak self] in self?.store.setTabColor(nil, for: id) }
            remove.isEnabled = own != nil
            sub.items.append(remove)
        }
        menu.items.append(sub)
        if separator { menu.items.append(MenuFlyoutSeparator()) }
    }

    /// Icon Color ▸ Auto, White, Black (the Mac's SidebarMenus.iconColor).
    private func folderIconColorMenu(_ folder: SidebarItem) -> MenuFlyoutSubItem {
        let sub = MenuFlyoutSubItem()
        sub.text = L10n.tr("Icon Color")
        for (title, style) in [("Auto", FolderIconStyle?.none), ("White", .white), ("Black", .black)] {
            let entry = ToggleMenuFlyoutItem()
            entry.text = title
            entry.isChecked = folder.folderIcon == style
            entry.click.addHandler { [weak self] _, _ in self?.store.setFolderIcon(style, for: folder.id) }
            sub.items.append(entry)
        }
        return sub
    }

    /// Change Icon…: Arc's picker under the folder's row (the Mac's FolderIconPicker): "Icon",
    /// Remove Icon while it has one, and the 24 symbols eight to a row, its own one filled.
    func showFolderIconPicker(_ id: UUID) {
        guard let folder = store.item(id), let row = folderRows[id] else { return }
        if store.settings.moreFolderIcons { return showMoreFolderIconPicker(folder, at: row) }
        let current = folder.folderSymbol
        let flyout = Flyout()
        let panel = StackPanel()
        panel.orientation = .vertical
        panel.spacing = 8
        let header = StackPanel()
        header.orientation = .horizontal
        header.spacing = 14
        let title = UI.text(L10n.tr("Icon"), size: 13, trimmed: false)
        title.fontWeight = UWP.FontWeight(weight: 700)
        title.verticalAlignment = .center
        header.children.append(title)
        if current != nil {
            let bin = FontIcon()
            bin.glyph = "\u{E74D}"  // Delete
            bin.fontSize = 14
            let remove = UI.button(bin, padding: Thickness(left: 4, top: 2, right: 4, bottom: 2)) { [weak self, weak flyout] in
                self?.store.setFolderSymbol(nil, for: id)
                try? flyout?.hide()
            }
            try? AutomationProperties.setName(remove, L10n.tr("Remove Icon"))
            ArcTip.set(remove, L10n.tr("Remove Icon"))
            header.children.append(remove)
        }
        panel.children.append(header)
        let grid = Grid()
        for _ in 0..<8 { grid.columnDefinitions.append(UI.column(UI.pixels(31))) }
        for _ in 0..<3 { grid.rowDefinitions.append(UI.row(UI.pixels(31))) }
        for (i, symbol) in FolderSymbol.allCases.enumerated() {
            let mark = Self.folderSymbolText(symbol, size: 14)
            let cell = UI.button(mark, fill: symbol == current ? palette.selected : nil,
                                 padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self, weak flyout] in
                self?.store.setFolderSymbol(symbol, for: id)
                try? flyout?.hide()
            }
            cell.width = 29
            cell.height = 29
            try? AutomationProperties.setName(cell, symbol.title)
            ArcTip.set(cell, symbol.title)
            grid.children.append(cell)
            try? Grid.setRow(cell, Int32(i / 8))
            try? Grid.setColumn(cell, Int32(i % 8))
        }
        panel.children.append(grid)
        flyout.content = panel
        kept.append(flyout)
        try? flyout.showAt(row)
    }

    /// Change Icon… on a folder under Settings ▸ Tabs ▸ More folder icons (FolderIconLook, the Mac's
    /// FolderIconPicker): a tab's Emoji | Icon picker, opening on Emoji while the folder has no icon
    /// or an emoji, its Icon tab Arc's 24 glyphs first, and Inside Folder | Replace Folder under it.
    private func showMoreFolderIconPicker(_ folder: SidebarItem, at row: FrameworkElement) {
        let id = folder.id
        let current: SpaceIcon = switch folder.folderIconPick {
        case .emoji(let e)?: .emoji(e)
        case let pick?: .symbol(pick.pickerID)
        case nil: .none
        }
        let placement = StackPanel()
        placement.orientation = .horizontal
        placement.spacing = 6
        placement.horizontalAlignment = .center
        placement.margin = Thickness(left: 0, top: 6, right: 0, bottom: 6)
        let replaces = folder.folderIconReplaces == true
        for (title, on) in [("Inside Folder", false), ("Replace Folder", true)] {
            let choice = UI.button(UI.text(title, size: 12, trimmed: false), fill: on == replaces ? palette.selected : nil) { [weak self] in
                self?.store.setFolderIconReplaces(on, for: id)
                try? self?.iconPicker?.flyout.hide()
            }
            placement.children.append(choice)
            kept.append(choice)
        }
        let picker = SpaceIconPickerView(current: current, dark: palette.isDark, folderGlyphs: true, footer: placement) { [weak self] icon in
            guard let self else { return }
            let pick: FolderIconPick? = switch icon {
            case .emoji(let e): .emoji(e)
            case .symbol(let name): FolderIconPick(pickerID: name)
            case .image, .none: nil
            }
            self.store.setFolderIconPick(pick, for: id)
        }
        iconPicker = picker
        picker.show(at: row)
    }

    /// A folder's icon (FolderIconPick): Arc's glyph, an SF Symbol Segoe Fluent Icons can draw (else
    /// a dot), or an emoji in its own colours.
    static func folderPickMark(_ pick: FolderIconPick, size: Double, color: Brush) -> FrameworkElement {
        switch pick {
        case .arc(let symbol):
            return folderSymbolText(symbol, size: size, color: color)
        case .system(let name):
            let glyph = FontIcon()
            glyph.glyph = WinGlyph.known(name) ?? "\u{2022}"
            glyph.fontSize = size
            glyph.foreground = color
            glyph.horizontalAlignment = .center
            glyph.verticalAlignment = .center
            return glyph
        case .emoji(let emoji):
            let t = UI.text(emoji, size: size, trimmed: false)
            t.horizontalAlignment = .center
            t.verticalAlignment = .center
            return t
        }
    }

    /// A folder symbol in one colour: Segoe UI Symbol's character for it (Arc draws its own).
    static func folderSymbolText(_ symbol: FolderSymbol, size: Double, color: Brush? = nil) -> TextBlock {
        let t = UI.text(folderSymbolCharacter(symbol), size: size, color: color, trimmed: false)
        t.fontFamily = FontFamily("Segoe UI Symbol")
        t.isColorFontEnabled = false
        t.horizontalAlignment = .center
        t.verticalAlignment = .center
        return t
    }

    private static func folderSymbolCharacter(_ symbol: FolderSymbol) -> String {
        switch symbol {
        case .star: return "\u{2605}"
        case .bookmark: return "\u{1F516}"
        case .heart: return "\u{2665}"
        case .bolt: return "\u{26A1}"
        case .triangle: return "\u{25B2}"
        case .asterisk: return "\u{2731}"
        case .bell: return "\u{1F514}"
        case .lightbulb: return "\u{1F4A1}"
        case .chat: return "\u{1F4AC}"
        case .people: return "\u{1F465}"
        case .tools: return "\u{1F527}"
        case .egg: return "\u{2B2E}"
        case .circle: return "\u{25CF}"
        case .moon: return "\u{263E}"
        case .planet: return "\u{2644}"
        case .leaf: return "\u{1F343}"
        case .cloud: return "\u{2601}"
        case .paw: return "\u{1F43E}"
        case .cutlery: return "\u{1F374}"
        case .airplane: return "\u{2708}"
        case .music: return "\u{266A}"
        case .video: return "\u{1F3AC}"
        case .code: return "</>"
        case .skull: return "\u{1F480}"
        }
    }

    /// What leads a row: a tab's favicon (a globe until it loads), or a mark for folders and splits.
    private enum RowIcon {
        case favicon(String?)
        case text(String)
        /// A folder's glyph: open or closed, its symbol and fixed colour, and three dots while it
        /// lists tabs from inside it closed.
        case folder(open: Bool, look: FolderIconLook, style: FolderIconStyle?, peeking: Bool, plugin: LiveFolderData? = nil)
        /// A live folder plugin's mark in the glyph colour, in place of a tab's favicon (the Mac's showPluginMark).
        case plugin(LiveFolderData)
        /// A New Tab's Cra mark in the icon colour (the Mac's HomeRowMark).
        case homeMark
    }

    /// A plugin's icon (LiveFolderPluginIcons) in `style`'s colour, the glyph colour without one: nil
    /// when the plugin has none to draw.
    private func pluginMark(_ live: LiveFolderData, style: FolderIconStyle?, size: Double) -> FrameworkElement? {
        let light = style == .white || (style == nil && palette.isDark)
        guard let source = LiveFolderPluginIcons.source(for: live, light: light) else { return nil }
        let image = UI.image(source, size: size)
        image.opacity = style != nil ? 1 : palette.isDark ? 0.6 : 0.5
        image.horizontalAlignment = .center
        image.verticalAlignment = .center
        image.isHitTestVisible = false
        return image
    }

    private func rowIcon(_ icon: RowIcon) -> FrameworkElement {
        switch icon {
        case .text(let mark):
            return UI.text(mark, color: palette.secondaryText, trimmed: false)
        case .plugin(let live):
            if let mark = pluginMark(live, style: nil, size: 16) { return mark }
            return rowIcon(.favicon(nil))
        case .homeMark:
            // The icon colour: the secondary text's white at 0.6 on a dark theme, black at 0.5 on a light one.
            let mark = HomeMarkGlyph.small(size: 16, ink: palette.isDark ? .white : .black, alpha: palette.isDark ? 0.6 : 0.5)
            mark.verticalAlignment = .center
            return mark
        case .folder(let open, let look, let style, let peeking, let plugin):
            let ink: Brush = switch style {
            case .white?: UI.brush(255, 255, 255)
            case .black?: UI.brush(0, 0, 0)
            case nil: palette.secondaryText
            }
            let cell = Grid()
            cell.width = 16
            cell.height = 16
            // More folder icons' Replace Folder: the icon alone in the glyph's place (FolderIconLook).
            if look.replacesFolder, let pick = look.pick {
                cell.children.append(Self.folderPickMark(pick, size: 14, color: ink))
                return cell
            }
            let glyph = FontIcon()
            glyph.glyph = open ? "\u{E838}" : "\u{E8B7}"  // FolderOpen, Folder
            glyph.fontSize = 15
            glyph.foreground = ink
            cell.children.append(glyph)
            // A live folder: its plugin's icon on the folder's front (the Mac's FolderEmblem, .template).
            if let plugin, let mark = pluginMark(plugin, style: style, size: 8) {
                mark.margin = Thickness(left: 0, top: 3, right: 0, bottom: 0)
                cell.children.append(mark)
            } else if let pick = look.pick {
                let mark = Self.folderPickMark(pick, size: 7, color: ink)
                mark.margin = Thickness(left: 0, top: 3, right: 0, bottom: 0)
                cell.children.append(mark)
            } else if peeking {
                let dots = UI.text("•••", size: 5, color: ink, trimmed: false)
                dots.horizontalAlignment = .center
                dots.verticalAlignment = .center
                dots.margin = Thickness(left: 0, top: 3, right: 0, bottom: 0)
                cell.children.append(dots)
            }
            return cell
        case .favicon(let key):
            if let bitmap = favicons.bitmap(forKey: key, onDark: palette.isDark) { return UI.image(bitmap, size: 16) }
            // FaviconView's fallback: a globe in the tertiary text colour.
            let globe = FontIcon()
            globe.glyph = WinGlyph.code("globe")
            globe.fontSize = 13
            globe.width = 16
            globe.foreground = palette.secondaryText
            return globe
        }
    }

    @discardableResult
    private func appendRow(icon: RowIcon, title: String, subtitle: String? = nil, depth: Int, selected: Bool, ring: Bool = false,
                           unread: Bool, closable: UUID?, fade: Double = 1, sound: (UUID, TabSound)? = nil, peek: RowIcon? = nil, menu: MenuFlyout?, renames: UUID? = nil,
                           homeIcon: (id: UUID, key: String?)? = nil,
                           header: (semibold: Bool, chevron: TabGroupCards.Header.Chevron?, color: Brush?)? = nil,
                           restFill: Brush? = nil, look: SidebarRowPicks.Look? = nil, _ action: @escaping @MainActor () -> Void) -> Grid {
        let row = Grid()
        row.columnDefinitions.append(UI.column(UI.star))
        row.columnDefinitions.append(UI.column(UI.auto))
        row.margin = Thickness(left: Double(depth - rowDepthBase) * 16, top: 0, right: 0, bottom: 0)

        let label = StackPanel()
        label.orientation = .horizontal
        label.spacing = 8
        var lead = rowIcon(icon)
        lead.verticalAlignment = .center
        // A pinned tab away from its page: its own icon and its pinned page's, swapped on hover.
        var hoverIcons: (own: FrameworkElement, home: FrameworkElement, region: Border)?
        if let home = homeIcon {
            let cell = Grid()
            let homeLead = rowIcon(.favicon(home.key))
            homeLead.verticalAlignment = .center
            cell.children.append(lead)
            cell.children.append(homeLead)
            cell.verticalAlignment = .center
            // Arc's icon region: 36 DIPs from the pill's start, its full height (the row button's
            // padding, taken back by the margin so nothing moves). It takes the pointer all over.
            let (before, after) = (8.0, PinnedIconHoverRow.regionWidth - 8 - 16)
            let region = Border()
            region.child = cell
            region.padding = Thickness(left: before, top: 5, right: after, bottom: 5)
            region.margin = Thickness(left: -before, top: -5, right: -after, bottom: -5)
            region.background = UI.brush(0, 0, 0, alpha: 0)
            hoverIcons = (lead, homeLead, region)
            lead = region
        }
        label.children.append(lead)
        var slashMark: TextBlock?
        // The press starts on the icon (it reaches the icon before the row's button takes it).
        if let id = homeIcon?.id {
            lead.pointerPressed.addHandler { [weak self] _, _ in self?.iconPress = (id, GetTickCount64()) }
            // Arc's slash after the icon of a pinned tab away from its page (SidebarSlashView):
            // 4 DIPs after the icon, the name 5 DIPs on.
            // The projection has no Shapes.Line: a slash in the name's font stands in for the stroke.
            let slash = UI.text("/", size: 14, color: palette.secondaryText, trimmed: false)
            slash.fontWeight = UWP.FontWeight(weight: 600)
            slash.isHitTestVisible = false
            slash.verticalAlignment = .center
            slash.margin = Thickness(left: -4, top: 0, right: -3, bottom: 0)
            label.children.append(slash)
            slashMark = slash
        }
        if let id = renames, renaming.itemID == id {
            // Rename…: the row's name is a field until Return, Escape or a click elsewhere.
            let own = store.item(id)?.title
            let field = renameField(own ?? title) { [weak self] text in
                self?.store.rename(id, to: text)
            } isCurrent: { [weak self] in self?.renaming.itemID == id } end: { [weak self] in self?.renaming.itemID = nil }
            let editing = Grid()
            editing.columnDefinitions.append(UI.column(UI.auto))
            editing.columnDefinitions.append(UI.column(UI.star))
            editing.columnSpacing = 6
            label.children.clear()
            editing.children.append(lead)
            editing.children.append(field)
            try? Grid.setColumn(field, 1)
            // The row's pill stays behind the field (a Border rounds its fill; a Grid doesn't).
            let pill = Border()
            pill.padding = Thickness(left: 8, top: 2, right: 4, bottom: 2)
            pill.cornerRadius = CornerRadius(topLeft: 6, topRight: 6, bottomRight: 6, bottomLeft: 6)
            if selected { pill.background = palette.selected }
            pill.child = editing
            row.children.append(pill)
            try? Grid.setColumnSpan(pill, 2)
            rowsHost.children.append(row)
            return row
        }
        // Arc 1.171's speaker between the favicon and the title; a click mutes or unmutes the tab.
        if let sound {
            let (id, speaker) = sound
            let glyph = FontIcon()
            glyph.glyph = WinGlyph.code(speaker.symbol)
            glyph.fontSize = 12
            glyph.foreground = palette.secondaryText
            let button = UI.button(glyph, padding: Thickness(left: 2, top: 0, right: 2, bottom: 0)) { [weak self] in
                self?.actions?.toggleMute(id)
            }
            button.verticalAlignment = .center
            try? AutomationProperties.setName(button, speaker.help)
            ArcTip.set(button, speaker.help)
            label.children.append(button)
        }
        // Settings ▸ Tabs ▸ Tab size (TabSize): the row's height, its title's size and its fill's corner.
        let size = store.settings.tabSize
        // A second line only where both fit inside the fill, as the Mac's (TabSize.fitsSubtitle, #1174): Segoe's
        // line is about 4/3 of its size.
        let subtitle = subtitle.flatMap { line in
            TabSize.fitsSubtitle(rowHeight: size.rowHeight, titleLine: TabSize.segoeLine(size.textSize),
                                 subtitleLine: TabSize.segoeLine(11)) ? line : nil
        }
        let name = UI.text(title.isEmpty ? "New Tab" : title, size: Double(size.textSize), color: header?.color ?? palette.text)
        if unread || header?.semibold == true { name.fontWeight = UWP.FontWeight(weight: 600) }
        if subtitle != nil || hoverIcons != nil {
            let lines = StackPanel()
            lines.orientation = .vertical
            lines.verticalAlignment = .center
            lines.children.append(name)
            let line = UI.text(subtitle ?? "", size: 11, color: palette.secondaryText)
            lines.children.append(line)
            label.children.append(lines)
            if let icons = hoverIcons, let slashMark {
                kept.append(PinnedIconHoverRow(region: icons.region, ownIcon: icons.own, homeIcon: icons.home, slash: slashMark,
                                               lines: lines, line: line, resting: subtitle, selected: selected,
                                               fill: palette.selected, row: row))
            }
        } else {
            label.children.append(name)
        }
        // Dia's chevron right after a group's name on cards: ⌄ open, › closed.
        if let chevron = header?.chevron {
            let mark = FontIcon()
            mark.glyph = chevron == .open ? "\u{E70D}" : "\u{E76C}"  // ChevronDown, ChevronRight
            mark.fontSize = 9
            mark.foreground = header?.color ?? palette.secondaryText
            mark.verticalAlignment = .center
            mark.margin = Thickness(left: -3, top: 1, right: 0, bottom: 0)
            label.children.append(mark)
        }

        // A tab without a live page, faded (UnloadedTabFade): its icon and its name.
        if fade < 1 { label.opacity = fade }
        // The Peek's badge sits at the end of the row's own pill (Arc's modalIcon).
        var content: FrameworkElement = label
        if let peek {
            let inside = Grid()
            inside.columnDefinitions.append(UI.column(UI.star))
            inside.columnDefinitions.append(UI.column(UI.auto))
            inside.children.append(label)
            let badge = rowIcon(peek)
            badge.verticalAlignment = .center
            badge.margin = Thickness(left: 6, top: 0, right: 0, bottom: 0)
            try? AutomationProperties.setName(badge, "Peek")
            inside.children.append(badge)
            try? Grid.setColumn(badge, 1)
            content = inside
        }
        // Picked with Ctrl- or Shift-click, a row that isn't the open tab takes Arc's pick fill, the same under the pointer.
        let look = look ?? (selected ? .open : .plain)
        let pickFill = SidebarRowPicks.fill(dark: palette.isDark)
        let shade: UInt8 = pickFill.white ? 255 : 0
        let pickedFill = UI.brush(shade, shade, shade, alpha: UI.byte(pickFill.alpha))
        let rowFill: Brush? = look == .picked ? pickedFill : (restFill ?? (look == .open ? palette.selected : nil))
        let pick = UI.button(content, fill: rowFill) { [weak self] in
            guard let self else { return }
            let clicks: Int
            if let id = renames {
                clicks = self.mouseClickCount(.item(id))
                if clicks == 2, Self.clickModifiers == 0, !self.wentHomeJustNow(id) {
                    self.beginRename(item: id)
                    return
                }
            } else {
                self.clickTracker.cancel()
                clicks = 1
            }
            self.rowClickCount = clicks
            action()
            self.rowClickCount = 1
        }
        if look == .picked {
            for key in ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed"] { _ = pick.resources.insert(key, pickedFill) }
        }
        pick.horizontalAlignment = .stretch
        pick.horizontalContentAlignment = peek == nil ? .left : .stretch
        // Arc's fill sits 2 DIPs in from the row's top and bottom (TabSize.fillInset): 36 on a 40 row, 1 under the next.
        row.height = Double(size.rowHeight)
        pick.height = Double(size.rowHeight - 2 * TabSize.fillInset)
        pick.verticalAlignment = .center
        // Two lines take the whole fill: the button's own 5 DIPs above and below cut the address line off.
        let padY = Double(TabSize.fillVerticalPadding(twoLines: subtitle != nil))
        pick.padding = Thickness(left: pick.padding.left, top: padY, right: pick.padding.right, bottom: padY)
        let fillCorner = Double(size.tabFillCorner)
        pick.cornerRadius = CornerRadius(topLeft: fillCorner, topRight: fillCorner, bottomRight: fillCorner, bottomLeft: fillCorner)
        if let menu { pick.contextFlyout = menu }
        row.children.append(pick)
        try? Grid.setColumn(pick, 0)

        // Arc's trailing end (TabRowTrailing, #243): at rest the name runs to 21 DIPs from the
        // pill's end and an unread tab shows a dot where the close button goes; on hover the
        // close button shows inside the pill, 6 DIPs from its end, and the name stops 15 before it.
        if let id = closable {
            let rest = Double(TabRowTrailing.tail(controls: []))
            let hover = Double(TabRowTrailing.tail(controls: [TabRowTrailing.Control(width: CGFloat(Self.closeSize))]))
            let padding = pick.padding
            let pad: @MainActor (Button?, Double) -> Void = { button, tail in
                button?.padding = Thickness(left: padding.left, top: padding.top, right: tail, bottom: padding.bottom)
            }
            pad(pick, rest)
            let tab = store.item(id)?.tab
            let pinned = store.isPinned(id)
            let kind = SidebarClose.tab(pinned: pinned, current: selected, navigatedAway: pinned && tab.map { $0.url != $0.savedURL } == true,
                                        peeked: false)
            let glyph = FontIcon()
            glyph.glyph = WinGlyph.code(kind.minus ? "minus" : "xmark")
            glyph.fontSize = 11
            glyph.foreground = palette.secondaryText
            let close = UI.button(glyph, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
                guard let self else { return }
                if kind.action == .archive, pinned {
                    self.store.archiveTab(id, reason: .manual)
                } else {
                    self.actions?.closeTab(id)
                }
                // It acts on its own row, picked or not; Ctrl+W takes every pick.
                self.picks.remove(id)
            }
            close.width = Self.closeSize
            close.height = Self.closeSize
            close.horizontalAlignment = .right
            close.verticalAlignment = .center
            close.margin = Thickness(left: 0, top: 0, right: Double(TabRowTrailing.endInset), bottom: 0)
            close.visibility = .collapsed
            let help = kind.help.replacingOccurrences(of: "⌘W", with: "Ctrl+W")
            try? AutomationProperties.setName(close, help)
            ArcTip.set(close, help)
            row.children.append(close)
            try? Grid.setColumn(close, 0)
            var dot: WinUI.Ellipse?
            if unread, !selected {
                let d = WinUI.Ellipse()  // not GDI's Ellipse
                d.width = Self.unreadDotSize
                d.height = Self.unreadDotSize
                d.fill = palette.secondaryText
                d.isHitTestVisible = false
                d.horizontalAlignment = .right
                d.verticalAlignment = .center
                d.margin = Thickness(left: 0, top: 0, right: Double(TabRowTrailing.endInset) + (Self.closeSize - Self.unreadDotSize) / 2, bottom: 0)
                row.children.append(d)
                try? Grid.setColumn(d, 0)
                kept.append(d)
                dot = d
            }
            // Weak in the row's own handlers (a strong capture would keep the row alive through
            // its children); `kept` holds them until the next build.
            kept += [close, glyph, pick]
            row.pointerEntered.addHandler { [weak close, weak pick, weak dot] _, _ in
                close?.visibility = .visible
                dot?.visibility = .collapsed
                pad(pick, hover)
            }
            row.pointerExited.addHandler { [weak close, weak pick, weak dot] _, _ in
                close?.visibility = .collapsed
                dot?.visibility = .visible
                pad(pick, rest)
            }
        }
        if !store.settings.tabHoverCard, let id = renames, let item = store.item(id),
           let tab = item.tab, tab.liveItemURL == nil, !title.isEmpty {
            // Choose the hint tab when its tip actually appears. A page title
            // ending in parentheses is content, never a keyboard shortcut.
            ArcTip.set(pick, title, placement: .cursor, tabHint: { [weak self] in
                guard let self, let item = self.store.item(id) else { return false }
                let hint = TabTooltip.renameHint(for: id, renamed: item.title != nil, windowHintItem: self.renameHintItem)
                self.renameHintItem = hint.hintItem
                return hint.shows
            })
        }
        if store.settings.responsiveTabTitles, let id = renames, let item = store.item(id),
           item.title == nil, !item.isEmptyTab, let tab = item.tab, tab.liveItemURL == nil {
            let reserved = 24.0 + (homeIcon == nil ? 0 : 10) + (peek == nil ? 0 : 22)
            let board = unread ? boldTitles : regularTitles
            board.bind(id, title: title, page: tab.url, name: name, button: pick, reserved: reserved)
        }
        if ring { addDeveloperRing(to: row) }
        rowsHost.children.append(row)
        return row
    }

    /// Arc's ring round a Developer Mode site's open tab (CraCore's DeveloperTabRing): yellow
    /// under black dashes at 80 %, the dashes cut to the row's size.
    /// A tab container's colour bar (#1535, the Mac's TabRowView containerBar): 3 DIPs wide at the row's leading edge,
    /// 3 in, half the row's height, taking no clicks.
    private func addContainerBar(_ hex: String, to row: Grid) {
        let bar = Border()
        bar.width = 3
        bar.cornerRadius = CornerRadius(topLeft: 1.5, topRight: 1.5, bottomRight: 1.5, bottomLeft: 1.5)
        bar.background = UI.brush(hex)
        bar.horizontalAlignment = .left
        bar.verticalAlignment = .center
        bar.margin = Thickness(left: 3, top: 0, right: 0, bottom: 0)
        bar.isHitTestVisible = false
        // Half a one-line row (16 DIPs of icon and 5 of padding above and below); a row with a subtitle keeps it at that.
        bar.height = 13
        row.children.append(bar)
        try? Grid.setColumnSpan(bar, 2)
    }

    private func addDeveloperRing(to row: Grid) {
        let yellow = WinUI.Rectangle(), dashes = WinUI.Rectangle()  // not GDI's Rectangle
        yellow.stroke = UI.brush(255, 204, 0)
        dashes.stroke = UI.brush(0, 0, 0, alpha: UI.byte(DeveloperTabRing.dashAlpha))
        kept += [yellow, dashes]
        for ring in [yellow, dashes] {
            ring.strokeThickness = DeveloperTabRing.lineWidth
            ring.isHitTestVisible = false
            row.children.append(ring)
            try? Grid.setColumnSpan(ring, 2)
        }
        dashes.sizeChanged.addHandler { [weak yellow, weak dashes] _, _ in
            guard let yellow, let dashes else { return }
            // The stroke sits inside the shape, so its middle runs 1 DIP in, as the Mac's path does.
            let w = dashes.actualWidth - DeveloperTabRing.lineWidth, h = dashes.actualHeight - DeveloperTabRing.lineWidth
            let r = DeveloperTabRing.cornerRadius(width: w, height: h)
            for ring in [yellow, dashes] {
                ring.radiusX = r
                ring.radiusY = r
            }
            // XAML counts dashes in stroke widths.
            let d = DeveloperTabRing.dash(width: w, height: h) / DeveloperTabRing.lineWidth
            let pattern = DoubleCollection()
            pattern.append(d)
            pattern.append(d)
            dashes.strokeDashArray = pattern
        }
    }

    /// CraCore rechecks the active tabs and their ages when the owner answers. Dismissing or ignoring
    /// the card never archives a tab. Clean Up Once uses the normal undoable archive batch.
    private func addOldTabsCard(_ card: OldTabsCard.Card) {
        let content = StackPanel()
        content.spacing = 6
        content.padding = Thickness(left: 10, top: 8, right: 10, bottom: 10)
        content.background = palette.tile
        let title = UI.text(card.title, size: 12, color: palette.text, trimmed: false)
        title.textWrapping = .wrap
        let detail = UI.text(OldTabsCard.Card.message, size: 11, color: palette.secondaryText, trimmed: false)
        detail.textWrapping = .wrap
        content.children.append(title)
        content.children.append(detail)
        let menu = MenuFlyout()
        func choice(_ text: String, _ answer: OldTabsCard.Answer) {
            menu.items.append(UI.menuItem(text) { [weak self] in
                guard let self, self.store.oldTabsCard(window: self.windowID)?.spaceID == card.spaceID else { return }
                self.store.answerOldTabsCard(answer, space: card.spaceID)
            })
        }
        choice(L10n.tr("Clean Up Once"), .cleanUpOnce)
        choice(L10n.tr("Clean Up Daily"), .cleanUpDaily)
        if card.offersDontAskAgain { choice(L10n.tr("Don’t Ask Again"), .dontAskAgain) }
        let clean = Button()
        clean.content = UI.text(L10n.tr("Clean Up") + "  ⌄", color: palette.text)
        clean.flyout = menu
        clean.horizontalAlignment = .stretch
        kept.append(menu)
        kept.append(clean)
        content.children.append(clean)
        let later = UI.button(L10n.tr("Not Now"), color: palette.secondaryText) { [weak self] in
            self?.store.answerOldTabsCard(.notNow, space: card.spaceID)
        }
        later.horizontalAlignment = .stretch
        content.children.append(later)
        list.children.append(content)
    }

    /// The line between the pinned tabs and Today.
    private func addDivider() {
        let line = Border()
        line.height = 1
        line.background = palette.tile
        line.margin = Thickness(left: 4, top: 6, right: 4, bottom: 6)
        list.children.append(line)
        divider = line
    }

    private func addNewTabRow(_ space: Space) {
        let row = Grid()
        row.columnDefinitions.append(UI.column(UI.star))
        row.columnDefinitions.append(UI.column(UI.auto))
        let add = UI.button(UI.text("+  New Tab", color: palette.secondaryText)) { [weak self] in self?.actions?.beginNewTab() }
        add.horizontalAlignment = .stretch
        add.horizontalContentAlignment = .left
        row.children.append(add)
        try? Grid.setColumn(add, 0)
        if !store.children(of: space.todayContainerID).isEmpty {
            // Arc's "Clear": every Today tab goes to the archive.
            let clear = UI.button(L10n.tr("Clear"), color: palette.secondaryText) { [weak self] in self.map { $0.store.clearToday(playing: $0.audibleTabIDs) } }
            row.children.append(clear)
            try? Grid.setColumn(clear, 1)
        }
        keyRingRows.append(.newTab)
        addKeyRing(.newTab, to: row, element: row)
        list.children.append(row)
    }

    private func select(_ id: UUID) {
        picks.clear(anchor: id)
        store.selectTab(id, window: windowID)
    }

    private static var clickModifiers: Int {
        (GetKeyState(0x11) < 0 ? 1 : 0) | (GetKeyState(0x10) < 0 ? 2 : 0) | (GetKeyState(0x12) < 0 ? 4 : 0)
    }

    /// WinUI's double-tap recognizer belongs to the old Button, which the first click may
    /// replace. Count physical presses against the item instead; keyboard/Invoke has no pair.
    private func mouseClickCount(_ target: SidebarClick.Target) -> Int {
        let primary: Int32 = GetSystemMetrics(23) != 0 ? 0x02 : 0x01  // SM_SWAPBUTTON
        var point = POINT()
        guard GetAsyncKeyState(primary) < 0, GetCursorPos(&point) else {
            clickTracker.cancel()
            return 1
        }
        return clickTracker.press(target, at: Double(GetTickCount64()) / 1000, x: Double(point.x), y: Double(point.y),
                                  modifiers: Self.clickModifiers, interval: Double(GetDoubleClickTime()) / 1000,
                                  distanceX: Double(GetSystemMetrics(36)) / 2, distanceY: Double(GetSystemMetrics(37)) / 2)
    }

    /// A press on a tab row. With Ctrl or Shift it picks the tab (off a pinned tab's way-home icon, whose Ctrl-click moves
    /// the page out). On one of several picks it waits for the release, as opening the tab drops the picks a drag would
    /// take along (SidebarRowPress.selectsOnPress).
    private func pressTab(_ id: UUID, awayFromHome: Bool) {
        let onIcon = iconPress.map { $0.id == id && GetTickCount64() &- $0.at < 2000 } ?? false
        if !onIcon, pickPressed(id) { return }
        if picks.group(for: id).count > 1 {
            dragPressed(.item(id), .waits { [weak self] in self?.clickTab(id, awayFromHome: awayFromHome) })
        } else {
            dragPressed(.item(id))
            clickTab(id, awayFromHome: awayFromHome)
        }
    }

    /// Ctrl or Shift is held: the press picks row `id` (SidebarRowPicks). A drag that starts here puts the picks back first.
    private func pickPressed(_ id: UUID) -> Bool {
        guard let range = SidebarRowPicks.picks(command: Self.clickModifiers & 1 != 0, shift: Self.clickModifiers & 2 != 0) else { return false }
        let before = picks.state
        dragPressed(.item(id), .acted { [weak self] in self?.picks.restore(before) })
        picks.pick(id, range: range)
        return true
    }

    /// A click on a tab row (on its release): on the favicon of a pinned tab away from its page
    /// it goes back there, with Ctrl the page moves out to a new Today tab first (the Mac's ⌘);
    /// anywhere else it selects the tab (PinnedIconClick, SidebarRowViews' click).
    private func clickTab(_ id: UUID, awayFromHome: Bool) {
        let now = GetTickCount64()
        let onIcon = iconPress.map { $0.id == id && now &- $0.at < 2000 } ?? false
        iconPress = nil
        let last = lastTabClick.flatMap { $0.id == id && now &- $0.at <= UInt64(GetDoubleClickTime()) ? $0 : nil }
        let action = PinnedIconClick.action(clickCount: rowClickCount, onIcon: onIcon, navigatedAway: awayFromHome,
                                            command: GetKeyState(0x11) < 0, previousWentBack: last?.wentBack ?? false)
        lastTabClick = (id, now, action.wentBack || (action == .nothing))
        switch action {
        case .separateFromPinnedTab:
            actions?.separatePinnedTab(id)
        case .backToPinnedPage:
            actions?.resetPinnedTab(id)
            select(id)
        case .nothing:
            break
        case .row:
            if store.openPinnedTabInToday(id, modified: onIcon || Self.clickModifiers != 0, window: windowID) {
                picks.clear()
            } else {
                select(id)
            }
        }
    }

    /// This row's last click went back home from its icon, within a double-click.
    private func wentHomeJustNow(_ id: UUID) -> Bool {
        guard let last = lastTabClick, last.id == id, last.wentBack else { return false }
        return GetTickCount64() &- last.at <= 2 * UInt64(GetDoubleClickTime())
    }

    // MARK: Menus

    /// The menu on a row that is one of several picks (#356, #1972): Arc's rows for all of them (PickedTabsMenu, the Mac's
    /// SidebarMenus.picked); nil on any other row.
    private func appendNewHeader(_ ids: [UUID], to menu: MenuFlyout) {
        guard store.tabsForNewHeader(ids) != nil else { return }
        let label = L10n.plural("New Header with %lld Items", one: "New Header with %lld Item", ids.count)
        menu.items.append(UI.menuItem(label) { [weak self] in self?.actions?.nameTodayHeader(ids) })
    }

    private func pickedMenu(on clicked: UUID) -> MenuFlyout? {
        guard picks.showsPickedMenu(on: clicked) else { return nil }
        let ids = picks.group(for: clicked)
        let folders = ids.filter { store.item($0)?.isFolder == true }
        let tabs = ids.compactMap { id in store.item(id)?.tab.map { (id: id, tab: $0) } }
        let shown = PickedTabsMenu.Picks(count: ids.count, anyEasel: tabs.contains { Easel.id(fromURL: $0.tab.url) != nil },
                                         clickedInToday: !store.isPinned(clicked),
                                         allMuted: !tabs.isEmpty && tabs.allSatisfy { $0.tab.muted },
                                         // Windows can't hear every player (AudibleProbe), so Mute is always offered, as on one tab.
                                         anySound: !tabs.isEmpty,
                                         anyInSplit: ids.contains { store.splitContaining($0) != nil },
                                         paneLimit: store.splitPaneLimit, cards: store.settings.folderCards, anyFolder: !folders.isEmpty)
        let menu = MenuFlyout()
        appendNewHeader(ids, to: menu)
        for section in PickedTabsMenu.shown(for: shown) {
            if !menu.items.isEmpty { menu.items.append(MenuFlyoutSeparator()) }
            for row in section {
                if row == "moveTo" {
                    if let move = movePickedMenu(ids) { menu.items.append(move) }
                    continue
                }
                let entry = UI.menuItem(PickedTabsMenu.title(row, for: shown)) { [weak self] in
                    self?.runPicked(row, ids: ids, allMuted: shown.allMuted)
                }
                entry.isEnabled = PickedTabsMenu.isEnabled(row, for: shown)
                    && !(row == "newFolder" && shown.cards && store.newGroupPlace(with: ids) == nil)
                    && !(row == "share" && sharedPicks(ids).linkCount == 0)
                menu.items.append(entry)
            }
        }
        return menu
    }

    /// The picks as one link carries them (Share N Items…), a picked folder as a folder of its own.
    private func sharedPicks(_ ids: [UUID]) -> FolderShareLink.Folder {
        FolderShareLink.picked(ids.compactMap { store.item($0) }) { store.children(of: $0) }
    }

    private func runPicked(_ row: String, ids: [UUID], allMuted: Bool) {
        switch row {
        case "share":
            guard let link = FolderShareLink.url(for: sharedPicks(ids)) else { return }
            actions?.copyShareLink(link, kind: "Folder", toast: ShareLinkPrompt.toast(kind: "Folder"))
        case "copyLinks":
            // A picked folder's tabs too, each link without trackers, one per line (#322).
            let urls = ids.flatMap { id in
                store.item(id)?.isFolder == true ? store.tabs(under: id).compactMap { $0.tab?.url } : [store.item(id)?.tab?.url].compactMap { $0 }
            }
            guard !urls.isEmpty, WinShell.copy(CleanURL.links(urls)) else { return }
            actions?.showToast(L10n.tr("Copied item links"), action: nil)
        case "mute":
            for id in ids where store.item(id)?.tab?.muted == allMuted { actions?.toggleMute(id) }
        case "openInSplitView":
            guard let split = store.createSplit(with: ids) else { return }
            picks.clear()
            store.selectTab(store.paneID(for: ids[0], in: split) ?? ids[0], window: windowID)
        case "duplicate":
            for id in ids { _ = store.duplicateTab(id, window: windowID) }
        case "newFolder":
            var made: UUID?
            if store.settings.folderCards {
                made = store.newGroup(with: ids)
            } else {
                store.withPinningWindow(windowID) { made = store.createFolder(with: ids).id }
            }
            if let made { beginRename(item: made) }
        case "archive":
            // Every pick, pinned ones too, without asking; the open tab last. A folder goes as Delete Folder does.
            let open = store.selectedTabID(window: windowID)
            for id in ids where store.item(id)?.isFolder == true { store.deleteFolder(id) }
            let tabs = ids.filter { store.item($0)?.isTab == true }
            for id in tabs.filter({ $0 != open }) + tabs.filter({ $0 == open }) {
                if store.isPinned(id) { store.archiveTab(id, reason: .manual) } else { actions?.closeTab(id) }
            }
            picks.clear()
        default:
            break  // Change Icon… and Archive Tabs Below are dimmed.
        }
    }

    /// Move to ▸ for picked rows: every space, their own ticked, then New Space…, which takes them along. None from a
    /// private window.
    private func movePickedMenu(_ ids: [UUID]) -> MenuFlyoutSubItem? {
        guard let first = ids.first, !store.isIncognito(item: first) else { return nil }
        let move = MenuFlyoutSubItem()
        move.text = "Move to"
        let own = store.spaceID(ofItem: first)
        let go: @MainActor (UUID) -> Void = { [weak self] space in
            guard let self else { return }
            self.actions?.confirmMove(ids, toSpace: space) { [weak self] in
                guard let self else { return }
                for id in ids { self.store.moveTab(id, toSpace: space, window: self.windowID) }
                self.picks.clear()
            }
        }
        for space in store.orderedSpaces where !store.isIncognito(space: space.id) {
            let entry = ToggleMenuFlyoutItem()
            entry.text = "\(space.emoji) \(space.title)"
            entry.isChecked = space.id == own
            entry.click.addHandler { _, _ in if space.id != own { go(space.id) } }
            move.items.append(entry)
        }
        move.items.append(MenuFlyoutSeparator())
        move.items.append(UI.menuItem(L10n.tr("New Space…")) { [weak self] in self?.beginSpaceCreation { made in go(made) } })
        return move
    }

    private func tabMenu(_ item: SidebarItem) -> MenuFlyout {
        let id = item.id
        let menu = MenuFlyout()
        let favorite = store.isFavorite(id), pinned = store.isPinned(id)
        appendNewHeader([id], to: menu)
        if store.settings.tabColors, !favorite { appendColorMenu(to: menu, item) }
        // Arc's ✓Show Unread Badge on a Gmail, X, WhatsApp or Messenger favorite, kept per host (FavoriteBadge).
        if favorite, let url = item.tab?.url, FavoriteBadge.app(for: url) != nil, let host = FavoriteBadge.host(of: url) {
            let entry = ToggleMenuFlyoutItem()
            entry.text = "Show Unread Badge"
            entry.isChecked = store.settings.showsFavoriteBadge(host: host)
            entry.click.addHandler { [weak self] _, _ in self?.store.settings.toggleFavoriteBadge(host: host) }
            menu.items.append(entry)
            menu.items.append(MenuFlyoutSeparator())
        }
        if favorite, let url = item.tab?.url, CalendarPreview.isCalendar(url) {
            menu.items.append(liveCalendarMenu(url: url, profilePath: store.profilePath(item: id)))
            menu.items.append(MenuFlyoutSeparator())
        }
        if favorite {
            menu.items.append(UI.menuItem(L10n.tr("Remove from Favorites"), action: "favoriteTab") { [weak self] in self?.store.removeFromFavorites(id) })
        } else if BlankWindowChrome.sidebar(blank: store.isBlank(space: store.spaceID(ofItem: id))).pinned {
            // A Blank Window's tabs have no favorites or pinned section to go to (Arc).
            menu.items.append(UI.menuItem(L10n.tr("Add to Favorites"), action: "favoriteTab") { [weak self] in self?.store.addToFavorites(id) })
            menu.items.append(UI.menuItem(pinned ? "Unpin" : "Pin", action: "pinTab") { [weak self] in self?.store.togglePinned(id) })
        }
        if item.isTab {
            // A favorite's tile has no name to edit in place: Arc's Rename Tab… dialog (TabRenameDialog, #1372).
            if TabRenameDialog.asks(isFavorite: favorite) {
                menu.items.append(UI.menuItem(L10n.tr("Rename…"), action: "renameTab") { [weak self] in self?.actions?.renameFavorite(id) })
            } else {
                menu.items.append(UI.menuItem(L10n.tr("Rename…"), action: "renameTab") { [weak self] in self?.beginRename(item: id) })
            }
            // Change Icon… (Arc's Emoji | Icon picker, #640), and Use Site Icon while it has one.
            menu.items.append(UI.menuItem(L10n.tr("Change Icon…")) { [weak self] in self?.showTabIconPicker(id) })
            if let custom = item.tab?.customIconKey {
                menu.items.append(UI.menuItem(L10n.tr("Use Site Icon")) { [weak self] in
                    self?.store.setCustomIcon(nil, for: id)
                    self?.favicons.removeCustomIcon(custom)
                })
            }
            if favorite { menu.items.append(tileColorMenu(item)) }
            // Arc: "Add Split View" on the open tab, "Open in Split View" on another in its space.
            if store.isSelected(id, window: windowID) {
                menu.items.append(UI.menuItem(L10n.tr("Add Split View"), action: "addSplitView") { [weak self] in self?.actions?.addSplitView() })
            } else if store.selectedTabID(window: windowID) != nil, store.spaceID(ofItem: id) == store.focusedSpaceID(window: windowID) {
                menu.items.append(UI.menuItem(L10n.tr("Open in Split View")) { [weak self] in self?.actions?.openInSplitView(id) })
            }
            menu.items.append(UI.menuItem(L10n.tr("Duplicate"), action: "duplicateTab") { [weak self] in _ = self?.store.duplicateTab(id) })
            // Always offered: the Mac dims it on a quiet tab, but Windows can't hear players in
            // other sites' frames or Web Audio (AudibleProbe), so a quiet-looking tab may play.
            menu.items.append(UI.menuItem(TabSound.menuTitle(muted: item.tab?.muted ?? false), action: "muteTab") { [weak self] in
                self?.actions?.toggleMute(id)
            })
            // Not in Arc (Zen's Unload Tab): dimmed while the tab has no live page (TabUnload).
            let unload = UI.menuItem(L10n.tr("Unload Tab"), action: "unloadTab") { [weak self] in self?.actions?.unloadTab(id) }
            unload.isEnabled = TabUnload.isEnabled(awake: LoadedPages.shared.isAwakeNow(id))
            menu.items.append(unload)
            // A pinned tab away from its pinned page (the Mac's tab menu).
            if pinned, let tab = item.tab, tab.url != tab.savedURL {
                menu.items.append(MenuFlyoutSeparator())
                menu.items.append(UI.menuItem(L10n.tr("Back to Pinned URL")) { [weak self] in self?.actions?.resetPinnedTab(id) })
            }
            // Arc's Edit Pinned Page ▸ (SidebarMenus.pinnedURLItems): not on a live folder's rows.
            if pinned, let tab = item.tab, tab.liveItemURL == nil {
                let edit = MenuFlyoutSubItem()
                edit.text = "Edit Pinned Page"
                let replace = UI.menuItem(L10n.tr("Replace Pinned URL with Current")) { [weak self] in self?.store.setPinnedHomeToCurrent(id) }
                replace.isEnabled = tab.url != tab.savedURL
                edit.items.append(replace)
                edit.items.append(UI.menuItem(L10n.tr("Edit…")) { [weak self] in self?.actions?.editPinnedURL(id) })
                menu.items.append(edit)
            }
        }
        // An incognito window's tabs stay in it.
        let others = store.isIncognito(item: id) ? [] : store.orderedSpaces.filter {
            $0.id != store.spaceID(ofItem: id) && !store.isStandalone(space: $0.id)
        }
        if !others.isEmpty {
            let move = MenuFlyoutSubItem()
            move.text = "Move to Space"
            for space in others {
                move.items.append(UI.menuItem("\(space.emoji) \(space.title)") { [weak self] in self?.moveRow(id, to: space.id) })
            }
            menu.items.append(move)
        }
        if item.isTab, let containers = containerMenu([id]) { menu.items.append(containers) }
        menu.items.append(MenuFlyoutSeparator())
        menu.items.append(UI.menuItem(pinned ? "Close (Unload)" : "Close Tab", action: "closeTab") { [weak self] in self?.actions?.closeTab(id) })
        // Arc's Today tab menu: Archive Tabs Below, when there are tabs below it.
        if let parent = item.parentID, let rows = store.item(parent)?.children, rows.last != id,
           store.spaceID(ofItem: id).flatMap(store.space)?.todayContainerID == parent {
            menu.items.append(UI.menuItem(L10n.tr("Archive Tabs Below")) { [weak self] in self?.store.archiveTabsBelow(id) })
        }
        return menu
    }

    /// Move to Container ▸ (#1535, the Mac's SidebarMenus.containerItems; Firefox's and Ardia's tab containers, not
    /// Arc's): No Container, each container with its colour's dot, ✓ on the tab's, then New Container. The page loads
    /// again in the container's own cookies and storage (the window's refresh remakes a page in the wrong folder).
    /// Only in a space on Default (SpaceContainerRule, Discussion #1749).
    private func containerMenu(_ ids: [UUID]) -> MenuFlyoutSubItem? {
        guard ids.contains(where: { store.offersContainers(item: $0) }) else { return nil }
        let sub = MenuFlyoutSubItem()
        sub.text = L10n.tr("Move to Container")
        let own = ids.first.flatMap { store.container(ofItem: $0)?.id }
        let offered = store.containersForMenu
        sub.items.append(containerChoice("No Container", color: nil, on: own == nil) { [weak self] in
            self?.store.moveTabs(ids, to: nil, offered: offered)
        })
        if !offered.isEmpty { sub.items.append(MenuFlyoutSeparator()) }
        for c in offered {
            sub.items.append(containerChoice(c.name, color: c.color, on: c.id == own) { [weak self] in
                self?.store.moveTabs(ids, to: c, offered: offered)
            })
        }
        sub.items.append(MenuFlyoutSeparator())
        sub.items.append(UI.menuItem(L10n.tr("New Container")) { [weak self] in
            guard let self else { return }
            let used = Set(self.store.tabContainers.map(\.color))
            let c = self.store.addContainer(name: "Container \(self.store.tabContainers.count + 1)",
                                            color: TabContainer.Color.allCases.first { !used.contains($0) } ?? .blue)
            self.store.setContainer(c.id, forTabs: ids)
        })
        return sub
    }

    /// A row of Move to Container ▸ or Default Container ▸: ✓ on the one in use, the container's colour as a dot
    /// (the Mac's SidebarMenus.containerDot).
    private func containerChoice(_ title: String, color: TabContainer.Color?, on: Bool,
                                 _ action: @escaping @MainActor () -> Void) -> ToggleMenuFlyoutItem {
        let entry = ToggleMenuFlyoutItem()
        entry.text = title
        entry.isChecked = on
        if let color {
            let dot = FontIcon()
            dot.glyph = "\u{E91F}"  // Segoe Fluent Icons' filled circle
            dot.foreground = UI.brush(color.hex)
            entry.icon = dot
        }
        entry.click.addHandler { _, _ in action() }
        return entry
    }

    /// Default Container ▸ on a space's menu (Discussion #1749, the Mac's SpaceMenu.addDefaultContainers): the container
    /// new tabs in the space open in (Ctrl+T, the command bar, links from other apps), in Move to Container ▸'s form.
    private func defaultContainerMenu(_ space: Space) -> MenuFlyoutSubItem {
        let sub = MenuFlyoutSubItem()
        sub.text = L10n.tr("Default Container")
        let current = SpaceContainerRule.defaultContainer(space.defaultContainerID, spaceProfile: space.profileID,
                                                         incognito: store.isIncognito(space: space.id), in: store.tabContainers)
        let id = space.id
        sub.items.append(containerChoice("No Container", color: nil, on: current == nil) { [weak self] in
            self?.store.setDefaultContainer(nil, forSpace: id)
        })
        if !store.containersForMenu.isEmpty { sub.items.append(MenuFlyoutSeparator()) }
        for c in store.containersForMenu {
            sub.items.append(containerChoice(c.name, color: c.color, on: c.id == current) { [weak self] in
                self?.store.setDefaultContainer(c.id, forSpace: id)
            })
        }
        return sub
    }

    /// A favorite's Tile Color ▸ (the Mac's favorite menu): Default, the presets and its own
    /// colour ticked (FavoriteTileColors), then Use This Color for All Favorites in its space.
    /// Arc's Live Calendar ▸ on a Calendar favorite (the Mac's liveCalendarMenu): the last fetch,
    /// Refresh and ✓Show Hover Preview; with Live Calendar off it offers to turn it back on. The
    /// tile's countdown and meeting link items wait for the tile's own Live Calendar line.
    private func liveCalendarMenu(url: String, profilePath: String?) -> MenuFlyoutSubItem {
        let sub = MenuFlyoutSubItem()
        sub.text = L10n.tr("Live Calendar")
        let glyph = FontIcon()
        glyph.glyph = "\u{E787}"  // Segoe Fluent Icons' calendar
        sub.icon = glyph
        guard store.settings.liveCalendar else {
            sub.items.append(UI.menuItem(L10n.tr("Enable Live Calendar")) { [weak self] in self?.store.settings.liveCalendar = true })
            return sub
        }
        let state = LiveCalendarWin.shared.state(for: url, profilePath: profilePath)
        let status = UI.menuItem(state?.failed == true ? "Failed to update" : state?.signedOut == true ? "Not signed in"
                                 : CalendarPreview.lastFetch(state?.fetched, now: Date())) {}
        status.isEnabled = false
        sub.items.append(status)
        sub.items.append(UI.menuItem(L10n.tr("Refresh")) { LiveCalendarWin.shared.refresh(favorite: url, profilePath: profilePath) })
        sub.items.append(MenuFlyoutSeparator())
        let hover = ToggleMenuFlyoutItem()
        hover.text = "Show Hover Preview"
        hover.isChecked = store.settings.calendarHoverPreview
        hover.click.addHandler { [weak self] _, _ in self?.store.settings.calendarHoverPreview.toggle() }
        sub.items.append(hover)
        return sub
    }

    private func tileColorMenu(_ item: SidebarItem) -> MenuFlyoutSubItem {
        let id = item.id, current = item.tab?.tileColor
        let sub = MenuFlyoutSubItem()
        sub.text = L10n.tr("Tile Color")
        for choice in FavoriteTileColors.choices(current: current) {
            let entry = ToggleMenuFlyoutItem()
            entry.text = choice.title
            entry.isChecked = choice.checked
            if let hex = choice.hex {
                let dot = FontIcon()
                dot.glyph = "\u{E91F}"  // Segoe Fluent Icons' filled circle
                dot.foreground = UI.brush(hex)
                entry.icon = dot
            }
            entry.click.addHandler { [weak self] _, _ in self?.store.setTileColor(choice.hex, for: [id]) }
            sub.items.append(entry)
        }
        // The Mac's Other Color… (NSColorPanel): Windows' colour dialog, on the tile's colour.
        sub.items.append(UI.menuItem(L10n.tr("Other Color…")) { [weak self] in
            var picked: UInt32 = 0
            let owner = UInt(bitPattern: GetActiveWindow())
            guard let self, cra_choose_color(owner, Int32(FavoriteTileColors.dialogRGB(tileColor: current)), &picked) != 0 else { return }
            self.store.setTileColor(FavoriteTileColors.hex(rgb: picked), for: [id])
        })
        sub.items.append(MenuFlyoutSeparator())
        sub.items.append(UI.menuItem(L10n.tr("Use This Color for All Favorites")) { [weak self] in
            guard let self, let space = self.store.spaceID(ofItem: id).flatMap(self.store.space) else { return }
            self.store.setTileColor(current, for: self.store.favoriteTabs(in: space).map(\.id))
        })
        return sub
    }

    /// Arc's Move to ▸ (upstream #662) for a folder or a split: every space, its own ticked, then
    /// New Space…, which moves it once the space is made. None from a private window.
    private func moveRow(_ id: UUID, to space: UUID) {
        let moving = store.splitContaining(id)?.id ?? id
        actions?.confirmMove([moving], toSpace: space) { [weak self] in
            guard let self else { return }
            self.store.moveTab(id, toSpace: space, window: self.windowID)
        }
    }

    private func moveToMenu(_ id: UUID) -> MenuFlyoutSubItem? {
        guard !store.isIncognito(item: id) else { return nil }
        let move = MenuFlyoutSubItem()
        move.text = "Move to"
        let own = store.spaceID(ofItem: id)
        for space in store.orderedSpaces where !store.isIncognito(space: space.id) {
            let entry = ToggleMenuFlyoutItem()
            entry.text = "\(space.emoji) \(space.title)"
            entry.isChecked = space.id == own
            entry.click.addHandler { [weak self] _, _ in
                guard let self, space.id != own else { return }
                self.moveRow(id, to: space.id)
            }
            move.items.append(entry)
        }
        move.items.append(MenuFlyoutSeparator())
        move.items.append(UI.menuItem(L10n.tr("New Space…")) { [weak self] in
            self?.beginSpaceCreation { [weak self] made in
                guard let self else { return }
                self.moveRow(id, to: made)
            }
        })
        return move
    }

    /// Arc 1.171's split menu where the Windows app has the feature (SidebarMenus.split on the Mac).
    private func splitMenu(_ split: SidebarItem, open: Bool) -> MenuFlyout {
        let id = split.id
        let menu = MenuFlyout()
        let panes = store.children(of: id).filter(\.isTab)
        menu.items.append(shareRow("Share Split View…", in: menu, for: id, kind: "Split View"))
        menu.items.append(MenuFlyoutSeparator())
        menu.items.append(UI.menuItem(L10n.tr("Separate All Tabs")) { [weak self] in self?.store.separateAll(id) })
        // Arc greys it out while the split is closed (no pane to add next to).
        let add = UI.menuItem(L10n.tr("Add Tab…")) { [weak self] in self?.actions?.addPane(toSplit: id) }
        add.isEnabled = open && panes.count < SplitPaneLayout.Constants.maximumPanes
        menu.items.append(add)
        let vertical = split.split?.orientation == .vertical
        menu.items.append(UI.menuItem(vertical ? "Convert to Horizontal Split View" : "Convert to Vertical Split View", action: "flipSplitOrientation") { [weak self] in
            self?.store.flipSplitOrientation(id)
        })
        menu.items.append(MenuFlyoutSeparator())
        for pane in panes {
            let options = MenuFlyoutSubItem()
            options.text = pane.displayTitle
            let paneID = pane.id
            options.items.append(UI.menuItem(L10n.tr("Separate from Split View")) { [weak self] in self?.store.separateFromSplit(paneID) })
            options.items.append(UI.menuItem(L10n.tr("Close")) { [weak self] in self?.actions?.closeSplitPane(paneID) })
            menu.items.append(options)
        }
        menu.items.append(MenuFlyoutSeparator())
        // Arc's way back to the panes from a renamed split or one with an icon.
        if store.splitHasOwnNameOrIcon(id) {
            menu.items.append(UI.menuItem(L10n.tr("Reset Name and Icon")) { [weak self] in self?.store.resetSplitNameAndIcon(id) })
        }
        menu.items.append(UI.menuItem(L10n.tr("Rename…")) { [weak self] in self?.beginRename(item: id) })
        menu.items.append(MenuFlyoutSeparator())
        menu.items.append(UI.menuItem(L10n.tr("Duplicate")) { [weak self] in
            guard let self else { return }
            _ = self.store.duplicateSplit(id, window: self.windowID)
        })
        if let move = moveToMenu(id) { menu.items.append(move) }
        menu.items.append(MenuFlyoutSeparator())
        menu.items.append(UI.menuItem(L10n.tr("Archive Item")) { [weak self] in
            guard let self else { return }
            for pane in panes { self.store.archiveTab(pane.id, reason: .manual) }
        })
        return menu
    }

    func spaceMenu(_ space: Space) -> MenuFlyout {
        let menu = MenuFlyout()
        if !store.isIncognito(space: space.id) {
            menu.items.append(UI.menuItem(L10n.tr("Rename Space…")) { [weak self] in self?.beginRename(space: space.id) })
            menu.items.append(UI.menuItem(L10n.tr("Change Space Icon…")) { [weak self] in self?.showIconPicker(space: space.id) })
            menu.items.append(UI.menuItem(L10n.tr("Edit Theme Color…")) { [weak self] in self?.showStyleEditor(space: space.id) })
        }
        menu.items.append(UI.menuItem(L10n.tr("New Folder"), action: "newFolder") { [weak self] in self?.newFolder(in: space) })
        if !store.isIncognito(space: space.id) {
            menu.items.append(UI.menuItem(L10n.tr("New Space")) { [weak self] in self?.newSpace() })
        }
        if !store.isIncognito(space: space.id) { menu.items.append(liveFoldersMenu(space)) }
        menu.items.append(UI.menuItem(L10n.tr("Clear Today"), action: "clearToday") { [weak self] in self.map { $0.store.clearToday(space.id, playing: $0.audibleTabIDs) } })
        if !store.isIncognito(space: space.id) { menu.items.append(profileMenu(space)) }
        // After Set Profile, as SpaceMenuLayout puts it: only in a space on Default, with containers to pick.
        if SpaceContainerRule.offers(spaceProfile: space.profileID, incognito: store.isIncognito(space: space.id)),
           !store.tabContainers.isEmpty {
            menu.items.append(defaultContainerMenu(space))
        }
        menu.items.append(searchEngineMenu(space))
        if !store.isIncognito(space: space.id) {
            // Arc's group of Manage Spaces… and, with one space, Hide Space Header (SpaceMenuLayout).
            menu.items.append(MenuFlyoutSeparator())
            menu.items.append(UI.menuItem(L10n.tr("Manage Spaces…"), action: "manageSpaces") { [weak self] in self?.actions?.showLibrary(.spaces) })
        }
        if store.spaceOrder.count == 1 && !store.isIncognito(space: space.id) {
            menu.items.append(UI.menuItem(L10n.tr("Hide Space Header")) { [weak self] in self?.store.settings.showSpaceHeaderOnSingleSpace = false })
        }
        if store.spaceOrder.count > 1 {
            menu.items.append(MenuFlyoutSeparator())
            menu.items.append(UI.menuItem(L10n.tr("Delete Space…"), action: "deleteSpace") { [weak self] in self?.actions?.confirmDeleteSpace(space.id) })
        }
        return menu
    }

    /// GitHub #306, not in Arc: the engine the command bar searches in this space (SpaceSearchEngineMenu,
    /// the Mac's SpaceMenu.addSearchEngines): the profile's Chromium engines, or Cra's own until it has any.
    private func searchEngineMenu(_ space: Space) -> MenuFlyoutSubItem {
        let sub = MenuFlyoutSubItem()
        sub.text = L10n.tr("Search Engine")
        let rows = SpaceSearchEngineMenu(defaultEngine: WinSearchEngines.shared.defaultEngine(profilePath: store.profilePath(space: space.id),
                                                                                              legacy: store.settings.searchEngine),
                                         engines: WinSearchEngines.shared.spaceEngines(profilePath: store.profilePath(space: space.id), store: store),
                                         spaceKeyword: space.searchEngine)
        func choice(_ row: SpaceSearchEngineMenu.Row) -> ToggleMenuFlyoutItem {
            let item = ToggleMenuFlyoutItem()
            item.text = row.title
            item.isChecked = row.isOn
            let id = space.id
            item.click.addHandler { [weak self] _, _ in self?.store.setSearchEngine(row.keyword, forSpace: id) }
            return item
        }
        sub.items.append(choice(rows.defaultRow))
        sub.items.append(MenuFlyoutSeparator())
        for row in rows.choices { sub.items.append(choice(row)) }
        return sub
    }

    /// Arc's Set Profile: Default, the profiles (the space's ticked), New Profile….
    private func profileMenu(_ space: Space) -> MenuFlyoutSubItem {
        let sub = MenuFlyoutSubItem()
        sub.text = L10n.tr("Set Profile")
        func choice(_ title: String, _ id: UUID?) -> ToggleMenuFlyoutItem {
            let item = ToggleMenuFlyoutItem()
            item.text = title
            item.isChecked = space.profileID == id
            item.click.addHandler { [weak self] _, _ in self?.store.setProfile(id, forSpace: space.id) }
            return item
        }
        sub.items.append(choice(store.profileName(nil), nil))
        for p in store.profiles { sub.items.append(choice(p.name, p.id)) }
        sub.items.append(MenuFlyoutSeparator())
        sub.items.append(UI.menuItem(L10n.tr("New Profile…")) { [weak self] in self?.actions?.newProfile(forSpace: space.id) })
        return sub
    }

    // MARK: Spaces

    /// Change Space Icon…: Arc's picker at the space's name in the header, or at its dock icon
    /// when the header is hidden or shows another space.
    func showIconPicker(space id: UUID) {
        guard let space = store.space(id) else { return }
        let anchor = id == store.focusedSpaceID(window: windowID) && header.visibility == .visible ? headerTitle : nil
        guard let target = anchor ?? spaceCells.first(where: { $0.id == id })?.element ?? headerTitle else { return }
        let picker = SpaceIconPickerView(current: space.icon, dark: space.theme.isDark) { [weak self] icon in
            guard let self, var s = self.store.space(id) else { return }
            s.icon = icon
            self.store.updateSpace(s)
        }
        iconPicker = picker
        picker.show(at: target)
    }

    /// Change Icon… on a favorite or a tab's row (the Mac's TabIconPicker): the space picker
    /// under the tile or the row. A pick becomes the tab's own icon, drawn into a picture kept with
    /// the favicons (TabCustomIcon); the trash goes back to the site's icon. The icon it had
    /// before is thrown away.
    func showTabIconPicker(_ id: UUID) {
        guard store.item(id)?.tab != nil,
              let target = favoriteTiles.first(where: { $0.id == id })?.element ?? rowMeta.first(where: { $0.itemID == id })?.element
        else { return }
        let picker = SpaceIconPickerView(current: .none, dark: palette.isDark) { [weak self] icon in
            guard let self else { return }
            let old = self.store.item(id)?.tab?.customIconKey
            if case .none = icon {
                self.store.setCustomIcon(nil, for: id)
            } else {
                guard let key = self.favicons.importCustomIcon(icon) else { return }
                self.store.setCustomIcon(key, for: id)
            }
            if let old { self.favicons.removeCustomIcon(old) }
        }
        iconPicker = picker
        picker.show(at: target)
    }

    /// Edit Theme Color… (and Edit Space…): Arc's theme editor against the sidebar's edge. The
    /// sidebar redraws under it as the theme changes, so it hangs off the sidebar itself.
    func showStyleEditor(space id: UUID) {
        guard let space = store.space(id) else { return }
        try? styleEditor?.flyout.hide()
        let editor = SpaceStyleEditorView(store: store, space: space)
        styleEditor = editor
        editor.show(beside: root)
    }

    /// A Space's menu makes an empty folder there. The New Folder command takes the
    /// selected rows in sidebar order, without also moving children of selected folders.
    func newFolder(in requested: Space? = nil) {
        let space = requested ?? store.focusedSpace(window: windowID)
        guard !store.isBlank(space: space.id) else { return }
        let picked: Set<UUID> = requested == nil ? picks.ids.filter {
            store.spaceID(ofItem: $0, window: windowID) == space.id
        } : []
        let rows = TabGroupEdits.targetsForNewGroup(picked: picked,
            order: store.pickableRows(in: space.id, window: windowID).map(\.id), folders: store.folderChain(of:), open: nil)
        let made: UUID?
        if store.settings.folderCards {
            made = switch rows.count {
            case 0: store.newGroup(inSpace: space.id)
            case 1: store.newGroup(with: rows[0])
            default: store.newGroup(with: rows)
            }
        } else {
            guard let folder = store.newFolder(inSpace: space.id) else { return }
            if !rows.isEmpty {
                store.withPinningWindow(windowID) { store.moveItems(rows, to: folder.id, index: nil) }
            }
            made = folder.id
        }
        guard let made else { return }
        if !rows.isEmpty { picks.clear() }
        beginRename(item: made)
    }

    func newSpace() { beginSpaceCreation() }

    /// A space made at once, named after its place (the Library's +, and a window with no spaces of
    /// its own, where the page has nowhere to go).
    @discardableResult
    func newSpaceAtOnce() -> Space? {
        let n = store.spaceOrder.count
        // Arc's New Space starts on the profile of the space it was opened from.
        let profile = SpaceProfiles.forNewSpace(from: store.focusedSpace(window: windowID), profiles: store.profiles)
        let space = store.createSpace(title: "Space \(n + 1)", emoji: Self.spaceEmoji[n % Self.spaceEmoji.count])
        if profile != nil { store.setProfile(profile, forSpace: space.id) }
        return store.space(space.id)
    }
}
