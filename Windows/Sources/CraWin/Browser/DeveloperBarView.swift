import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinSDK
import WinUI

/// Arc's Developer Mode bar over the page (the Mac's PaneToolbarView with kind `.developer`,
/// GitHub #42, #88): the full URL in monospace, edited in place on a click, then Copy URL | Console,
/// Network, Inspect | Split View, on the space's colour under faint stripes. CraCore's
/// ToolbarComposition decides the buttons and SpaceTheme.developerBar the colours. HostWindow
/// shows it in its strip over the page area.
@MainActor
final class DeveloperBarView {
    /// Arc's developer bar is 40 pt (CraMetrics.developerToolbarHeight).
    static let height = 40.0

    /// An address typed into the field and committed with Return.
    var onCommit: (String) -> Void = { _ in }
    /// An action by its id, as the command bar runs them: "copyURL", "jsConsole", "networkPanel",
    /// "inspectElement", "addSplitView".
    var onAction: (String) -> Void = { _ in }
    /// The field gave up the keyboard (Return or Escape): it goes back to the page.
    var onEditEnded: () -> Void = {}
    /// A key the bar doesn't use itself: Cra's shortcuts.
    var onKey: (KeyPress) -> Bool = { _ in false }
    /// The tab switcher is up: every key is its, through `onKey`.
    var switcherIsOpen: () -> Bool = { false }
    /// Arc's first edit of the address (#1736): the text and its caret (UTF-16 offset) go to the
    /// suggestions over the bar, which edit it from there. `developerPanelClosed` says how that ended.
    var onSuggest: (String, Int) -> Void = { _, _ in }

    let root = Grid()
    private let stripes = Canvas()
    private let veil = Border()
    private let hairline = Border()
    private let content = Grid()
    /// The glyph before the URL, a button of its own that opens the Site Control Center (#1731).
    private let glyphButton = Button()
    private let glyphIcon = FontIcon()
    /// Arc's red crossed-out lock over http off this computer: a slash across the lock (#1731).
    private let slash = WinUI.Path()
    private let slashGap = WinUI.Path()
    private var glyph: DeveloperBarAddress.Glyph = .info
    private let field = TextBox()
    private var buttons: [String: Button] = [:]
    private var icons: [FontIcon] = []
    private var dividers: [Border] = []
    private var url = ""
    private var theme: SpaceTheme?
    private var stripeSize = (width: 0.0, height: 0.0)
    private var editing = false
    /// The tab the bar shows, and what an edit left on the bar when the keys went elsewhere (#1736).
    private var tabID: UUID?
    private(set) var draft: DeveloperAddressEdit.Draft?
    /// The text the field started the edit with: the first edit that changes it opens the suggestions.
    private var editStart = ""
    /// The edit went on in the suggestions over the bar: the field keeps their text until they close.
    private var handedOff = false
    /// Ctrl+L or code asked for the edit (not a click): the whole address is selected, as before.
    private var selectsAllOnFocus = false
    /// How an edit in the field ended: Return and Escape say so before the field lets go.
    private var ending: DeveloperAddressEdit.Ending = .blur

    init() {
        build()
    }

    var isEditing: Bool { editing }

    /// The tab's address and the space's colours. Another tab, or this one somewhere else, drops
    /// what an edit left on the bar (#1736).
    func show(url: String, tabID: UUID?, theme: SpaceTheme) {
        self.url = url
        self.tabID = tabID
        draft = DeveloperAddressEdit.kept(draft, tabID: tabID, url: url)
        if !editing, !handedOff, field.text != shownText { setText(shownText) }
        let glyph = DeveloperBarAddress.glyph(url: url)
        if glyph != self.glyph || glyphIcon.glyph.isEmpty {
            self.glyph = glyph
            showGlyph()
        }
        guard theme != self.theme else { return }
        self.theme = theme
        apply(theme)
    }

    /// What the bar reads at rest: an edit left on it, or the address as people read it (#1148).
    private var shownText: String { draft?.text ?? IDNDisplay.url(url) }

    /// The field takes the keyboard with the whole URL selected (Arc's ContentPanelTextField).
    func beginEditing() {
        selectsAllOnFocus = true
        _ = try? field.focus(.programmatic)
        try? field.selectAll()
    }

    /// The suggestions over the bar closed (#1736): a pick loads (the bar then shows the new
    /// address), Escape puts the address back, and a click away keeps what was typed on the bar.
    func developerPanelClosed(_ ending: DeveloperAddressEdit.Ending, text: String) {
        guard handedOff else { return }
        handedOff = false
        veil.visibility = editing ? .visible : .collapsed
        draft = DeveloperAddressEdit.draft(after: ending, text: text, tabID: tabID, url: url, shownURL: IDNDisplay.url(url))
        setText(shownText)
    }

    /// Whether the suggestions over the bar are editing its address.
    var isHandedOff: Bool { handedOff }

    /// The glyph before the URL: the Site Control Center hangs from it (#1731).
    var siteButton: Button { glyphButton }

    // MARK: Build

    private func build() {
        root.height = Self.height
        stripes.isHitTestVisible = false
        veil.isHitTestVisible = false
        veil.visibility = .collapsed
        veil.background = UI.brush(255, 255, 255, alpha: 23)  // Arc lifts the bar ~9 % while editing
        hairline.isHitTestVisible = false
        hairline.height = 1
        hairline.verticalAlignment = .bottom
        hairline.background = UI.brush(255, 255, 255, alpha: 26)  // white 10 %
        root.sizeChanged.addHandler { [weak self] _, _ in self?.drawStripes() }

        // From the Mac's layout (Arc 1.170, #88, #1295): 8 pt, the address, 7 pt, Copy, 14, a rule, 13,
        // Capture Window, Capture, 8, a rule, 8, Console, Network, Inspect, 7, a rule, 8, Split View, 6 pt from the edge.
        let columns: [GridLength] = [UI.pixels(8), UI.star, UI.pixels(7), UI.auto, UI.pixels(14), UI.pixels(1), UI.pixels(13),
                                     UI.auto, UI.auto, UI.pixels(8), UI.pixels(1), UI.pixels(8),
                                     UI.auto, UI.auto, UI.auto, UI.pixels(7), UI.pixels(1), UI.pixels(8), UI.auto, UI.pixels(6)]
        for width in columns { content.columnDefinitions.append(UI.column(width)) }

        // The glyph's 28 pt box (Arc's hover, #1731) centred where the 14 pt glyph was, 13 pt in, then
        // the URL 32 pt in.
        let address = Grid()
        for width in [UI.pixels(28), UI.pixels(5), UI.star, UI.pixels(6)] { address.columnDefinitions.append(UI.column(width)) }
        address.height = 28
        address.margin = Thickness(left: -1, top: 0, right: 0, bottom: 0)
        address.verticalAlignment = .center
        buildGlyph()
        address.children.append(glyphButton)
        try? Grid.setColumn(glyphButton, 0)
        field.fontFamily = FontFamily("Cascadia Mono, Consolas")
        field.fontSize = DeveloperBarAddress.urlFontSize
        field.minHeight = 0
        field.padding = Thickness(left: 0, top: 4, right: 0, bottom: 4)
        field.verticalAlignment = .center
        field.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        field.background = UI.clear
        field.isSpellCheckEnabled = false
        field.isTextPredictionEnabled = false
        field.isReadOnly = true  // until it takes the keyboard (editingChanged)
        try? AutomationProperties.setName(field, L10n.tr("Address"))
        for key in ["TextControlBackgroundFocused", "TextControlBackgroundPointerOver", "TextControlBorderBrushFocused",
                    "TextControlBorderBrushPointerOver", "TextControlBackground", "TextControlBorderBrush"] {
            _ = field.resources.insert(key, UI.clear)
        }
        field.gotFocus.addHandler { [weak self] _, _ in self?.editingChanged(true) }
        field.lostFocus.addHandler { [weak self] _, _ in self?.editingChanged(false) }
        field.textChanged.addHandler { [weak self] _, _ in self?.textEdited() }
        field.previewKeyDown.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            let key = KeyPress(keyCode: Int32(truncatingIfNeeded: args.key.rawValue), control: GetKeyState(0x11) < 0,
                               shift: GetKeyState(0x10) < 0, alt: GetKeyState(0x12) < 0)
            // The tab switcher's keys, while it is up too: Escape puts it away, not the edit.
            if self.switcherIsOpen() || WindowsFieldKeys.goesToShortcutsFirst(virtualKey: key.keyCode, control: key.control) {
                _ = self.onKey(key)
                args.handled = true
                return
            }
            switch key.keyCode {
            case 0x0D:  // Return
                let typed = self.field.text.trimmingCharacters(in: .whitespacesAndNewlines)
                self.endEditing(.commit)
                if !typed.isEmpty { self.onCommit(typed) }
            case 0x1B:  // Escape
                self.endEditing(.cancel)
            default:
                return
            }
            args.handled = true
        }
        address.children.append(field)
        try? Grid.setColumn(field, 2)
        content.children.append(address)
        try? Grid.setColumn(address, 1)

        let bar = ToolbarComposition(kind: .developer, inSplit: false, sidebarVisible: true, focusedPane: true, canGoBack: false,
                                     canGoForward: false, isLoading: false, pinnedExtensions: [])
        // copy · divider · Capture Window, Capture · divider · Console, Network, Inspect, then the right
        // end (Split View), each in its column above; Arc's last rule only when something follows Inspect.
        for item in bar.right {
            let element: FrameworkElement, column: Int32
            switch item {
            case .copyURL: (element, column) = (glyph("link", "copyURL", tip: "Copy URL", width: 28), 3)
            case .divider: (element, column) = (divider(), 5)
            case .captureWindow: (element, column) = (glyph("photo", "capturePortrait", tip: "Capture in Portrait Mode", width: 28), 7)
            case .capture: (element, column) = (glyph("camera", "capturePage", tip: "Capture", width: 28), 8)
            case .secondDivider: (element, column) = (divider(), 10)
            case .console: (element, column) = (glyph("terminal", "jsConsole", tip: "Toggle Console", width: 28), 12)
            case .network: (element, column) = (glyph("globe", "networkPanel", tip: "Toggle Network Panel", width: 28), 13)
            case .inspect: (element, column) = (glyph("scope", "inspectElement", tip: "Inspect Element", width: 28), 14)
            case .addSplit: (element, column) = (glyph("square.split.2x1", "addSplitView", tip: "Add Split View", width: 34, size: 16), 18)
            default: continue
            }
            content.children.append(element)
            try? Grid.setColumn(element, column)
        }
        if bar.right.last != .inspect {
            let rule = divider()
            content.children.append(rule)
            try? Grid.setColumn(rule, 16)
        }

        // Cra's shortcuts while the field has the keyboard (the page reports its own).
        root.keyDown.addHandler { [weak self] _, args in
            guard let self, let args, !args.handled else { return }
            let key = KeyPress(keyCode: Int32(truncatingIfNeeded: args.key.rawValue), control: GetKeyState(0x11) < 0,
                               shift: GetKeyState(0x10) < 0, alt: GetKeyState(0x12) < 0)
            if self.onKey(key) { args.handled = true }
        }

        for part in [stripes, veil, content, hairline] as [FrameworkElement] { root.children.append(part) }
    }

    /// A 28 pt box (34 for Split View) with its glyph, Arc's 6 pt corners, white 8 % on hover.
    private func glyph(_ symbol: String, _ action: String, tip: String, width: Double, size: Double = 13) -> Button {
        let icon = FontIcon()
        icon.glyph = WinGlyph.code(symbol)
        icon.fontSize = size
        icons.append(icon)
        let b = UI.button(icon, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in self?.onAction(action) }
        b.width = width
        b.height = 28
        b.verticalAlignment = .center
        b.cornerRadius = CornerRadius(topLeft: 6, topRight: 6, bottomRight: 6, bottomLeft: 6)
        _ = b.resources.insert("ButtonBackgroundPointerOver", UI.brush(255, 255, 255, alpha: 20))
        _ = b.resources.insert("ButtonBackgroundPressed", UI.brush(255, 255, 255, alpha: 31))
        let keys = WinKeyBindings.shared.action(action)?.primary.map { " (\($0.windowsDisplay))" } ?? ""
        ArcTip.set(b, tip + keys)
        try? AutomationProperties.setName(b, tip)
        buttons[action] = b
        return b
    }

    /// The glyph's button: Arc's 14 pt glyph in a 28 pt box with the bar's hover, which opens the
    /// Site Control Center as Arc's does (#942, #1731). No tooltip: Arc shows none over the address.
    private func buildGlyph() {
        glyphIcon.fontSize = DeveloperBarAddress.glyphPointSize
        glyphIcon.verticalAlignment = .center
        glyphIcon.horizontalAlignment = .center
        glyphIcon.isHitTestVisible = false
        // The slash over the lock, with a gap of the bar's colour on its far side (SF's lock.slash).
        for (path, thickness) in [(slashGap, 4.0), (slash, 1.6)] {
            let figure = PathFigure()
            figure.startPoint = WindowsFoundation.Point(x: 1, y: 1)
            let segments = PathSegmentCollection()
            let line = LineSegment()
            line.point = WindowsFoundation.Point(x: 15, y: 15)
            segments.append(line)
            figure.segments = segments
            let figures = PathFigureCollection()
            figures.append(figure)
            let geometry = PathGeometry()
            geometry.figures = figures
            path.data = geometry
            path.strokeThickness = thickness
            path.width = 16
            path.height = 16
            path.horizontalAlignment = .center
            path.verticalAlignment = .center
            path.isHitTestVisible = false
            path.visibility = .collapsed
        }
        let face = Grid()
        for part in [glyphIcon, slashGap, slash] as [FrameworkElement] { face.children.append(part) }
        glyphButton.content = face
        glyphButton.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        glyphButton.width = DeveloperBarAddress.glyphHoverBox
        glyphButton.height = DeveloperBarAddress.glyphHoverBox
        glyphButton.minWidth = 0
        glyphButton.minHeight = 0
        glyphButton.verticalAlignment = .center
        glyphButton.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        glyphButton.background = UI.clear
        glyphButton.cornerRadius = CornerRadius(topLeft: 6, topRight: 6, bottomRight: 6, bottomLeft: 6)
        _ = glyphButton.resources.insert("ButtonBackgroundPointerOver", UI.brush(255, 255, 255, alpha: 20))
        _ = glyphButton.resources.insert("ButtonBackgroundPressed", UI.brush(255, 255, 255, alpha: 31))
        for key in ["ButtonBackground", "ButtonBorderBrush", "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed"] {
            _ = glyphButton.resources.insert(key, UI.clear)
        }
        glyphButton.clickMode = .press  // as UI.button: a press from the page still lands
        glyphButton.click.addHandler { [weak self] _, _ in self?.onAction("siteControls") }
        try? AutomationProperties.setName(glyphButton, "Site Controls")
        showGlyph()
    }

    /// Arc's lock over https, its red crossed-out lock over http off this computer, an "i" over
    /// this computer's own addresses and anything else (DeveloperBarAddress, #1731).
    private func showGlyph() {
        switch glyph {
        case .info:
            glyphIcon.fontFamily = FontFamily("Segoe UI")
            glyphIcon.fontWeight = UWP.FontWeight(weight: 700)
            glyphIcon.glyph = "i"
        case .lock, .insecure:
            glyphIcon.fontFamily = FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            glyphIcon.fontWeight = UWP.FontWeight(weight: 400)
            glyphIcon.glyph = WinGlyph.code("lock.fill")
        }
        let insecure = glyph == .insecure
        slash.visibility = insecure ? .visible : .collapsed
        slashGap.visibility = insecure ? .visible : .collapsed
        if let theme { colourGlyph(theme) }
    }

    private func colourGlyph(_ theme: SpaceTheme) {
        let red = DeveloperBarAddress.insecureRed
        let ink = glyph == .insecure ? red : theme.developerSecondary
        let brush = UI.brush(UI.byte(ink.r), UI.byte(ink.g), UI.byte(ink.b))
        glyphIcon.foreground = brush
        slash.stroke = brush
        let fill = theme.developerBar
        slashGap.stroke = UI.brush(UI.byte(fill.r), UI.byte(fill.g), UI.byte(fill.b))
        _ = glyphButton.resources.insert("ButtonForegroundPointerOver", brush)
        _ = glyphButton.resources.insert("ButtonForegroundPressed", brush)
    }

    private func divider() -> Border {
        let d = Border()
        d.width = 1
        d.height = 14
        d.verticalAlignment = .center
        dividers.append(d)
        return d
    }

    // MARK: Colours

    private func apply(_ theme: SpaceTheme) {
        root.requestedTheme = .dark
        let fill = theme.developerBar, ink = theme.developerInk, secondary = theme.developerSecondary
        func brush(_ c: RGB, alpha: UInt8 = 255) -> SolidColorBrush {
            UI.brush(UI.byte(c.r), UI.byte(c.g), UI.byte(c.b), alpha: alpha)
        }
        root.background = brush(fill)
        let inkBrush = brush(ink)
        colourGlyph(theme)
        for icon in icons { icon.foreground = inkBrush }
        for b in buttons.values {
            _ = b.resources.insert("ButtonForegroundPointerOver", inkBrush)
            _ = b.resources.insert("ButtonForegroundPressed", inkBrush)
        }
        field.foreground = inkBrush
        for key in ["TextControlForeground", "TextControlForegroundFocused", "TextControlForegroundPointerOver"] {
            _ = field.resources.insert(key, inkBrush)
        }
        field.selectionHighlightColor = brush(secondary, alpha: 153)  // 60 %
        for d in dividers { d.background = brush(secondary, alpha: 115) }  // 45 %
    }

    /// Arc's stripes (CraCore's DeveloperStripes) for the bar's size.
    private func drawStripes() {
        let size = (width: root.actualWidth, height: root.actualHeight)
        guard size != stripeSize else { return }
        stripeSize = size
        stripes.children.clear()
        let fill = UI.brush(255, 255, 255, alpha: UI.byte(DeveloperStripes.whiteAlpha))
        // One path, a closed figure per band (the projection has Path, not Polygon).
        let figures = PathFigureCollection()
        for band in DeveloperStripes.bands(width: size.width, height: size.height) {
            guard let first = band.first else { continue }
            let figure = PathFigure()
            figure.startPoint = WindowsFoundation.Point(x: Float(first.x), y: Float(first.y))
            figure.isClosed = true
            figure.isFilled = true
            let segments = PathSegmentCollection()
            for p in band.dropFirst() {
                let line = LineSegment()
                line.point = WindowsFoundation.Point(x: Float(p.x), y: Float(p.y))
                segments.append(line)
            }
            figure.segments = segments
            figures.append(figure)
        }
        let geometry = PathGeometry()
        geometry.figures = figures
        let shape = WinUI.Path()
        shape.data = geometry
        shape.fill = fill
        stripes.children.append(shape)
    }

    // MARK: Editing

    private func editingChanged(_ focused: Bool) {
        editing = focused
        veil.visibility = focused || handedOff ? .visible : .collapsed
        // A click on the page takes Win32 focus but leaves XAML's on the field, which then keeps
        // its clear button and selection. Read-only drops the button; the selection goes below.
        field.isReadOnly = !focused
        if focused {
            editStart = field.text
            ending = .blur
            // A click leaves the caret where it landed, as Arc's does (#1736); Ctrl+L selects it all.
            guard selectsAllOnFocus else { return }
            selectsAllOnFocus = false
            _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [weak self] in
                guard let self, self.editing else { return }
                try? self.field.selectAll()
            }
        } else {
            selectsAllOnFocus = false
            try? field.select(0, 0)
            // The suggestions edit it now: the field shows their text until they close.
            guard !handedOff else { return }
            // Clicked away: Arc keeps an edit on the bar; Escape, Return or another tab don't (#1736).
            draft = DeveloperAddressEdit.draft(after: ending, text: field.text, tabID: tabID, url: url, shownURL: IDNDisplay.url(url))
            ending = .blur
            if field.text != shownText { setText(shownText) }
        }
    }

    /// The first edit that changes the address hands it to the suggestions over the bar, the caret
    /// where it was (DeveloperAddressEdit.opensSuggestions, #1736).
    private func textEdited() {
        guard editing, !handedOff, !field.isReadOnly,
              DeveloperAddressEdit.opensSuggestions(text: field.text, startedWith: editStart) else { return }
        let text = field.text, caret = Int(field.selectionStart)
        handedOff = true
        veil.visibility = .visible
        resignEditing()
        onSuggest(text, caret)
    }

    /// The field lets go of the keyboard inside the bar too. Handing Win32 focus to the page alone
    /// leaves XAML's focus on the field (no LostFocus): its clear button and selection would stay,
    /// and the next click on it would not select the address.
    func resignEditing() {
        guard editing else { return }
        _ = try? buttons["copyURL"]?.focus(.pointer)  // pointer: no focus rectangle after Return or Escape
        if editing { editingChanged(false) }
    }

    /// The bar shows another tab or kind of page while the field edits: the edit goes (Arc).
    func cancelEditing() {
        ending = .cancel
        resignEditing()
        ending = .blur
    }

    private func endEditing(_ how: DeveloperAddressEdit.Ending) {
        ending = how
        resignEditing()
        ending = .blur
        onEditEnded()
    }

    private func setText(_ text: String) {
        field.text = text
    }
}
