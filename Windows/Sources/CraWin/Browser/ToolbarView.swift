import CraCore
import Foundation
import UWP
import WinAppSDK
import WinSDK
import WindowsFoundation
import WinUI

/// Arc's toolbar over the page (View ▸ Show Toolbar, the Mac's PaneToolbarView with kind `.normal`
/// or `.noTab`): the sidebar toggle while the sidebar is hidden, ← → and ↻ (an ✕ while the page
/// loads), the site's address centred (the whole URL with Show Full URL), then the Site Control
/// Center's sliders and Split View, in the page's colour (white until the tab has one). CraCore's
/// ToolbarComposition picks the buttons, ToolbarAddress the text and PeekLayout.BarColors the
/// colours, as on the Mac. HostWindow shows it in its strip over the page.
@MainActor
final class ToolbarView {
    /// Arc's toolbar is 32 pt (CraMetrics.toolbarHeight).
    static let height = 32.0

    /// An action by its id, as the command bar runs them: "toggleSidebar", "goBack", "goForward",
    /// "reload", "stop", "editURL", "copyURL", "addSplitView", "toggleToolbar"; "siteControls" for
    /// the sliders and "toggleFullURL" for the address menu's Show Full URL.
    var onAction: (String) -> Void = { _ in }
    var onReloadDuplicate: ((Bool) -> Void)?
    /// A key the bar doesn't use itself (it has the keyboard after a click): Cra's shortcuts.
    var onKey: (KeyPress) -> Bool = { _ in false }
    /// The tab switcher is up: every key is its, through `onKey`.
    var switcherIsOpen: () -> Bool = { false }
    /// The window's history menus (right-click ← or →, BackForwardMenu) and reload menu (right-click
    /// ↻, ReloadMenuRows), shared with the sidebar header's buttons.
    var menus: (back: MenuFlyout, forward: MenuFlyout, reload: MenuFlyout)?
    /// A split pane's own reload menu, bound to its page when it opens.
    var reloadMenu: MenuFlyout?
    /// An edit in place starts: the bar's tab takes the focus, then the keyboard comes to the bar's island.
    var onEditBegan: () -> Void = {}
    /// Return on an address typed in place.
    var onCommit: (String) -> Void = { _ in }
    /// Return or Escape gave up the keyboard: it goes back to the page.
    var onEditEnded: () -> Void = {}
    /// The pointer came over the bar (true) or left it: a split pane's bar shows its other controls then.
    var onHover: (Bool) -> Void = { _ in }
    /// A split pane's bar pressed on its own ground (not a button) and dragged past
    /// SplitPaneSwap.dragThreshold (#1417): the pane moves, previewing its new place until release.
    /// Nil on the window's own bar.
    var onPaneDrag: ((PaneDrag) -> Void)?
    enum PaneDrag { case began, moved, ended, cancelled }
    private var panePress: (x: Double, y: Double)?
    private var paneDragging = false

    struct State: Equatable {
        var kind: ToolbarComposition.Kind = .noTab
        var url = ""
        var easelTitle: String?
        var themeColor: String?
        var canGoBack = false, canGoForward = false, isLoading = false
        var ignoresCache = false
        /// Developer Mode for the page's site: its ↻ never turns into ✕ (#1733).
        var developerMode = false
        /// The page shown (its tab's id): one the bar comes to mid-load shows ✕ at once.
        var pageKey = ""
        var sidebarVisible = true
        var sidebarSide: SidebarSide = .left
        var showFullURL = false
        var autoHide = false
        /// The page's profile's pinned extensions that can run, in toolbar order.
        var pins: [Pin] = []
        /// The page can be translated, or is (Arc's translate button, #310).
        var translatable = false
        /// A split pane's own bar (Arc 1.171, GitHub #178): no toggle and no Split View button, the
        /// split's options and close instead; an unfocused pane shows only Arc's essentials until
        /// the pointer is over it (ToolbarComposition).
        var inSplit = false
        var focusedPane = true
        var hovered = false
        /// Settings ▸ Tabs ▸ "Edit the address in place" (#344): a click on the address edits it here.
        var editInPlace = false
        /// The window's own colour and whether it is dark, which a bar with no page takes instead of a page's white.
        var ground: RGB?
        var groundDark = false
        /// A Boost of the user's own is on for the page: Arc's filled sliders and sparks (#1769).
        var boosted = false
    }

    /// A pinned extension's button: its name (the tooltip) and its button icon.
    struct Pin: Equatable {
        let id: String
        let name: String
        let icon: WriteableBitmap?

        static func == (a: Pin, b: Pin) -> Bool { a.id == b.id && a.name == b.name && a.icon === b.icon }
    }

    /// A pin's click: onAction with this before the extension's id.
    static let pinAction = "runExtension:"

    let root = Grid()
    /// The Site Control Center's sliders, which it and an extension's popup hang from.
    private(set) var sliders: Button?
    /// The sliders' glyph, kept so its sparks keep twinkling.
    private var slidersGlyph: SiteControlsGlyphView?
    /// Arc's translate button, for its popover to hang from.
    private(set) var translateButton: Button?
    /// A split pane's Split View Options button, which its menu hangs from.
    private(set) var splitOptions: Button?
    /// The pinned extensions' buttons by extension id, which their popups hang from.
    private(set) var pinButtons: [String: Button] = [:]
    private let left = StackPanel()
    private let right = StackPanel()
    private var address: Button!
    private let host = TextBlock()
    private let path = TextBlock()
    private let lead = TextBlock()
    /// The address as a text field, over the button while it is edited in place. Out of sight at rest rather than
    /// collapsed: collapsing it as it loses the keyboard would have XAML move the focus on inside the bar.
    private let field = TextBox()
    private(set) var isEditing = false
    /// The field has taken the keyboard since the edit began (a LostFocus before that is an older one's).
    private var fieldHasKeys = false
    /// The whole URL's width as the field shows it, measured as the edit begins.
    private var fullWidth = 0.0
    /// The field's clear button, right of the text, which the field is wider by so that the text keeps its place.
    private static let clearButton = 30.0
    private let hairline = Border()
    private var shown: State?
    /// The ↻ and the button it sits in now.
    private let reloadIcon = ReloadIconView(size: 15)
    private var reloadHost: Button?
    /// The address's menu, kept: a MenuFlyout made from Swift is only a wrapper, freed with its last
    /// Swift reference.
    private var menu: MenuFlyout?
    /// Their handlers capture the Swift wrappers weakly. XAML owns the native buttons, so keep
    /// the wrappers until this toolbar is rebuilt, as the sidebar header keeps its buttons.
    private var historyButtons: [Button] = []

    init() {
        build()
        show(State())
    }

    func show(_ state: State) {
        guard state != shown else { return }
        // Another tab or kind of page, or the setting off: the edit goes, the address back (as on the Mac).
        if isEditing, state.kind != .normal || state.pageKey != shown?.pageKey || !state.editInPlace { cancelEditing() }
        shown = state
        let colors = barColors(state)
        let ink = brush(colors.ink, alpha: colors.inkAlpha), dim = brush(colors.dimInk, alpha: colors.dimInkAlpha)
        // On a white bar white at 10 % shows nothing: a dark wash instead (Arc's hover reads on both).
        let hot = colors.light ? UI.brush(0, 0, 0, alpha: 20) : UI.brush(255, 255, 255, alpha: UI.byte(PeekLayout.BarColors.hoverAlpha))
        root.background = brush(colors.fill)
        root.requestedTheme = colors.light ? .light : .dark
        hairline.background = colors.light ? UI.brush(0, 0, 0, alpha: 18) : UI.brush(255, 255, 255, alpha: 18)
        // An empty pane's bar and the pane are one surface, as on the Mac.
        hairline.visibility = state.kind == .emptyPane ? .collapsed : .visible

        let bar = ToolbarComposition(kind: state.kind, inSplit: state.inSplit, sidebarVisible: state.sidebarVisible, sidebarSide: state.sidebarSide,
                                     focusedPane: state.focusedPane, hovered: state.hovered, canGoBack: state.canGoBack, canGoForward: state.canGoForward,
                                     isLoading: state.isLoading, pinnedExtensions: state.pins.map(\.id),
                                     translatable: state.translatable)
        left.children.clear()
        right.children.clear()
        sliders = nil
        slidersGlyph = nil
        translateButton = nil
        splitOptions = nil
        pinButtons = [:]
        historyButtons = []
        for item in bar.left { if let b = button(item, dim: dim, hot: hot) { left.children.append(b) } }
        for item in bar.right { if let b = button(item, dim: dim, hot: hot) { right.children.append(b) } }
        let parts = ToolbarAddress.parts(url: state.url, showFullURL: state.showFullURL, easelTitle: state.easelTitle)
        lead.text = parts.lead
        lead.foreground = dim
        host.text = parts.host
        host.foreground = ink
        path.text = parts.path
        path.foreground = dim
        address.visibility = state.url.isEmpty ? .collapsed : .visible
        field.foreground = ink
        for key in ["TextControlForeground", "TextControlForegroundFocused", "TextControlForegroundPointerOver"] {
            _ = field.resources.insert(key, ink)
        }
        paint(address, hover: colors.light ? UI.brush(0, 0, 0, alpha: 14) : UI.brush(255, 255, 255, alpha: 20), ink: ink)
        ArcTip.set(address, state.url)
        let menu = addressMenu(showFullURL: state.showFullURL, autoHide: state.autoHide)
        self.menu = menu
        address.contextFlyout = menu
        placeAddress()
    }

    private func barColors(_ state: State) -> PeekLayout.BarColors {
        guard state.kind != .normal, let ground = state.ground else { return PeekLayout.BarColors(reported: state.themeColor) }
        return PeekLayout.BarColors(ground: ground, dark: state.groundDark, emptyPane: state.kind == .emptyPane)
    }

    /// Arc centres the address on the bar, not between the button groups, and moves it only as far as it must to
    /// keep 8 + 6 DIPs clear of either group (`ToolbarAddressPlacement`, #1357, the Mac's PaneToolbarView): with four
    /// buttons on the left and three on the right it stays in the middle of the bar. It is as wide as its text, at
    /// most the room between the groups.
    private func placeAddress() {
        let barWidth = Double(root.actualWidth)
        guard barWidth > 0 else { return }
        let infinite = WindowsFoundation.Size(width: .infinity, height: .infinity)
        try? left.measure(infinite)
        try? right.measure(infinite)
        // Its own width again, from its text (a fixed width from the last placing would answer itself).
        address.width = .nan
        address.margin = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        try? address.measure(infinite)
        // The groups' desired sizes carry their 2.5 DIP margins from the bar's ends; the HStack's 6 DIPs go round
        // the middle, as on the Mac.
        let leftEnd = Double(left.desiredSize.width), rightStart = barWidth - Double(right.desiredSize.width)
        let a = leftEnd + (left.children.count == 0 ? 0 : 6), b = rightStart - (right.children.count == 0 ? 0 : 6)
        let natural = CGFloat(Double(address.desiredSize.width).rounded(.up))
        func placed(editing: Bool) -> (x: Double, width: Double) {
            let f = ToolbarAddressPlacement.frame(shown: natural, full: CGFloat(fullWidth), editing: editing, barWidth: CGFloat(barWidth),
                                                  leftEnd: CGFloat(a), rightStart: CGFloat(b))
            return (Double(f.x), Double(f.width))
        }
        let rest = placed(editing: false)
        address.width = rest.width
        address.margin = Thickness(left: rest.x, top: 0, right: 0, bottom: 0)
        // Edited in place it widens about the bar's middle to the whole URL, so the text clicked stays about where it
        // was (#2105); the clear button takes what room is left beyond the text.
        guard isEditing else { return }
        let edit = placed(editing: true)
        field.width = min(edit.width + Self.clearButton, max(edit.width, b - 8 - edit.x))
        field.margin = Thickness(left: edit.x, top: 0, right: 0, bottom: 0)
    }

    // MARK: Editing in place (#344, #2105)

    private func addressClicked() {
        guard let shown, SidebarAddressEdit.toolbarClick(developer: false, editInPlace: shown.editInPlace,
                                                         hasTab: shown.kind == .normal) == .editInPlace else { return onAction("editURL") }
        beginEditing()
    }

    private func beginEditing() {
        guard !isEditing, let url = shown?.url else { return }
        onEditBegan()
        // Edited as read: a Cyrillic host in Cyrillic (#1148).
        let text = IDNDisplay.url(url)
        let probe = TextBlock()
        probe.text = text
        probe.fontSize = 13
        try? probe.measure(WindowsFoundation.Size(width: .infinity, height: .infinity))
        fullWidth = Double(probe.desiredSize.width).rounded(.up) + 16 + 4  // its padding and the caret
        field.text = text
        isEditing = true
        fieldHasKeys = false
        showField(true)
        placeAddress()
        // After the press that asked is done with: the button takes the focus as it handles it.
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [weak self] in
            guard let self, self.isEditing else { return }
            _ = try? self.field.focus(.programmatic)
            try? self.field.selectAll()
        }
    }

    /// The bar goes, or shows another tab: the address is back and nothing loads.
    func cancelEditing() {
        guard isEditing else { return }
        isEditing = false
        showField(false)
        placeAddress()
    }

    private func endEditing(commit: Bool) {
        guard isEditing else { return }
        let typed = field.text.trimmingCharacters(in: .whitespacesAndNewlines)
        cancelEditing()
        // XAML's focus leaves the field too (DeveloperBarView.resignEditing); pointer: no focus rectangle.
        _ = try? address.focus(.pointer)
        onEditEnded()
        if commit, !typed.isEmpty { onCommit(typed) }
    }

    private func showField(_ on: Bool) {
        field.opacity = on ? 1 : 0
        field.isHitTestVisible = on
        field.isTabStop = on
        field.isReadOnly = !on
        address.opacity = on ? 0 : 1
        address.isHitTestVisible = !on
    }

    private func buildField() {
        field.fontSize = 13
        field.minWidth = 0
        field.minHeight = 0
        field.height = 26
        field.padding = Thickness(left: 8, top: 4, right: 0, bottom: 4)
        field.horizontalAlignment = .left
        field.verticalAlignment = .center
        field.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        field.background = UI.clear
        field.isSpellCheckEnabled = false
        field.isTextPredictionEnabled = false
        for key in ["TextControlBackgroundFocused", "TextControlBackgroundPointerOver", "TextControlBorderBrushFocused",
                    "TextControlBorderBrushPointerOver", "TextControlBackground", "TextControlBorderBrush"] {
            _ = field.resources.insert(key, UI.clear)
        }
        try? AutomationProperties.setName(field, L10n.tr("Edit URL or search…"))
        field.gotFocus.addHandler { [weak self] _, _ in
            if self?.isEditing == true { self?.fieldHasKeys = true }
        }
        // A click elsewhere puts the address back (#344).
        field.lostFocus.addHandler { [weak self] _, _ in
            if self?.fieldHasKeys == true { self?.cancelEditing() }
        }
        field.previewKeyDown.addHandler { [weak self] _, args in
            guard let self, self.isEditing, let args else { return }
            let key = KeyPress(keyCode: Int32(truncatingIfNeeded: args.key.rawValue), control: GetKeyState(0x11) < 0,
                               shift: GetKeyState(0x10) < 0, alt: GetKeyState(0x12) < 0)
            // The tab switcher's keys, while it is up too: Escape puts it away, not the edit.
            if self.switcherIsOpen() || WindowsFieldKeys.goesToShortcutsFirst(virtualKey: key.keyCode, control: key.control) {
                _ = self.onKey(key)
                args.handled = true
                return
            }
            switch key.keyCode {
            case 0x0D: self.endEditing(commit: true)  // Return
            case 0x1B: self.endEditing(commit: false)  // Escape
            default: return
            }
            args.handled = true
        }
        showField(false)
    }

    /// The keyboard in the bar, for its key handler to hear (HostWindow.focusTopBar first).
    func takeKeyboard() {
        _ = try? address.focus(.programmatic)
    }

    // MARK: Layout

    private func build() {
        root.height = Self.height
        for part in [left, right] {
            part.orientation = .horizontal
            part.verticalAlignment = .center
        }
        left.horizontalAlignment = .left
        left.margin = Thickness(left: 2.5, top: 0, right: 0, bottom: 0)
        right.horizontalAlignment = .right
        right.margin = Thickness(left: 0, top: 0, right: 2.5, bottom: 0)

        let label = StackPanel()
        label.orientation = .horizontal
        label.verticalAlignment = .center
        host.fontSize = 13
        host.fontWeight = UWP.FontWeight(weight: 500)
        host.verticalAlignment = .center
        lead.fontSize = 13
        lead.verticalAlignment = .center
        label.children.append(lead)
        label.children.append(host)
        path.fontSize = 13
        path.verticalAlignment = .center
        path.textTrimming = .characterEllipsis
        label.children.append(path)
        address = UI.button(label, padding: Thickness(left: 8, top: 0, right: 8, bottom: 0)) { [weak self] in self?.addressClicked() }
        address.height = 26
        // Placed from the bar's left edge by placeAddress.
        address.horizontalAlignment = .left
        address.verticalAlignment = .center
        try? AutomationProperties.setName(address, L10n.tr("Address"))

        hairline.height = 1
        hairline.verticalAlignment = .bottom
        hairline.isHitTestVisible = false

        buildField()
        for part in [left, address!, field, right, hairline] as [FrameworkElement] { root.children.append(part) }
        root.sizeChanged.addHandler { [weak self] _, _ in self?.placeAddress() }
        root.pointerEntered.addHandler { [weak self] _, _ in self?.onHover(true) }
        root.pointerExited.addHandler { [weak self] _, _ in self?.onHover(false) }
        // Buttons take their own presses, so a press here is on the bar's ground.
        root.pointerPressed.addHandler { [weak self] _, args in
            guard let self, self.onPaneDrag != nil, let args, let point = try? args.getCurrentPoint(self.root),
                  args.pointer?.pointerDeviceType != .mouse || point.properties?.isLeftButtonPressed == true,
                  (try? self.root.capturePointer(args.pointer)) == true else { return }
            args.handled = true
            self.panePress = (Double(point.position.x), Double(point.position.y))
        }
        root.pointerMoved.addHandler { [weak self] _, args in
            guard let self, let start = self.panePress, let args, let point = try? args.getCurrentPoint(self.root) else { return }
            if !self.paneDragging {
                let dx = Double(point.position.x) - start.x, dy = Double(point.position.y) - start.y
                guard dx * dx + dy * dy > Double(SplitPaneSwap.dragThreshold * SplitPaneSwap.dragThreshold) else { return }
                self.paneDragging = true
                self.onPaneDrag?(.began)
            }
            self.onPaneDrag?(.moved)
            args.handled = true
        }
        root.pointerReleased.addHandler { [weak self] _, _ in self?.endPaneDrag(.ended) }
        root.pointerCaptureLost.addHandler { [weak self] _, _ in self?.endPaneDrag(.cancelled) }

        // Cra's shortcuts while the bar has the keyboard (the page reports its own).
        root.keyDown.addHandler { [weak self] _, args in
            guard let self, let args, !args.handled else { return }
            let key = KeyPress(keyCode: Int32(truncatingIfNeeded: args.key.rawValue), control: GetKeyState(0x11) < 0,
                               shift: GetKeyState(0x10) < 0, alt: GetKeyState(0x12) < 0)
            if self.onKey(key) { args.handled = true }
        }
    }

    private func endPaneDrag(_ phase: PaneDrag) {
        panePress = nil
        guard paneDragging else { return }
        paneDragging = false
        onPaneDrag?(phase)
    }

    /// One of ToolbarComposition's items as a 37 × 26 glyph button; nil for what the Windows bar
    /// doesn't carry yet.
    private func button(_ item: ToolbarComposition.Item, dim: Brush, hot: Brush) -> Button? {
        let symbol: String, name: String, action: String, enabled: Bool
        switch item {
        case .toggleSidebar:
            (symbol, name, action, enabled) = ("sidebar.left", "Toggle Sidebar", "toggleSidebar", true)
        case .back(let on): (symbol, name, action, enabled) = ("arrow.left", "Go Back", "goBack", on)
        case .forward(let on): (symbol, name, action, enabled) = ("arrow.right", "Go Forward", "goForward", on)
        case .reload(let loading, let on):
            let state = ReloadControl(isLoading: loading, ignoresCache: shown?.ignoresCache ?? false)
            (symbol, name, action, enabled) = (loading ? "xmark" : "arrow.clockwise", state.name, loading ? "stop" : "reload", on)
        case .extensions: (symbol, name, action, enabled) = ("slider.horizontal.3", "Site Control Center", "siteControls", true)
        case .translate: (symbol, name, action, enabled) = ("character.bubble", "Translation Options", "translate", true)
        case .addSplit: (symbol, name, action, enabled) = ("square.split.2x1", "Add Split View", "addSplitView", shown?.kind == .normal)
        case .splitOptions: (symbol, name, action, enabled) = ("rectangle.split.2x1", "Split View Options", "splitOptions", true)
        case .closePane: (symbol, name, action, enabled) = ("xmark", "Close this Split Pane", "closeSplitPane", true)
        case .pinnedExtension(let id):
            return shown?.pins.first { $0.id == id }.map { pinButton($0, dim: dim, hot: hot) }
        default: return nil
        }
        let glyph = FontIcon()
        glyph.glyph = WinGlyph.code(symbol)
        glyph.fontSize = 15
        glyph.foreground = dim
        let content: FrameworkElement
        if case .reload(let loading, _) = item {
            // One glyph for the bar's life, moved into each rebuilt button, so its clock keeps the load's start.
            reloadHost?.content = nil
            reloadIcon.show(key: shown?.pageKey ?? "", isLoading: loading, ignoresCache: shown?.ignoresCache ?? false,
                            developerMode: shown?.developerMode ?? false, ink: dim)
            content = reloadIcon.root
        } else if case .extensions = item {
            // Arc's squircle sliders, as on the address field (#1742).
            let icon = SiteControlsGlyphView(side: 17)
            icon.ink = dim
            if let shown, shown.boosted {
                // Brighter than the plain glyph, as Arc's boosted one.
                let colors = PeekLayout.BarColors(reported: shown.themeColor)
                icon.showBoosted(UI.color(colors.ink, alpha: UI.byte(colors.inkAlpha)))
            }
            slidersGlyph = icon
            content = icon.root
        } else {
            content = glyph
        }
        // Never disabled, which WinUI draws as a grey block: a dimmer glyph says it does nothing now.
        content.opacity = enabled ? 1 : 0.4
        let b = UI.button(content, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) {}
        if case .reload = item { reloadHost = b }
        if action == "reload", enabled, let duplicate = onReloadDuplicate {
            ReloadMenuController.watchMiddleButton(b, duplicate: duplicate)
        }
        // Back and Forward, held, list the tab's pages as a right-click does (#416, PressHold).
        let history: MenuFlyout? = switch item {
        case .back: menus?.back
        case .forward: menus?.forward
        default: nil
        }
        if history != nil { historyButtons.append(b) }
        b.click.addHandler { [weak self, weak b] _, _ in
            if action == "reload", enabled, ReloadMenuController.duplicates(self?.onReloadDuplicate) { return }
            let act: @MainActor () -> Void = { [weak self] in if enabled { self?.onAction(action) } }
            guard enabled, let history, let b else { return act() }
            PressHoldButton.press(act, hold: { [weak b] in if let b { PressHoldButton.show(history, at: b) } })
        }
        b.width = 37
        b.height = 26
        paint(b, hover: hot, ink: dim)
        let keys = WinKeyBindings.shared.action(action)?.primary.map { " (\($0.windowsDisplay))" } ?? ""
        ArcTip.set(b, name + keys)
        try? AutomationProperties.setName(b, name)
        if action == "siteControls" { sliders = b }
        if action == "translate" { translateButton = b }
        if action == "splitOptions" { splitOptions = b }
        switch item {
        case .back: b.contextFlyout = menus?.back
        case .forward: b.contextFlyout = menus?.forward
        case .reload(_, true): b.contextFlyout = reloadMenu ?? menus?.reload
        default: break
        }
        return b
    }

    /// A pinned extension, its 16 DIP icon (else the puzzle piece) on a 37 × 26 button: a click
    /// runs it as its Site Control Center tile does.
    private func pinButton(_ pin: Pin, dim: Brush, hot: Brush) -> Button {
        let content: UIElement
        if let icon = pin.icon {
            content = UI.image(icon, size: 16)
        } else {
            let piece = FontIcon()
            piece.glyph = WinGlyph.code("puzzlepiece.extension")
            piece.fontSize = 14
            piece.foreground = dim
            content = piece
        }
        let action = Self.pinAction + pin.id
        let b = UI.button(content, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in self?.onAction(action) }
        b.width = 37
        b.height = 26
        paint(b, hover: hot, ink: dim)
        ArcTip.set(b, pin.name)
        try? AutomationProperties.setName(b, pin.name)
        pinButtons[pin.id] = b
        return b
    }

    /// Arc's address menu (CraCore ToolbarAddressMenu): Copy URL, Capture…, Capture Full Page,
    /// Manage Extensions…, Show or Hide Full URL, Automatically Hide Toolbar, Hide Toolbar.
    private func addressMenu(showFullURL: Bool, autoHide: Bool) -> MenuFlyout {
        let menu = MenuFlyout()
        for row in ToolbarAddressMenu.rows(showFullURL: showFullURL, autoHide: autoHide) {
            switch row {
            case .command(let id, let title):
                menu.items.append(UI.menuItem(title, action: id) { [weak self] in self?.onAction(id) })
            case .fullURL(let showing):
                menu.items.append(UI.menuItem(showing ? "Hide Full URL" : "Show Full URL") { [weak self] in self?.onAction("toggleFullURL") })
            case .autoHide(let on):
                let hides = ToggleMenuFlyoutItem()
                hides.text = "Automatically Hide Toolbar"
                hides.isChecked = on
                hides.click.addHandler { [weak self] _, _ in self?.onAction("toggleAutoHideToolbar") }
                menu.items.append(hides)
            case .separator:
                menu.items.append(MenuFlyoutSeparator())
            }
        }
        return menu
    }

    /// The hover and press fill, keeping the content's own colour (WinUI's default turns it white).
    private func paint(_ b: Button, hover: Brush, ink: Brush) {
        for key in ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed"] { _ = b.resources.insert(key, hover) }
        for key in ["ButtonForegroundPointerOver", "ButtonForegroundPressed"] { _ = b.resources.insert(key, ink) }
    }

    private func brush(_ c: RGB, alpha: Double = 1) -> SolidColorBrush {
        UI.brush(UI.byte(c.r), UI.byte(c.g), UI.byte(c.b),
                 alpha: UI.byte(alpha))
    }
}
