import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinSDK
import WinUI

/// Cra's home page on Windows (CraCore HomePage; the Mac's HomePageView and RiseHomeView): what a card with nothing to
/// show draws with Settings ▸ General ▸ New tab opens ▸ Home Page. The Cra mark in the space's tones over Rise's search
/// bar, its row of buttons, and under it the sites added with Add Website…. The bar is the window's own command bar at
/// rest: a click, Return or a key opens the real bar on it, field over field (BrowserWindow places it on `boxOnCard`), so
/// it searches, switches tabs and runs commands as the bar does. Right-click the page for its switches.
@MainActor
final class HomePageView {
    /// What the page shows, as the window gathers it (BrowserWindow.syncHomePage).
    struct Model: Equatable {
        /// Dark text on a light ground (HomePage.drawsLight).
        var light = true
        /// The card's colour under the page.
        var fill = RGB(1, 1, 1)
        /// The space's colour, which the mark takes its tones from.
        var accent = RGB(0.25, 0.43, 0.96)
        /// All of the space's colours, which the first-time light takes.
        var palette: [RGB] = []
        var sites: [FrequentSites.Site] = []
        var choices = HomePageChoices()
        /// Sites for This Space Only is ticked: the row is the space's own (#1920), and `choices` holds that row.
        var ownSites = false
        /// "Good afternoon", shown over the mark while the greeting is switched on.
        var greeting = ""
        /// The space's emoji and name under the greeting.
        var spaceTitle = ""
        /// An incognito or Blank Window: no sites, no Default Browser bar.
        var isPrivate = false
        /// What's New's version while its line shows (HomeWhatsNew.version, switched on); nil for none.
        var whatsNewVersion: String?
        /// The Default Browser bar at the page's foot (HomeDefaultBrowser.bar).
        var defaultBar: HomeDefaultBrowser.Bar = .none
        /// The shortcut tip at the foot (HomeTips), while the bar doesn't take it.
        var tip: Tip?
        /// What's drawn behind the page (#1684): nil for the theme's card, as before.
        var background: HomeBackgroundLayer.Source?
        /// The space's background as saved, for the corner button's Background menu.
        var backgroundChoice: HomeBackground?
        /// What the space's colour as text reads on (HomePage.readableAccent): the card's colour, or a background's
        /// mean under its veil. Set by the page itself.
        var textGround: RGB?
    }

    /// The shortcut tip: its key caps (Ctrl, Shift, T) and what it does.
    struct Tip: Equatable {
        var keys: [String]
        var text: String
    }

    /// What a click on the page asks the window for (the Mac's HomeExtraAction, the parts this page has).
    enum Action {
        case toggle(HomeExtra)
        case addWebsite(url: String, name: String)
        case editSite(FrequentSites.Site, url: String, name: String)
        case removeSite(FrequentSites.Site)
        case moveSite(String, Int)
        /// The row dragged into this order (hosts, left to right).
        case reorder([String])
        /// Sites for This Space Only in the page's menu (#1920).
        case ownSites
        /// What's New's See What's New, and its × for that version.
        case whatsNew, dismissWhatsNew(String)
        /// The Default Browser bar: Set Cra as Default, Try It for a Week, its ×; at the week's end Keep Cra, or go back.
        case setDefault, tryDefault, dismissDefault, keepDefault, switchBack
        /// The corner button: Edit Theme…, a Background kind, Choose a Picture….
        case editTheme
        case background(HomeBackground.Kind)
        case chooseBackgroundPicture
    }

    let root = Grid()
    /// The search was asked for: a click on the bar, Return or Go.
    var onSearch: () -> Void = {}
    /// The mic: dictate into the search.
    var onDictate: () -> Void = {}
    /// Text typed while the page had the keys: the search opens with it.
    var onType: (String) -> Void = { _ in }
    /// A key the page doesn't use: the window's shortcuts. True when one ran.
    var onKey: (KeyPress) -> Bool = { _ in false }
    /// A site was clicked; `behind`: Ctrl held, or Open in New Tab.
    var onOpen: (FrequentSites.Site, _ behind: Bool) -> Void = { _, _ in }
    var onAction: (Action) -> Void = { _ in }
    /// The window's other tabs for "Open a tab or file" (id, title, favicon key).
    var otherTabs: () -> [(id: UUID, title: String, iconKey: String?)] = { [] }
    var onSwitchTab: (UUID) -> Void = { _ in }
    var onOpenFile: () -> Void = {}
    /// Add Website… and Edit… ask for an address and a name over the window.
    var askSite: (_ title: String, _ button: String, _ url: String, _ name: String, _ done: @escaping (String, String) -> Void) -> Void = { _, _, _, _, _ in }

    private(set) var model = Model()
    /// The model as the window gave it; a background's look (HomeBackground.look) takes over its light and text ground.
    private var given = Model()
    /// What's behind the page when its space has a background (#1684), under everything else.
    let background = HomeBackgroundLayer()
    /// The corner button (the Mac's themeButton, "Customize New Tab"): Edit Theme…, Background, then the page's switches.
    private let cornerButton = Button()
    private let cornerGlyph = FontIcon()
    private let cornerMenu = MenuFlyout()
    private var styled = false
    private var size = (width: 0.0, height: 0.0)
    /// The bar's frame in the card, in DIPs (top-left origin): where the command bar opens.
    private(set) var boxOnCard = CGRect.zero

    private let markCanvas = Canvas()
    private var markPaths: [WinUI.Path] = []
    /// The first-time light, and what moves as the page comes in: the mark's segments, the sites, the extras.
    private let light = HomeLightLayer()
    private var markTurns: [CompositeTransform] = []
    private var tileMoves: [CompositeTransform] = []
    private var extraMoves: [CompositeTransform] = []
    /// The intro playing: when it was asked for, and its time 0 once the light's first frame is on the page.
    private var intro: (asked: Double, start: Double?)?
    private var introTimer: WinAppSDK.DispatcherQueueTimer?
    /// A press on a site, a click until it moves (CraCore HomeSiteDrag).
    private var press: SitePress?
    private var pressTimer: WinAppSDK.DispatcherQueueTimer?
    private let greetingLabel = TextBlock()
    private let spaceLabel = TextBlock()
    private let bar = Border()
    private let barGrid = Grid()
    private let fieldArea = Grid()
    private let glyph = FontIcon()
    private let placeholder = TextBlock()
    private let divider = Border()
    private let chip = Button()
    private let chipLabel = TextBlock()
    private let chipArrow = FontIcon()
    private let go = Button()
    private let goLabel = TextBlock()
    private let mic = Button()
    private let micGlyph = FontIcon()
    private let chipMenu = MenuFlyout()
    private let pageMenu = MenuFlyout()
    private var tiles: [Button] = []
    /// The tiles' own layer, under the bar, so they can be built again without touching the rest.
    private let tilesLayer = Grid()
    /// What's New's line under the search (the Mac's HomeNoteLine): a sparkle, "Cra 0.1.71 is here", See What's New in
    /// the space's colour, and a faint ×. No box: it reads as the page's own line.
    private let whatsNewLine = StackPanel()
    private let whatsNewIcon = TextBlock()
    private let whatsNewLabel = TextBlock()
    private let whatsNewLink = Button()
    private let whatsNewLinkLabel = TextBlock()
    private let whatsNewClose = Button()
    private let whatsNewCloseGlyph = FontIcon()
    /// The Default Browser bar at the foot (the Mac's HomeDefaultBar): the mark and a line, the quiet button outlined and
    /// the main one filled like Go, then ×.
    private let defaultBar = StackPanel()
    private let defaultMark = Border()
    private let defaultLabel = TextBlock()
    private let defaultSecondary = Button()
    private let defaultSecondaryLabel = TextBlock()
    private let defaultPrimary = Button()
    private let defaultPrimaryLabel = TextBlock()
    private let defaultClose = Button()
    private let defaultCloseGlyph = FontIcon()
    /// The shortcut tip at the foot (the Mac's HomeTipView): key caps, then what it does.
    private let tipRow = StackPanel()
    private static let footInset: CGFloat = 18 + 32 + 10
    /// WinRT wrappers made in Swift live only while Swift holds them (winrt-weak-wrappers).
    private var kept: [AnyObject] = []

    init() {
        build()
    }

    // MARK: Showing

    /// The page for `model` in a card `width` × `height` DIPs.
    func show(_ model: Model, width: Double, height: Double, scale: Double) {
        given = model
        background.show(model.background, width: width, height: height, scale: scale)
        apply(width: width, height: height)
    }

    /// `given` drawn, on the background's look while one is drawn, else the theme's.
    private func apply(width: Double, height: Double) {
        var model = given
        if let look = background.look {
            model.light = look.light
            model.textGround = RGB(look.ground.r, look.ground.g, look.ground.b)
        }
        let sitesChanged = model.sites != self.model.sites || model.light != self.model.light
        let restyle = model != self.model || !styled
        styled = true
        self.model = model
        if restyle { style() }
        if sitesChanged || tiles.count != model.sites.count { buildTiles() }
        if size.width != width || size.height != height || restyle {
            size = (width, height)
            layout()
        }
    }

    /// The keys to the page, so typing starts the search.
    func focus() {
        _ = try? root.focus(.programmatic)
    }

    // MARK: Building

    private func build() {
        root.isTabStop = true
        root.children.append(background.root)
        background.onLook = { [weak self] in
            guard let self, self.styled else { return }
            self.apply(width: self.size.width, height: self.size.height)
        }
        root.children.append(light.root)
        root.children.append(tilesLayer)
        try? AutomationProperties.setName(root, "Home page")
        for t in [greetingLabel, spaceLabel] {
            t.horizontalAlignment = .left
            t.verticalAlignment = .top
            t.textAlignment = .center
            t.textTrimming = .characterEllipsis
            root.children.append(t)
        }
        greetingLabel.fontSize = 26
        greetingLabel.fontWeight = UWP.FontWeight(weight: 600)
        spaceLabel.fontSize = 13
        spaceLabel.fontWeight = UWP.FontWeight(weight: 500)

        markCanvas.horizontalAlignment = .left
        markCanvas.verticalAlignment = .top
        // The higher a segment, the further back, as the brand file stacks them.
        for _ in HomeMark.segments {
            let p = WinUI.Path()
            p.strokeStartLineCap = .round
            p.strokeEndLineCap = .round
            let turn = CompositeTransform()
            p.renderTransform = turn
            markTurns.append(turn)
            markPaths.append(p)
        }
        // A click on the mark plays the intro again.
        markCanvas.background = UI.clear
        markCanvas.pointerPressed.addHandler { [weak self] _, args in
            guard let self, let args, let point = try? args.getCurrentPoint(self.markCanvas),
                  args.pointer?.pointerDeviceType != .mouse || point.properties?.isLeftButtonPressed == true else { return }
            self.appear(first: true)
        }
        for p in markPaths.reversed() { markCanvas.children.append(p) }
        root.children.append(markCanvas)

        // Rise's bar: the field row, a divider, the buttons.
        bar.horizontalAlignment = .left
        bar.verticalAlignment = .top
        let r = Double(RiseLayout.barRadius)
        bar.cornerRadius = CornerRadius(topLeft: r, topRight: r, bottomRight: r, bottomLeft: r)
        bar.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        bar.child = barGrid
        root.children.append(bar)

        fieldArea.height = 60
        fieldArea.verticalAlignment = .top
        fieldArea.background = UI.clear
        glyph.glyph = "\u{E721}"
        glyph.fontSize = 17
        glyph.horizontalAlignment = .left
        glyph.verticalAlignment = .center
        glyph.margin = Thickness(left: 18, top: 0, right: 0, bottom: 0)
        fieldArea.children.append(glyph)
        placeholder.text = "Search or enter address"
        placeholder.fontSize = 17
        placeholder.fontWeight = UWP.FontWeight(weight: 500)
        placeholder.textTrimming = .characterEllipsis
        placeholder.verticalAlignment = .center
        placeholder.margin = Thickness(left: 46, top: 0, right: 18, bottom: 0)
        fieldArea.children.append(placeholder)
        fieldArea.pointerPressed.addHandler { [weak self] _, args in
            args?.handled = true
            self?.onSearch()
        }
        barGrid.children.append(fieldArea)

        divider.height = 1
        divider.verticalAlignment = .top
        divider.margin = Thickness(left: 16, top: 59.5, right: 16, bottom: 0)
        barGrid.children.append(divider)

        // "Open a tab or file": the window's other tabs, then Open File….
        let chipContent = StackPanel()
        chipContent.orientation = .horizontal
        chipContent.spacing = 6
        chipLabel.text = "Open a tab or file"
        chipLabel.fontSize = 13
        chipLabel.fontWeight = UWP.FontWeight(weight: 500)
        chipLabel.verticalAlignment = .center
        chipArrow.glyph = "\u{E70D}"
        chipArrow.fontSize = 10
        chipArrow.verticalAlignment = .center
        chipContent.children.append(chipLabel)
        chipContent.children.append(chipArrow)
        style(button: chip, content: chipContent)
        chip.horizontalAlignment = .left
        chip.margin = Thickness(left: Double(RiseLayout.buttonInsets.left), top: 0, right: 0, bottom: Double(RiseLayout.dividerGap))
        chipMenu.shouldConstrainToRootBounds = false
        chip.flyout = chipMenu
        chipMenu.opening.addHandler { [weak self] _, _ in self?.fillChipMenu() }
        try? AutomationProperties.setName(chip, L10n.tr("Open a tab or file"))
        barGrid.children.append(chip)

        goLabel.text = "Go"
        goLabel.fontSize = 13
        goLabel.fontWeight = UWP.FontWeight(weight: 600)
        goLabel.verticalAlignment = .center
        style(button: go, content: goLabel)
        go.minWidth = 64
        go.horizontalAlignment = .right
        go.horizontalContentAlignment = .center
        go.margin = Thickness(left: 0, top: 0, right: Double(RiseLayout.buttonInsets.right), bottom: Double(RiseLayout.dividerGap))
        go.click.addHandler { [weak self] _, _ in self?.onSearch() }
        barGrid.children.append(go)

        micGlyph.glyph = "\u{E720}"
        micGlyph.fontSize = 14
        style(button: mic, content: micGlyph)
        mic.width = 32
        mic.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        mic.horizontalAlignment = .right
        mic.horizontalContentAlignment = .center
        mic.margin = Thickness(left: 0, top: 0, right: Double(RiseLayout.buttonInsets.right + RiseLayout.buttonGap) + go.minWidth,
                               bottom: Double(RiseLayout.dividerGap))
        mic.click.addHandler { [weak self] _, _ in self?.onDictate() }
        ArcTip.set(mic, L10n.tr("Dictate"))
        try? AutomationProperties.setName(mic, L10n.tr("Dictate"))
        barGrid.children.append(mic)

        pageMenu.shouldConstrainToRootBounds = false
        pageMenu.opening.addHandler { [weak self] _, _ in self?.fillPageMenu() }
        root.contextFlyout = pageMenu

        root.keyDown.addHandler { [weak self] _, args in
            guard let self, let args, !args.handled else { return }
            let vk = Int32(truncatingIfNeeded: args.key.rawValue)
            let control = GetKeyState(0x11) < 0, alt = GetKeyState(0x12) < 0, shift = GetKeyState(0x10) < 0
            if vk == 0x0D, !control, !alt, !shift {
                args.handled = true
                self.onSearch()
                return
            }
            if self.onKey(KeyPress(keyCode: vk, control: control, shift: shift, alt: alt)) { args.handled = true }
        }
        root.characterReceived.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            let c = args.character
            guard GetKeyState(0x11) >= 0 || GetKeyState(0x12) < 0,  // Ctrl alone makes control characters; AltGr is both
                  c.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
                  !String(c).trimmingCharacters(in: .whitespaces).isEmpty else { return }
            args.handled = true
            self.onType(String(c))
        }
        kept += [chipContent, chipMenu, pageMenu]
        buildExtras()
    }

    /// The bar's buttons: 32 DIPs, 8 DIP corners (RiseLayout.buttonRadius), Cra's DialogButton in the bar's colours.
    private func style(button b: Button, content: UIElement) {
        b.content = content
        b.height = 32
        b.verticalAlignment = .bottom
        b.padding = Thickness(left: 12, top: 0, right: 12, bottom: 0)
        let r = Double(RiseLayout.buttonRadius)
        b.cornerRadius = CornerRadius(topLeft: r, topRight: r, bottomRight: r, bottomLeft: r)
        b.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
    }

    // MARK: Colours

    private var ink: RGB { model.light ? .black : .white }

    private func brush(_ c: RGB, _ alpha: Double) -> SolidColorBrush { UI.brush(c, alpha: UI.byte(alpha)) }

    private func style() {
        let light = model.light
        root.background = UI.brush(model.fill)
        root.requestedTheme = light ? .light : .dark
        greetingLabel.foreground = brush(ink, 0.85)
        spaceLabel.foreground = brush(ink, 0.5)
        // Arc's command bar: white on Light, a dark card a step under the page on Dark, with a hairline rim.
        let line = light ? brush(.black, 0.17) : brush(.white, 0.135)
        bar.background = light ? UI.brush(255, 255, 255) : UI.brush(25, 25, 25)
        bar.borderBrush = line
        divider.background = line
        glyph.foreground = brush(ink, 0.5)
        placeholder.foreground = brush(ink, light ? 0.4 : 0.53)
        // The chip outlined, Go filled in Dia's grey.
        chip.background = UI.clear
        chip.borderBrush = line
        chipLabel.foreground = brush(ink, 0.8)
        chipArrow.foreground = brush(ink, 0.5)
        go.background = light ? UI.brush("#EBEBEB") : brush(.white, 0.12)
        go.borderBrush = UI.clear
        goLabel.foreground = brush(ink, 0.85)
        mic.background = UI.clear
        mic.borderBrush = line
        micGlyph.foreground = brush(ink, 0.8)
        for b in [chip, go, mic] {
            _ = b.resources.insert("ButtonBackgroundPointerOver", brush(ink, 0.08))
            _ = b.resources.insert("ButtonBackgroundPressed", brush(ink, 0.14))
            _ = b.resources.insert("ButtonBorderBrushPointerOver", line)
        }
        for (path, color) in zip(markPaths, HomeMark.colors(accent: model.accent)) { path.stroke = UI.brush(color) }
        let greet = model.choices.greeting
        greetingLabel.text = model.greeting
        spaceLabel.text = model.spaceTitle
        greetingLabel.visibility = greet && !model.greeting.isEmpty ? .visible : .collapsed
        spaceLabel.visibility = greet && !model.spaceTitle.isEmpty ? .visible : .collapsed
        styleExtras()
    }

    // MARK: Layout

    private func place(_ e: FrameworkElement, _ f: CGRect) {
        e.margin = Thickness(left: Double(f.minX), top: Double(f.minY), right: 0, bottom: 0)
        e.width = max(0, Double(f.width))
        e.height = max(0, Double(f.height))
    }

    private func layout() {
        let w = CGFloat(size.width), h = CGFloat(size.height)
        guard w > 0, h > 0 else { return }
        var f = RiseLayout.barFrame(cardWidth: w, cardHeight: h)
        // A short card: the bar keeps its whole height on screen.
        if f.maxY > h - 8 { f.origin.y = max(8, h - 8 - f.height) }
        boxOnCard = f
        place(bar, f)
        // On a narrow bar the chip keeps its arrow and loses its words, then the mic goes.
        let row = RiseLayout.buttonRow(barWidth: f.width, chip: 150, scopes: [], mic: 32, go: CGFloat(go.minWidth), goMinimum: CGFloat(go.minWidth))
        chipLabel.visibility = row.chipCompact ? .collapsed : .visible
        mic.visibility = row.mic ? .visible : .collapsed

        // The mark over the bar, its foot clipped by nothing (Windows draws it whole, just above the bar).
        let markShows = HomeMark.shows(barTop: f.minY)
        markCanvas.visibility = markShows ? .visible : .collapsed
        let mf = HomeMark.frame(bar: f)
        place(markCanvas, mf)
        let s = mf.width / 64
        for (i, path) in markPaths.enumerated() {
            path.strokeThickness = Double(HomeMark.stroke * s)
            path.data = HomeMarkGlyph.geometry(HomeMark.polyline(i).map { CGPoint(x: $0.x * s, y: $0.y * s) })
            // Each turns about the circle's centre as it spins in.
            markTurns[i].centerX = Double(32 * s)
            markTurns[i].centerY = Double(32 * s)
        }

        // The greeting over the mark: the space's name, the greeting over it.
        let markTop = markShows ? mf.minY : f.minY
        let sh: CGFloat = spaceLabel.visibility == .visible ? 18 : 0
        let gh: CGFloat = 34
        let spaceY = markTop - 16 - sh
        place(spaceLabel, CGRect(x: 24, y: spaceY, width: max(0, w - 48), height: sh))
        place(greetingLabel, CGRect(x: 24, y: spaceY - (sh > 0 ? 2 : 0) - gh, width: max(0, w - 48), height: gh))
        if spaceY - gh < 8 {
            greetingLabel.visibility = .collapsed
            spaceLabel.visibility = .collapsed
        }

        endPress(keeping: true, later: true)
        let frames = RiseLayout.siteFrames(cardWidth: w, cardHeight: h, count: tiles.count)
        for (i, t) in tiles.enumerated() {
            t.visibility = i < frames.count ? .visible : .collapsed
            if i < frames.count { place(t, frames[i]) }
        }
        layoutExtras(bar: f, sitesBottom: frames.prefix(tiles.count).map(\.maxY).max())
        if intro != nil {
            placeLight()
            pose(at: introTime)
        }
    }

    // MARK: Sites

    /// A site: its icon on a rounded square, its name under it; a click opens it, a right-click offers the rest.
    private func buildTiles() {
        endPress(keeping: true, later: true)
        tilesLayer.children.clear()
        tiles = []
        tileMoves = []
        let light = model.light
        let row = model.sites.map(\.host)
        for site in model.sites.prefix(FrequentSites.limit) {
            let stack = StackPanel()
            stack.orientation = .vertical
            stack.spacing = 6
            stack.horizontalAlignment = .center
            let square = Border()
            let side = Double(HomePageLayout.tileSquare)
            square.width = side
            square.height = side
            square.cornerRadius = CornerRadius(topLeft: 14, topRight: 14, bottomRight: 14, bottomLeft: 14)
            square.background = brush(ink, light ? 0.05 : 0.08)
            square.horizontalAlignment = .center
            if let bitmap = Favicons.shared.bitmap(forKey: FaviconKey.sectionKey(for: site.url), onDark: !light) {
                let image = WinUI.Image()
                image.source = bitmap
                image.width = Double(HomePageLayout.tileIcon)
                image.height = Double(HomePageLayout.tileIcon)
                image.horizontalAlignment = .center
                image.verticalAlignment = .center
                square.child = image
            } else {
                let letter = UI.text(String(site.title.first ?? site.host.first ?? "?").uppercased(), size: 22, color: brush(ink, 0.6))
                letter.fontWeight = UWP.FontWeight(weight: 600)
                letter.horizontalAlignment = .center
                letter.verticalAlignment = .center
                square.child = letter
            }
            stack.children.append(square)
            let title = UI.text(site.title, size: 12, color: brush(ink, 0.75))
            title.horizontalAlignment = .center
            title.maxWidth = Double(RiseLayout.siteSize.width) - 4
            stack.children.append(title)
            let tile = UI.button(stack, padding: Thickness(left: 2, top: 6, right: 2, bottom: 2)) { [weak self] in
                self?.pressed(site)
            }
            let move = CompositeTransform()
            move.centerX = Double(RiseLayout.siteSize.width) / 2
            move.centerY = Double(RiseLayout.siteSize.height) / 2
            tile.renderTransform = move
            tileMoves.append(move)
            tile.horizontalAlignment = .left
            tile.verticalAlignment = .top
            tile.horizontalContentAlignment = .center
            tile.verticalContentAlignment = .top
            tile.cornerRadius = CornerRadius(topLeft: 12, topRight: 12, bottomRight: 12, bottomLeft: 12)
            _ = tile.resources.insert("ButtonBackgroundPointerOver", brush(ink, 0.06))
            _ = tile.resources.insert("ButtonBackgroundPressed", brush(ink, 0.1))
            tile.contextFlyout = siteMenu(site, row: row)
            ArcTip.set(tile, site.host)
            try? AutomationProperties.setName(tile, site.title)
            tiles.append(tile)
            tilesLayer.children.append(tile)
            kept += [stack, square]
        }
    }

    /// The Mac's site menu (HomeSiteControl.siteMenu) for an added site.
    private func siteMenu(_ site: FrequentSites.Site, row: [String]) -> MenuFlyout {
        let menu = MenuFlyout()
        menu.shouldConstrainToRootBounds = false
        menu.items.append(UI.menuItem(L10n.tr("Open in New Tab")) { [weak self] in self?.onOpen(site, true) })
        menu.items.append(UI.menuItem(L10n.tr("Copy Link")) { _ = WinShell.copy(site.url) })
        menu.items.append(MenuFlyoutSeparator())
        menu.items.append(UI.menuItem(L10n.tr("Edit…")) { [weak self] in
            self?.askSite("Edit Website", "Save", site.url, site.title) { url, name in
                self?.onAction(.editSite(site, url: url, name: name))
            }
        })
        let left = UI.menuItem(L10n.tr("Move Left")) { [weak self] in self?.onAction(.moveSite(site.host, -1)) }
        left.isEnabled = HomeSites.move(site.host, by: -1, in: row) != nil
        let right = UI.menuItem(L10n.tr("Move Right")) { [weak self] in self?.onAction(.moveSite(site.host, 1)) }
        right.isEnabled = HomeSites.move(site.host, by: 1, in: row) != nil
        menu.items.append(left)
        menu.items.append(right)
        menu.items.append(MenuFlyoutSeparator())
        menu.items.append(UI.menuItem("Remove “\(site.title)”") { [weak self] in self?.onAction(.removeSite(site)) })
        if model.choices.pinnedSites.count < FrequentSites.limit {
            menu.items.append(MenuFlyoutSeparator())
            menu.items.append(UI.menuItem(L10n.tr("Add Website…")) { [weak self] in self?.addWebsite() })
        }
        kept.append(menu)
        return menu
    }

    private func addWebsite() {
        askSite("Add a Website", "Add", "", "") { [weak self] url, name in self?.onAction(.addWebsite(url: url, name: name)) }
    }

    // MARK: Menus

    /// Right-click on the page: its switches (HomeExtra), Add Website… under Sites.
    private func fillPageMenu() {
        pageMenu.items.clear()
        appendPageItems(to: pageMenu)
    }

    /// The page's switches (HomeExtra), Add Website… under Sites: the right-click menu, and the corner button's after
    /// its own.
    private func appendPageItems(to menu: MenuFlyout) {
        for e in HomeExtra.allCases where !(e == .sites && model.isPrivate) {
            let item = ToggleMenuFlyoutItem()
            item.text = e.title
            item.isChecked = model.choices.shows(e)
            item.click.addHandler { [weak self] _, _ in self?.onAction(.toggle(e)) }
            menu.items.append(item)
            kept.append(item)
            if e == .sites {
                let add = UI.menuItem(L10n.tr("Add Website…")) { [weak self] in self?.addWebsite() }
                add.isEnabled = model.choices.pinnedSites.count < FrequentSites.limit
                add.margin = Thickness(left: 16, top: 0, right: 0, bottom: 0)
                menu.items.append(add)
                // #1920, not in Arc: this space's row apart from the others'.
                let own = ToggleMenuFlyoutItem()
                own.text = "Sites for This Space Only"
                own.isChecked = model.ownSites
                own.margin = Thickness(left: 16, top: 0, right: 0, bottom: 0)
                own.click.addHandler { [weak self] _, _ in self?.onAction(.ownSites) }
                menu.items.append(own)
                kept.append(own)
            }
        }
    }

    /// "Open a tab or file": the window's other recent tabs, then Open File….
    private func fillChipMenu() {
        chipMenu.items.clear()
        let tabs = otherTabs().prefix(12)
        for t in tabs {
            let item = UI.menuItem(HomePage.tabMenuTitle(t.title)) { [weak self] in self?.onSwitchTab(t.id) }
            if let bitmap = Favicons.shared.bitmap(forKey: t.iconKey, onDark: !model.light) {
                let icon = ImageIcon()
                icon.source = bitmap
                item.icon = icon
            }
            chipMenu.items.append(item)
        }
        if !tabs.isEmpty { chipMenu.items.append(MenuFlyoutSeparator()) }
        let file = UI.menuItem(L10n.tr("Open File…")) { [weak self] in self?.onOpenFile() }
        let doc = FontIcon()
        doc.glyph = "\u{E8A5}"
        file.icon = doc
        chipMenu.items.append(file)
    }
}

// MARK: - Extras (CraCore HomeExtra, HomeWhatsNew, HomeDefaultBrowser, HomeTips)

extension HomePageView {
    fileprivate func buildExtras() {
        // What's New's line.
        whatsNewLine.orientation = .horizontal
        whatsNewLine.spacing = 6
        whatsNewLine.height = 24
        whatsNewLine.horizontalAlignment = .center
        whatsNewLine.verticalAlignment = .top
        whatsNewIcon.text = "\u{2726}"
        whatsNewIcon.fontSize = 13
        whatsNewIcon.verticalAlignment = .center
        whatsNewLabel.fontSize = 13
        whatsNewLabel.verticalAlignment = .center
        whatsNewLabel.textTrimming = .characterEllipsis
        whatsNewLinkLabel.text = HomeWhatsNew.seeLabel
        whatsNewLinkLabel.fontSize = 13
        whatsNewLinkLabel.fontWeight = UWP.FontWeight(weight: 500)
        quiet(whatsNewLink, content: whatsNewLinkLabel, height: 22)
        whatsNewLink.click.addHandler { [weak self] _, _ in self?.onAction(.whatsNew) }
        try? AutomationProperties.setName(whatsNewLink, HomeWhatsNew.seeLabel)
        closeButton(whatsNewClose, glyph: whatsNewCloseGlyph, size: 10)
        whatsNewClose.click.addHandler { [weak self] _, _ in
            guard let self, let v = self.model.whatsNewVersion else { return }
            self.onAction(.dismissWhatsNew(v))
        }
        for e in [whatsNewIcon, whatsNewLabel, whatsNewLink, whatsNewClose] as [UIElement] { whatsNewLine.children.append(e) }
        whatsNewLine.visibility = .collapsed
        root.children.append(whatsNewLine)

        // The Default Browser bar.
        defaultBar.orientation = .horizontal
        defaultBar.spacing = 10
        defaultBar.height = 32
        defaultBar.horizontalAlignment = .center
        defaultBar.verticalAlignment = .top
        defaultMark.width = 16
        defaultMark.height = 16
        defaultMark.verticalAlignment = .center
        defaultLabel.fontSize = 13
        defaultLabel.verticalAlignment = .center
        defaultLabel.textTrimming = .characterEllipsis
        defaultLabel.margin = Thickness(left: 0, top: 0, right: 6, bottom: 0)
        for (b, label) in [(defaultSecondary, defaultSecondaryLabel), (defaultPrimary, defaultPrimaryLabel)] {
            label.fontSize = 13
            label.fontWeight = UWP.FontWeight(weight: 500)
            label.verticalAlignment = .center
            label.textTrimming = .characterEllipsis
            style(button: b, content: label)
            b.height = 28
            b.verticalAlignment = .center
        }
        defaultPrimary.click.addHandler { [weak self] _, _ in
            guard let self else { return }
            if case .trialEnded = self.model.defaultBar { self.onAction(.keepDefault) } else { self.onAction(.setDefault) }
        }
        defaultSecondary.click.addHandler { [weak self] _, _ in
            guard let self else { return }
            if case .trialEnded = self.model.defaultBar { self.onAction(.switchBack) } else { self.onAction(.tryDefault) }
        }
        closeButton(defaultClose, glyph: defaultCloseGlyph, size: 11)
        defaultClose.margin = Thickness(left: 2, top: 0, right: 0, bottom: 0)
        defaultClose.click.addHandler { [weak self] _, _ in
            guard let self else { return }
            if case .trialEnded = self.model.defaultBar { self.onAction(.keepDefault) } else { self.onAction(.dismissDefault) }
        }
        for e in [defaultMark, defaultLabel, defaultSecondary, defaultPrimary, defaultClose] as [UIElement] { defaultBar.children.append(e) }
        defaultBar.visibility = .collapsed
        root.children.append(defaultBar)

        // The shortcut tip.
        tipRow.orientation = .horizontal
        tipRow.spacing = 3
        tipRow.height = 24
        tipRow.horizontalAlignment = .center
        tipRow.verticalAlignment = .top
        tipRow.isHitTestVisible = false
        tipRow.visibility = .collapsed
        root.children.append(tipRow)

        // The corner button, bottom right: Customize New Tab.
        cornerGlyph.glyph = "\u{E9E9}"
        cornerGlyph.fontSize = 14
        cornerButton.content = cornerGlyph
        cornerButton.width = 32
        cornerButton.height = 32
        cornerButton.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        cornerButton.horizontalAlignment = .left
        cornerButton.verticalAlignment = .top
        cornerButton.cornerRadius = CornerRadius(topLeft: 16, topRight: 16, bottomRight: 16, bottomLeft: 16)
        cornerButton.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        cornerMenu.shouldConstrainToRootBounds = false
        cornerMenu.placement = .topEdgeAlignedRight
        cornerMenu.opening.addHandler { [weak self] _, _ in self?.fillCornerMenu() }
        cornerButton.flyout = cornerMenu
        ArcTip.set(cornerButton, L10n.tr("Customize New Tab"))
        try? AutomationProperties.setName(cornerButton, L10n.tr("Customize New Tab"))
        root.children.append(cornerButton)
        kept.append(cornerMenu)
    }

    /// The corner button's menu: Edit Theme… and Background for the space (not in an incognito or Blank Window, whose
    /// space has a theme of its own and no background), then the page's own switches, as a right-click shows them.
    private func fillCornerMenu() {
        cornerMenu.items.clear()
        if !model.isPrivate {
            let theme = UI.menuItem(L10n.tr("Edit Theme…")) { [weak self] in self?.onAction(.editTheme) }
            let brush = FontIcon()
            brush.glyph = "\u{E790}"
            theme.icon = brush
            cornerMenu.items.append(theme)
            let sub = MenuFlyoutSubItem()
            sub.text = L10n.tr("Background")
            let photo = FontIcon()
            photo.glyph = "\u{EB9F}"
            sub.icon = photo
            fillBackgroundMenu(sub)
            cornerMenu.items.append(sub)
            cornerMenu.items.append(MenuFlyoutSeparator())
            kept += [sub, brush, photo]
        }
        appendPageItems(to: cornerMenu)
    }

    /// Background ▸ (#1684): None, Cra's pictures and the wallpaper, the space's own picture when it has one, then Choose a
    /// Picture…; the one shown ticked.
    private func fillBackgroundMenu(_ sub: MenuFlyoutSubItem) {
        let current = model.backgroundChoice
        let ticked = current?.ticked ?? .none
        var kinds = HomeBackground.menuKinds
        if current?.hasPicture == true { kinds.append(.picture) }
        for kind in kinds {
            if kind == .sand || kind == .wallpaper { sub.items.append(MenuFlyoutSeparator()) }
            let item = ToggleMenuFlyoutItem()
            item.text = kind.title
            item.isChecked = kind == ticked
            item.click.addHandler { [weak self] _, _ in self?.onAction(.background(kind)) }
            sub.items.append(item)
            kept.append(item)
        }
        sub.items.append(MenuFlyoutSeparator())
        sub.items.append(UI.menuItem(L10n.tr("Choose a Picture…")) { [weak self] in self?.onAction(.chooseBackgroundPicture) })
    }

    /// A button that is only its content until hovered: See What's New.
    private func quiet(_ b: Button, content: UIElement, height: Double) {
        b.content = content
        b.height = height
        b.padding = Thickness(left: 4, top: 0, right: 4, bottom: 0)
        b.verticalAlignment = .center
        b.background = UI.clear
        b.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        b.cornerRadius = CornerRadius(topLeft: 4, topRight: 4, bottomRight: 4, bottomLeft: 4)
    }

    /// A faint ×.
    private func closeButton(_ b: Button, glyph: FontIcon, size: Double) {
        glyph.glyph = "\u{E711}"
        glyph.fontSize = size
        quiet(b, content: glyph, height: 20)
        b.width = 20
        b.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        try? AutomationProperties.setName(b, L10n.tr("Close"))
    }

    /// The space's colour as text on the page (HomePage.readableAccent).
    private var readableAccent: RGB {
        let c = HomePage.readableAccent((r: model.accent.r, g: model.accent.g, b: model.accent.b), on: (r: (model.textGround ?? model.fill).r, g: (model.textGround ?? model.fill).g, b: (model.textGround ?? model.fill).b),
                                        light: model.light)
        return RGB(c.r, c.g, c.b)
    }

    fileprivate func styleExtras() {
        let light = model.light
        let ink: RGB = light ? .black : .white
        let accent = readableAccent
        let hover = brush(ink, 0.08), pressed = brush(ink, 0.14)
        for b in [whatsNewLink, whatsNewClose, defaultClose] {
            b.background = UI.clear
            _ = b.resources.insert("ButtonBackgroundPointerOver", hover)
            _ = b.resources.insert("ButtonBackgroundPressed", pressed)
            _ = b.resources.insert("ButtonBorderBrushPointerOver", UI.clear)
        }
        // What's New.
        whatsNewIcon.foreground = UI.brush(accent)
        whatsNewLabel.text = HomeWhatsNew.text(version: model.whatsNewVersion ?? "")
        whatsNewLabel.foreground = brush(ink, 0.6)
        whatsNewLinkLabel.foreground = UI.brush(accent)
        _ = whatsNewLink.resources.insert("ButtonForegroundPointerOver", UI.brush(accent))
        whatsNewCloseGlyph.foreground = brush(ink, 0.35)

        // The Default Browser bar.
        defaultMark.child = HomeMarkGlyph.small(size: 16, ink: ink, alpha: 0.45)
        defaultLabel.foreground = brush(ink, 0.6)
        defaultCloseGlyph.foreground = brush(ink, 0.45)
        switch model.defaultBar {
        case .none:
            break
        case .ask:
            defaultLabel.text = HomeDefaultBrowser.askText
            defaultSecondaryLabel.text = HomeDefaultBrowser.tryLabel
            defaultPrimaryLabel.text = HomeDefaultBrowser.setLabel
        case .trialEnded(let previous):
            defaultLabel.text = HomeDefaultBrowser.endedText(previous: previous)
            defaultSecondaryLabel.text = HomeDefaultBrowser.switchBackLabel(previous: previous)
            defaultPrimaryLabel.text = HomeDefaultBrowser.keepLabel
        }
        try? AutomationProperties.setName(defaultSecondary, defaultSecondaryLabel.text)
        try? AutomationProperties.setName(defaultPrimary, defaultPrimaryLabel.text)
        // The quiet one outlined, the main one filled like Go.
        let line = light ? brush(.black, 0.17) : brush(.white, 0.135)
        defaultSecondary.background = UI.clear
        defaultSecondary.borderBrush = line
        defaultSecondaryLabel.foreground = brush(ink, 0.8)
        defaultPrimary.background = light ? UI.brush("#EBEBEB") : brush(.white, 0.12)
        defaultPrimary.borderBrush = UI.clear
        defaultPrimaryLabel.foreground = brush(ink, 0.85)
        for b in [defaultSecondary, defaultPrimary] {
            _ = b.resources.insert("ButtonBackgroundPointerOver", hover)
            _ = b.resources.insert("ButtonBackgroundPressed", pressed)
            _ = b.resources.insert("ButtonBorderBrushPointerOver", line)
        }

        // The corner button, raised off the page.
        cornerButton.background = light ? UI.brush(255, 255, 255) : brush(.white, 0.12)
        cornerButton.borderBrush = line
        cornerGlyph.foreground = brush(ink, 0.7)
        _ = cornerButton.resources.insert("ButtonBackgroundPointerOver", light ? UI.brush("#F2F2F2") : brush(.white, 0.18))
        _ = cornerButton.resources.insert("ButtonBackgroundPressed", light ? UI.brush("#E6E6E6") : brush(.white, 0.24))
        _ = cornerButton.resources.insert("ButtonBorderBrushPointerOver", line)

        // The tip: its caps, then what it does.
        tipRow.children.clear()
        if let tip = model.tip {
            for k in tip.keys { tipRow.children.append(keycap(k)) }
            let text = UI.text(tip.text, size: 12, color: brush(ink, light ? 0.45 : 0.5))
            text.verticalAlignment = .center
            text.margin = Thickness(left: tip.keys.isEmpty ? 0 : 4, top: 0, right: 0, bottom: 1)
            tipRow.children.append(text)
        }
    }

    /// One key cap in the page's greys (the Mac's HomeKeycap): a face over a darker edge 2.5 DIPs deeper at the bottom,
    /// 19 DIPs tall; wider for a word.
    private func keycap(_ key: String) -> UIElement {
        let light = model.light
        let edge = Border()
        edge.height = 19
        edge.minWidth = 19
        edge.verticalAlignment = .center
        edge.cornerRadius = CornerRadius(topLeft: 4.5, topRight: 4.5, bottomRight: 4.5, bottomLeft: 4.5)
        edge.padding = Thickness(left: 1, top: 1, right: 1, bottom: 2.5)
        edge.background = light ? UI.brush(RGB(0.78, 0.78, 0.78)) : UI.brush(RGB(0.24, 0.24, 0.24))
        let face = Border()
        face.cornerRadius = CornerRadius(topLeft: 3.5, topRight: 3.5, bottomRight: 3.5, bottomLeft: 3.5)
        face.background = light ? UI.brush(RGB(1, 1, 1)) : UI.brush(RGB(0.42, 0.42, 0.42))
        face.padding = Thickness(left: 4, top: 0, right: 4, bottom: 0)
        let ink: RGB = light ? .black : .white
        let glyph = UI.text(key == "⇥" ? "tab" : key, size: 10, color: brush(ink, light ? 0.62 : 0.82), trimmed: false)
        glyph.fontWeight = UWP.FontWeight(weight: 700)
        glyph.horizontalAlignment = .center
        glyph.verticalAlignment = .center
        face.child = glyph
        edge.child = face
        return edge
    }

    /// What's New under the sites (or the bar) while it clears the foot; at the foot the Default Browser bar, or the tip
    /// while the bar doesn't ask (the Mac's layoutExtras).
    /// A button's padding and border either side of its words (`style(button:)`).
    private static let buttonSides = 26.0

    /// How wide a line of text wants to be, whatever it was last given.
    private static func textWidth(_ label: TextBlock) -> Double {
        label.visibility = .visible
        label.maxWidth = .infinity
        try? label.measure(WindowsFoundation.Size(width: .infinity, height: .infinity))
        // A hair over, so rounding never ends whole words in "…".
        return Double(label.desiredSize.width).rounded(.up) + 1 - label.margin.left - label.margin.right
    }

    fileprivate func layoutExtras(bar f: CGRect, sitesBottom: CGFloat?) {
        let w = CGFloat(size.width), h = CGFloat(size.height)
        let room = max(0, w - Self.footInset * 2)
        let barShows = model.defaultBar != .none && !model.isPrivate
        defaultBar.visibility = barShows ? .visible : .collapsed
        let barTop = h - 18 - 32
        defaultBar.margin = Thickness(left: 0, top: Double(barTop), right: 0, bottom: 0)
        defaultBar.maxWidth = Double(room)
        // What fits, × always (CraCore HomeDefaultBrowser.row), from the words' own widths.
        let row = HomeDefaultBrowser.row(room: Double(room), text: Self.textWidth(defaultLabel),
                                         secondary: Self.textWidth(defaultSecondaryLabel) + Self.buttonSides,
                                         primary: Self.textWidth(defaultPrimaryLabel) + Self.buttonSides)
        defaultMark.visibility = row.mark ? .visible : .collapsed
        defaultLabel.visibility = row.text > 0 ? .visible : .collapsed
        defaultLabel.maxWidth = row.text
        defaultSecondary.visibility = row.secondary ? .visible : .collapsed
        defaultPrimary.width = row.primary

        let tipShows = model.tip != nil && !barShows
        tipRow.visibility = tipShows ? .visible : .collapsed
        let tipTop = h - 18 - 16 - 12
        tipRow.margin = Thickness(left: 0, top: Double(tipTop), right: 0, bottom: 0)
        tipRow.maxWidth = Double(room)

        cornerButton.margin = Thickness(left: Double(max(0, w - 18 - 32)), top: Double(max(0, h - 18 - 32)), right: 0, bottom: 0)

        let footTop = min(barShows ? barTop - 16 : (tipShows ? tipTop - 12 : h - 16), h - 18 - 32 - 10)
        let top = sitesBottom.map { $0 + 26 } ?? f.maxY + RiseLayout.barToSites
        let lineShows = model.choices.whatsNew && model.whatsNewVersion != nil && top + 24 <= footTop
        whatsNewLine.visibility = lineShows ? .visible : .collapsed
        whatsNewLine.margin = Thickness(left: 0, top: Double(top), right: 0, bottom: 0)
        whatsNewLine.maxWidth = Double(max(0, w - 48))
        // Its words give way first, so See What's New and × stay: they, the sparkle and the gaps take the rest.
        let words = Self.textWidth(whatsNewLabel), left = Double(w - 48) - Self.textWidth(whatsNewLinkLabel) - 80
        whatsNewLabel.maxWidth = max(0, min(words, left))
        whatsNewLabel.visibility = left >= 30 ? .visible : .collapsed
    }
}

// MARK: - Coming in (CraCore HomeIntro, HomeLight)

extension HomePageView {
    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// What comes in after the sites, top to bottom.
    private var extraViews: [FrameworkElement] { [greetingLabel, spaceLabel, whatsNewLine, tipRow, defaultBar] }

    /// The page just came in. The first time on a tab the light plays and the mark spins in with it; after that, and
    /// with Windows' Animation effects off, everything is where it rests.
    func appear(first: Bool) {
        stopIntro()
        guard first, !WinAppearance.reduceMotion, size.width > 0, let timer = introTimer ?? makeTimer({ [weak self] in self?.introFrame() }) else { return }
        introTimer = timer
        endPress(keeping: true)
        intro = (Self.now, nil)
        placeLight()
        pose(at: 0)
        light.draw(at: 0)
        try? timer.start()
    }

    /// The page went, or its intro is over: everything at rest.
    func stopIntro() {
        try? introTimer?.stop()
        light.stop()
        guard intro != nil else { return }
        intro = nil
        pose(at: nil)
    }

    private func placeLight() {
        light.set(width: size.width, height: size.height, bar: boxOnCard, colors: HomeLight.colors(palette: model.palette), dark: !model.light)
    }

    private var introTime: Double { intro?.start.map { Self.now - $0 } ?? 0 }

    private func introFrame() {
        guard let intro else { return }
        if intro.start == nil {
            // Time 0 is the light's first frame on the page, so neither runs ahead; a light that is slow to come isn't waited for.
            guard light.ready || Self.now - intro.asked > 0.3 else { return }
            self.intro?.start = Self.now
        }
        let t = introTime
        guard t < HomeLight.seconds else { return stopIntro() }
        light.draw(at: t)
        // Once everything has landed only the light goes on.
        if t < HomeIntro.duration(sites: tiles.count, extras: extraViews.count) + 0.1 { pose(at: t) }
    }

    /// Everything where the intro has it at `t` seconds; nil at rest.
    private func pose(at t: Double?) {
        func set(_ e: UIElement, _ move: CompositeTransform, _ p: HomeIntro.Pose) {
            e.opacity = p.opacity
            move.rotation = p.angle * 180 / .pi
            move.scaleX = p.scale
            move.scaleY = p.scale
            move.translateY = p.dy
        }
        for (i, path) in markPaths.enumerated() { set(path, markTurns[i], t.map { HomeIntro.segment(i, at: $0) } ?? .rest) }
        for (i, tile) in tiles.enumerated() { set(tile, tileMoves[i], t.map { HomeIntro.site(i, at: $0) } ?? .rest) }
        if extraMoves.isEmpty {
            for view in extraViews {
                let move = CompositeTransform()
                view.renderTransform = move
                extraMoves.append(move)
            }
        }
        let sites = tiles.filter { $0.visibility == .visible }.count
        var shown = 0
        for (i, view) in extraViews.enumerated() {
            set(view, extraMoves[i], t.map { HomeIntro.extra(shown, sites: sites, at: $0) } ?? .rest)
            if view.visibility == .visible { shown += 1 }
        }
    }

    /// A frame every 16 ms on the UI thread.
    private func makeTimer(_ frame: @escaping @MainActor () -> Void) -> WinAppSDK.DispatcherQueueTimer? {
        guard let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil, let timer = try? queue.createTimer() else { return nil }
        timer.interval = WindowsFoundation.TimeSpan(duration: 16 * 10_000)
        timer.isRepeating = true
        timer.tick.addHandler { _, _ in frame() }
        return timer
    }
}

// MARK: - Dragging the sites into order (CraCore HomeSiteDrag)

extension HomePageView {
    /// A card held down: where the pointer went down, and how each card is getting to its slot.
    fileprivate struct SitePress {
        var site: FrequentSites.Site
        var behind: Bool
        var start: POINT
        var scale: Double
        var drag: HomeSiteDrag
        /// The row as it was pressed, its hosts left to right.
        var row: [String]
        /// Each card's way sideways to the slot it has now: from, to, and when it set off.
        var slides: [(from: Double, to: Double, start: Double)]
        /// Let go: the dragged card settles from here.
        var settling: (offset: CGSize, start: Double)?
    }

    /// The primary mouse button is down (the right one with the buttons swapped).
    private static var mouseDown: Bool {
        GetAsyncKeyState(GetSystemMetrics(23) != 0 ? 0x02 : 0x01) < 0  // SM_SWAPBUTTON, VK_RBUTTON, VK_LBUTTON
    }

    /// The buttons here click on the press (UI.button), so the mouse is watched from there: let go where it went down,
    /// the site opens; moved, the card is dragged. A key or a tap opens it at once.
    fileprivate func pressed(_ site: FrequentSites.Site) {
        endPress(keeping: true)
        // The cards still coming in are in place at once.
        stopIntro()
        let row = model.sites.map(\.host)
        let behind = GetKeyState(0x11) < 0
        let slots = RiseLayout.siteFrames(cardWidth: CGFloat(size.width), cardHeight: CGFloat(size.height), count: tiles.count)
        var point = POINT()
        guard Self.mouseDown, GetCursorPos(&point), let index = row.firstIndex(of: site.host), let drag = HomeSiteDrag(index: index, slots: slots),
              let timer = pressTimer ?? makeTimer({ [weak self] in self?.pressFrame() }) else { return onOpen(site, behind) }
        pressTimer = timer
        press = SitePress(site: site, behind: behind, start: point, scale: max(0.5, root.xamlRoot.map { $0.rasterizationScale } ?? 1),
                          drag: drag, row: row, slides: slots.map { _ in (0, 0, 0) })
        try? timer.start()
    }

    private func pressFrame() {
        guard var p = press else {
            try? pressTimer?.stop()
            return
        }
        let now = Self.now
        if let settling = p.settling {
            guard now - settling.start < HomeSiteDrag.settleSeconds else { return endPress(keeping: true) }
            place(p, now: now)
            return
        }
        guard Self.mouseDown else {
            guard p.drag.isDragging else {
                endPress(keeping: false)
                onOpen(p.site, p.behind)
                return
            }
            p.settling = (p.drag.offset, now)
            press = p
            if WinAppearance.reduceMotion { endPress(keeping: true) }
            return
        }
        var point = POINT()
        guard GetCursorPos(&point) else { return }
        let was = p.drag.isDragging
        let makesRoom = p.drag.move(dx: Double(point.x - p.start.x) / p.scale, dy: Double(point.y - p.start.y) / p.scale)
        guard p.drag.isDragging else { return }
        if !was {
            ArcTip.dismiss()
            try? Canvas.setZIndex(tiles[p.drag.from], 10)
        }
        if makesRoom {
            for i in p.slides.indices where i != p.drag.from {
                let to = Double(p.drag.slots[p.drag.slot(of: i)].minX - p.drag.slots[i].minX)
                if to != p.slides[i].to { p.slides[i] = (Self.slide(p.slides[i], now), to, now) }
            }
        }
        press = p
        place(p, now: now)
    }

    private static func slide(_ s: (from: Double, to: Double, start: Double), _ now: Double) -> Double {
        WinAppearance.reduceMotion ? s.to
            : HomeSiteDrag.curve.value(from: s.from, to: s.to, elapsed: now - s.start, duration: HomeSiteDrag.slideSeconds)
    }

    /// The cards where the drag has them: the dragged one lifted under the pointer, or on its way into its slot.
    private func place(_ p: SitePress, now: Double) {
        for (i, move) in tileMoves.enumerated() where i < p.slides.count {
            var x = Self.slide(p.slides[i], now), y = 0.0, scale = 1.0
            if i == p.drag.from {
                scale = HomeSiteDrag.lift
                x = Double(p.drag.offset.width)
                y = Double(p.drag.offset.height)
                if let settling = p.settling {
                    let slot = Double(p.drag.slots[p.drag.landing].minX - p.drag.slots[i].minX)
                    let k = HomeSiteDrag.curve.value(from: 0, to: 1, elapsed: now - settling.start, duration: HomeSiteDrag.settleSeconds)
                    x += (slot - x) * k
                    y -= y * k
                    scale += (1 - scale) * k
                }
            }
            move.translateX = x
            move.translateY = y
            move.scaleX = scale
            move.scaleY = scale
        }
    }

    /// The press is over: the cards back in their own slots, and `keeping` a drag let go of, the row in its new order
    /// (`later`: a turn later, when the page is being laid out).
    fileprivate func endPress(keeping: Bool, later: Bool = false) {
        guard let p = press else { return }
        press = nil
        try? pressTimer?.stop()
        for move in tileMoves {
            move.translateX = 0
            move.translateY = 0
            move.scaleX = 1
            move.scaleY = 1
        }
        if tiles.indices.contains(p.drag.from) { try? Canvas.setZIndex(tiles[p.drag.from], 0) }
        // The cards that don't fit the page keep their places after it.
        guard keeping, p.settling != nil, let row = p.drag.dropped(Array(p.row.prefix(p.drag.slots.count))) else { return }
        let hosts = row + p.row.dropFirst(p.drag.slots.count)
        guard later, let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil else { return onAction(.reorder(hosts)) }
        _ = try? queue.tryEnqueue { [weak self] in self?.onAction(.reorder(hosts)) }
    }
}
