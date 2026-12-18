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
        var sites: [FrequentSites.Site] = []
        var choices = HomePageChoices()
        /// "Good afternoon", shown over the mark while the greeting is switched on.
        var greeting = ""
        /// The space's emoji and name under the greeting.
        var spaceTitle = ""
        /// An incognito or Blank Window: no sites.
        var isPrivate = false
    }

    /// What a click on the page asks the window for (the Mac's HomeExtraAction, the parts this page has).
    enum Action {
        case toggle(HomeExtra)
        case addWebsite(url: String, name: String)
        case editSite(FrequentSites.Site, url: String, name: String)
        case removeSite(FrequentSites.Site)
        case moveSite(String, Int)
    }

    let root = Grid()
    /// The search was asked for: a click on the bar, Return or Go.
    var onSearch: () -> Void = {}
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
    private var styled = false
    private var size = (width: 0.0, height: 0.0)
    /// The bar's frame in the card, in DIPs (top-left origin): where the command bar opens.
    private(set) var boxOnCard = CGRect.zero

    private let markCanvas = Canvas()
    private var markPaths: [WinUI.Path] = []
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
    private let chipMenu = MenuFlyout()
    private let pageMenu = MenuFlyout()
    private var tiles: [Button] = []
    /// The tiles' own layer, under the bar, so they can be built again without touching the rest.
    private let tilesLayer = Grid()
    /// WinRT wrappers made in Swift live only while Swift holds them (winrt-weak-wrappers).
    private var kept: [AnyObject] = []

    init() {
        build()
    }

    // MARK: Showing

    /// The page for `model` in a card `width` × `height` DIPs.
    func show(_ model: Model, width: Double, height: Double) {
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
            markPaths.append(p)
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
        try? AutomationProperties.setName(chip, "Open a tab or file")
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
        for b in [chip, go] {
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
        // On a narrow bar the chip keeps its arrow and loses its words (RiseLayout.buttonRow).
        chipLabel.visibility = f.width < 300 ? .collapsed : .visible

        // The mark over the bar, its foot clipped by nothing (Windows draws it whole, just above the bar).
        let markShows = HomeMark.shows(barTop: f.minY)
        markCanvas.visibility = markShows ? .visible : .collapsed
        let mf = HomeMark.frame(bar: f)
        place(markCanvas, mf)
        let s = mf.width / 64
        for (i, path) in markPaths.enumerated() {
            path.strokeThickness = Double(HomeMark.stroke * s)
            path.data = Self.geometry(HomeMark.polyline(i).map { CGPoint(x: $0.x * s, y: $0.y * s) })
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

        let frames = RiseLayout.siteFrames(cardWidth: w, cardHeight: h, count: tiles.count)
        for (i, t) in tiles.enumerated() {
            t.visibility = i < frames.count ? .visible : .collapsed
            if i < frames.count { place(t, frames[i]) }
        }
    }

    private static func geometry(_ points: [CGPoint]) -> PathGeometry {
        let figures = PathFigureCollection()
        if let first = points.first {
            let figure = PathFigure()
            figure.startPoint = WindowsFoundation.Point(x: Float(first.x), y: Float(first.y))
            figure.isClosed = false
            figure.isFilled = false
            let segments = PathSegmentCollection()
            for p in points.dropFirst() {
                let line = LineSegment()
                line.point = WindowsFoundation.Point(x: Float(p.x), y: Float(p.y))
                segments.append(line)
            }
            figure.segments = segments
            figures.append(figure)
        }
        let geometry = PathGeometry()
        geometry.figures = figures
        return geometry
    }

    // MARK: Sites

    /// A site: its icon on a rounded square, its name under it; a click opens it, a right-click offers the rest.
    private func buildTiles() {
        tilesLayer.children.clear()
        tiles = []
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
            if let bitmap = Favicons.shared.bitmap(forKey: FaviconKey.key(for: site.url), onDark: !light) {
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
                self?.onOpen(site, GetKeyState(0x11) < 0)
            }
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
        menu.items.append(UI.menuItem("Open in New Tab") { [weak self] in self?.onOpen(site, true) })
        menu.items.append(UI.menuItem("Copy Link") { _ = WinShell.copy(site.url) })
        menu.items.append(MenuFlyoutSeparator())
        menu.items.append(UI.menuItem("Edit…") { [weak self] in
            self?.askSite("Edit Website", "Save", site.url, site.title) { url, name in
                self?.onAction(.editSite(site, url: url, name: name))
            }
        })
        let left = UI.menuItem("Move Left") { [weak self] in self?.onAction(.moveSite(site.host, -1)) }
        left.isEnabled = HomeSites.move(site.host, by: -1, in: row) != nil
        let right = UI.menuItem("Move Right") { [weak self] in self?.onAction(.moveSite(site.host, 1)) }
        right.isEnabled = HomeSites.move(site.host, by: 1, in: row) != nil
        menu.items.append(left)
        menu.items.append(right)
        menu.items.append(MenuFlyoutSeparator())
        menu.items.append(UI.menuItem("Remove “\(site.title)”") { [weak self] in self?.onAction(.removeSite(site)) })
        if model.choices.pinnedSites.count < FrequentSites.limit {
            menu.items.append(MenuFlyoutSeparator())
            menu.items.append(UI.menuItem("Add Website…") { [weak self] in self?.addWebsite() })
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
        for e in HomeExtra.allCases where !(e == .sites && model.isPrivate) {
            let item = ToggleMenuFlyoutItem()
            item.text = e.title
            item.isChecked = model.choices.shows(e)
            item.click.addHandler { [weak self] _, _ in self?.onAction(.toggle(e)) }
            pageMenu.items.append(item)
            kept.append(item)
            if e == .sites {
                let add = UI.menuItem("Add Website…") { [weak self] in self?.addWebsite() }
                add.isEnabled = model.choices.pinnedSites.count < FrequentSites.limit
                add.margin = Thickness(left: 16, top: 0, right: 0, bottom: 0)
                pageMenu.items.append(add)
            }
        }
    }

    /// "Open a tab or file": the window's other recent tabs, then Open File….
    private func fillChipMenu() {
        chipMenu.items.clear()
        let tabs = otherTabs().prefix(12)
        for t in tabs {
            let item = UI.menuItem(t.title) { [weak self] in self?.onSwitchTab(t.id) }
            if let bitmap = Favicons.shared.bitmap(forKey: t.iconKey, onDark: !model.light) {
                let icon = ImageIcon()
                icon.source = bitmap
                item.icon = icon
            }
            chipMenu.items.append(item)
        }
        if !tabs.isEmpty { chipMenu.items.append(MenuFlyoutSeparator()) }
        let file = UI.menuItem("Open File…") { [weak self] in self?.onOpenFile() }
        let doc = FontIcon()
        doc.glyph = "\u{E8A5}"
        file.icon = doc
        chipMenu.items.append(file)
    }
}
