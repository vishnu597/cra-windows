import CraCore
import Foundation
import UWP
import WindowsFoundation
import WinUI

/// Arc's Site Control Center (the Mac's SiteControlCenterView), in a window of its own under
/// the sliders button at the end of the address pill: the four action buttons, the
/// profile's extensions (a tile each, then "+"), site Boosts and switches, a divider, and the
/// footer with the connection state and the More menu. CraCore's SiteControlCenter decides what
/// it shows.
@MainActor
final class SiteControlCenterView {
    private typealias M = SiteControlCenter.Metrics

    struct Actions {
        var perform: (SiteControlCenter.Action) -> Void = { _ in }
        var more: (SiteControlCenter.MoreItem) -> Void = { _ in }
        var toggle: (SiteControlCenter.Setting) -> Void = { _ in }
        /// An extension's tile: ExtensionLaunch decides what runs.
        var runExtension: (String) -> Void = { _ in }
        /// The "+" tile: the Chrome Web Store.
        var addExtension: () -> Void = {}
        /// A tile's badge: pins the extension to the toolbar, or unpins it.
        var togglePin: (String) -> Void = { _ in }
        /// A Boost's row: on turns the site's others off (BoostLibrary, #1857).
        var toggleBoost: (UUID) -> Void = { _ in }
        /// A Boost row's pencil: its editor.
        var editBoost: (UUID) -> Void = { _ in }
        /// A section header's hover word: Manage (Extensions) or More (Settings, #1815).
        var header: (SiteControlCenterHeaders.Section) -> Void = { _ in }
        /// A row of a tile's right-click menu (ExtensionActionMenu, #1769).
        var extensionMenu: (String, ExtensionActionMenu.Row) -> Void = { _, _ in }
        /// The connection pill: the page's certificate. nil without one.
        var showCertificate: (() -> Void)?
    }

    let root = Grid()
    private(set) var height = Double(M.height(extensions: nil, settingRows: 0))
    var actions = Actions()
    /// The window that holds the view: the More menu's owner.
    var ownerWindow: () -> UInt = { 0 }
    /// Escape, as it closes Arc's popover.
    var onEscape: () -> Void = {}
    private var firstTile: Button?
    /// The page's profile runs extensions: the More menu offers Manage and Add Extension.
    private var showsExtensions = false
    /// The page is a website with Boosts on: the More menu offers New Boost.
    private var offersBoosts = false

    init() {
        root.previewKeyDown.addHandler { [weak self] _, args in
            guard let self, let args, Int32(truncatingIfNeeded: args.key.rawValue) == 0x1B else { return }
            args.handled = true
            self.onEscape()
        }
    }

    /// Puts the keyboard in the popover (on its first tile, without a focus ring) so Escape
    /// reaches it.
    func focus() {
        _ = try? firstTile?.focus(.pointer)
    }

    /// An extension's tile: its name (the tooltip) and its button icon.
    struct ExtensionTile {
        let id: String
        let name: String
        let icon: WriteableBitmap?
        var pinned = false
        /// For its right-click menu: an options page, and whether the Chrome Web Store has its page.
        var hasOptions = false
        var fromWebStore = false
    }

    /// Builds the contents for the page at `url`. `dark` is Windows' own light or dark mode, as
    /// Arc's popover follows macOS rather than the space (#171). `extensions`: the page's
    /// profile's, in order; nil leaves the section out (a private window's page runs none).
    func build(url: String, secure: Bool, rows: [SiteControlCenter.SettingRow], extensions: [ExtensionTile]?,
               boosts: [Boost] = [], offersBoosts: Bool = false, dark: Bool) {
        self.offersBoosts = offersBoosts
        let colors = Colors(dark: dark)
        root.children.clear()
        root.rowDefinitions.clear()
        root.requestedTheme = dark ? .dark : .light
        root.background = colors.background
        root.padding = Thickness(left: Double(M.inset), top: Double(M.top), right: Double(M.inset), bottom: Double(M.inset))
        var parts: [FrameworkElement] = [actionRow(colors)]
        showsExtensions = extensions != nil
        if let extensions { parts.append(extensionsSection(extensions, colors)) }
        if !boosts.isEmpty { parts.append(boostsSection(boosts, colors)) }
        if !rows.isEmpty { parts.append(settingsSection(rows, colors)) }
        parts.append(divider(colors))
        parts.append(footer(secure: secure, colors))
        for (i, part) in parts.enumerated() {
            root.rowDefinitions.append(UI.row(UI.auto))
            root.children.append(part)
            try? Grid.setRow(part, Int32(i))
        }
        height = Double(M.height(extensions: extensions?.count, boostRows: boosts.count, settingRows: rows.count))
    }

    // MARK: Parts

    /// Share, Copy URL, Capture, Capture Full Page: 48 × 32 raised tiles, 8 apart.
    private func actionRow(_ colors: Colors) -> FrameworkElement {
        let row = StackPanel()
        row.orientation = .horizontal
        row.spacing = Double(M.gap)
        row.margin = Thickness(left: 0, top: 0, right: 0, bottom: Double(M.afterActions))
        firstTile = nil
        for action in SiteControlCenter.Action.allCases {
            let glyph = FontIcon()
            glyph.glyph = WinGlyph.code(action.symbol)
            glyph.fontSize = 15
            glyph.foreground = colors.text
            let b = UI.button(glyph, fill: colors.action, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
                self?.actions.perform(action)
            }
            b.width = Double(M.tile.width)
            b.height = Double(M.tile.height)
            b.cornerRadius = CornerRadius(topLeft: 7, topRight: 7, bottomRight: 7, bottomLeft: 7)
            b.borderBrush = colors.actionOutline
            b.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
            Self.keepFill(b, colors.action, hover: colors.actionHover)
            ArcTip.set(b, action.help)
            try? AutomationProperties.setName(b, action.help)
            if firstTile == nil { firstTile = b }
            row.children.append(b)
        }
        return row
    }

    /// "Extensions" and a 4-column grid of 48 × 32 tiles, the extensions' icons, then "+" (Arc).
    private func extensionsSection(_ tiles: [ExtensionTile], _ colors: Colors) -> FrameworkElement {
        let section = StackPanel()
        section.margin = Thickness(left: 0, top: 0, right: 0, bottom: Double(M.afterExtensions))
        section.children.append(header(.extensions, height: Double(M.sectionHeader), in: section, colors))
        let grid = Grid()
        grid.rowSpacing = Double(M.gap)
        grid.columnSpacing = Double(M.gap)
        for _ in 0..<4 { grid.columnDefinitions.append(UI.column(UI.pixels(Double(M.tile.width)))) }
        var cells: [Button] = []
        var badges: [Int: Button] = [:]
        for tile in tiles {
            let content: UIElement
            if let icon = tile.icon {
                content = UI.image(icon, size: 16)
            } else {
                let piece = FontIcon()
                piece.glyph = WinGlyph.code("puzzlepiece.extension")
                piece.fontSize = 14
                piece.foreground = colors.text
                content = piece
            }
            let id = tile.id
            let b = UI.button(content, fill: UI.clear, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
                self?.actions.runExtension(id)
            }
            ArcTip.set(b, tile.name)
            try? AutomationProperties.setName(b, tile.name)
            // A right-click opens the extension's menu, as in Arc (#1769).
            b.contextRequested.addHandler { [weak self] _, args in
                args?.handled = true
                self?.showExtensionMenu(tile)
            }
            badges[cells.count] = pinBadge(tile, tile: b, colors)
            cells.append(b)
        }
        let plus = FontIcon()
        plus.glyph = WinGlyph.code("plus")
        plus.fontSize = 13
        plus.foreground = colors.secondary
        let add = UI.button(plus, fill: UI.clear, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
            self?.actions.addExtension()
        }
        ArcTip.set(add, L10n.tr("Add Extension"))
        try? AutomationProperties.setName(add, L10n.tr("Add Extension"))
        cells.append(add)
        for (i, b) in cells.enumerated() {
            b.width = Double(M.tile.width)
            b.height = Double(M.tile.height)
            b.cornerRadius = CornerRadius(topLeft: 7, topRight: 7, bottomRight: 7, bottomLeft: 7)
            Self.keepFill(b, UI.clear, hover: colors.action)
            if i % 4 == 0 { grid.rowDefinitions.append(UI.row(UI.pixels(Double(M.tile.height)))) }
            grid.children.append(b)
            try? Grid.setRow(b, Int32(i / 4))
            try? Grid.setColumn(b, Int32(i % 4))
            // The badge after its tile, so it draws over it and takes the click.
            if let badge = badges[i] {
                grid.children.append(badge)
                try? Grid.setRow(badge, Int32(i / 4))
                try? Grid.setColumn(badge, Int32(i % 4))
            }
        }
        section.children.append(grid)
        return section
    }

    /// Arc's SiteControlCenterExtensionPinButton: a 14 DIP circle off the tile's bottom-right
    /// corner (37 × 21 in), the pin in it; filled while pinned, shown otherwise while the pointer
    /// is on the tile or on it. A click pins or unpins ("Pin" / "Unpin").
    private func pinBadge(_ entry: ExtensionTile, tile: Button, _ colors: Colors) -> Button {
        let pin = FontIcon()
        pin.glyph = WinGlyph.code("pin.fill")
        pin.fontSize = 8
        pin.foreground = entry.pinned ? colors.glyphOnAccent : colors.glyphOnInactive
        let id = entry.id
        let badge = UI.button(pin, fill: entry.pinned ? colors.accent : colors.inactive,
                              padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
            self?.actions.togglePin(id)
        }
        badge.width = 14
        badge.height = 14
        badge.cornerRadius = CornerRadius(topLeft: 7, topRight: 7, bottomRight: 7, bottomLeft: 7)
        badge.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        badge.borderBrush = colors.background
        badge.horizontalAlignment = .left
        badge.verticalAlignment = .top
        badge.margin = Thickness(left: 37, top: 21, right: -3, bottom: -3)
        Self.keepFill(badge, entry.pinned ? colors.accent : colors.inactive, hover: entry.pinned ? colors.accent : colors.secondary)
        let help = entry.pinned ? "Unpin" : "Pin"
        ArcTip.set(badge, help)
        try? AutomationProperties.setName(badge, "\(help) \(entry.name)")
        guard !entry.pinned else { return badge }
        badge.visibility = .collapsed
        // The tile's handlers hold the badge's wrapper (one made from Swift is freed with its last
        // Swift reference); the badge's own hold it weakly.
        var onTile = false, onBadge = false
        func refresh(_ badge: Button?) { badge?.visibility = onTile || onBadge ? .visible : .collapsed }
        tile.pointerEntered.addHandler { _, _ in onTile = true; refresh(badge) }
        tile.pointerExited.addHandler { _, _ in onTile = false; refresh(badge) }
        badge.pointerEntered.addHandler { [weak badge] _, _ in onBadge = true; refresh(badge) }
        badge.pointerExited.addHandler { [weak badge] _, _ in onBadge = false; refresh(badge) }
        return badge
    }

    /// "Settings" and a row a switch: a circle with the switch's glyph, its title and state.
    private func settingsSection(_ rows: [SiteControlCenter.SettingRow], _ colors: Colors) -> FrameworkElement {
        let section = StackPanel()
        section.spacing = Double(M.settingRowGap)
        section.margin = Thickness(left: 0, top: 0, right: 0, bottom: Double(M.afterSettings))
        section.children.append(header(.settings, height: Double(M.sectionHeader - M.settingRowGap), in: section, colors))
        for r in rows {
            let setting = r.setting
            section.children.append(switchRow(symbol: r.symbol, title: L10n.lookup(r.title), subtitle: L10n.lookup(r.subtitle), on: r.isOn, colors) { [weak self] in
                self?.actions.toggle(setting)
            })
        }
        return section
    }

    /// "Boosts": the site's own and Cra's built-in ones, a switch row each, the Mac's section (#478).
    private func boostsSection(_ boosts: [Boost], _ colors: Colors) -> FrameworkElement {
        let section = StackPanel()
        section.spacing = Double(M.settingRowGap)
        section.margin = Thickness(left: 0, top: 0, right: 0, bottom: Double(M.afterExtensions))
        let title = UI.text(L10n.tr("Boosts"), size: 12, color: colors.header)
        title.fontWeight = UWP.FontWeight(weight: 600)
        title.height = Double(M.sectionHeader - M.settingRowGap)
        let heading = Grid()
        heading.children.append(title)
        if offersBoosts {
            let manage = UI.button(UI.text(L10n.tr("Manage"), size: 12, color: colors.secondary), fill: UI.clear,
                                   padding: Thickness(left: 4, top: 0, right: 4, bottom: 0)) { [weak self] in
                self?.actions.more(.manageBoosts)
            }
            manage.height = title.height
            manage.horizontalAlignment = .right
            heading.children.append(manage)
        }
        section.children.append(heading)
        for b in boosts {
            let id = b.id
            let edit: Button?
            if offersBoosts && !BuiltInBoosts.isBuiltIn(id) {
                let pencil = FontIcon()
                pencil.glyph = WinGlyph.code("pencil")
                pencil.fontSize = 12
                pencil.foreground = colors.secondary
                let button = UI.button(pencil, fill: UI.clear, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
                    self?.actions.editBoost(id)
                }
                button.width = 28
                button.height = 28
                button.horizontalAlignment = .right
                button.verticalAlignment = .center
                ArcTip.set(button, L10n.tr("Edit Boost"))
                try? AutomationProperties.setName(button, "Edit \(b.name)")
                edit = button
            } else {
                edit = nil
            }
            let row = switchRow(symbol: "paintbrush.fill", title: b.name, subtitle: b.enabled ? L10n.tr("Enabled") : L10n.tr("Disabled"),
                                on: b.enabled, colors, edit: edit) { [weak self] in self?.actions.toggleBoost(id) }
            section.children.append(row)
        }
        return section
    }

    /// A circle with the switch's glyph, its title and state: a click flips it.
    private func switchRow(symbol: String, title: String, subtitle: String, on: Bool, _ colors: Colors,
                           edit: Button? = nil, action: @escaping @MainActor () -> Void) -> FrameworkElement {
        let circle = Border()
        circle.width = 26
        circle.height = 26
        circle.cornerRadius = CornerRadius(topLeft: 13, topRight: 13, bottomRight: 13, bottomLeft: 13)
        circle.background = on ? colors.accent : colors.inactive
        let glyph = FontIcon()
        glyph.glyph = WinGlyph.code(symbol)
        glyph.fontSize = 12
        glyph.foreground = on ? colors.glyphOnAccent : colors.glyphOnInactive
        circle.child = glyph
        let words = StackPanel()
        words.verticalAlignment = .center
        let width = Double(M.settingRow.width)
        // XAML trims at a word boundary appropriate to the label's script and direction.
        let rest = min(width - 35, Double(SiteRowTitle.restWidth))
        words.maxWidth = rest
        words.children.append(UI.text(title, size: 13, color: colors.text))
        words.children.append(UI.text(subtitle, size: 11, color: colors.secondary))
        let line = StackPanel()
        line.orientation = .horizontal
        line.spacing = 9
        line.children.append(circle)
        line.children.append(words)
        let b = UI.button(line, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0), action)
        b.width = width
        b.height = Double(M.settingRow.height)
        b.horizontalContentAlignment = .left
        ArcTip.set(b, title)
        try? AutomationProperties.setName(b, title + ", " + subtitle)
        let container = Grid()
        container.background = UI.clear
        b.horizontalAlignment = .left
        container.children.append(b)
        if !WinAppearance.reduceMotion {
            let grow = CompositeTransform()
            grow.centerX = 13
            grow.centerY = 13
            circle.renderTransform = grow
            container.pointerEntered.addHandler { _, _ in
                let scale = Double(SiteControlCenterMotion.circleScale(hovered: true))
                grow.scaleX = scale
                grow.scaleY = scale
            }
            container.pointerExited.addHandler { _, _ in
                grow.scaleX = 1
                grow.scaleY = 1
            }
        }
        guard let edit else { return container }
        // Keep the edit button in the tab order. It takes space only while the row is active.
        edit.opacity = 0
        edit.isHitTestVisible = false
        if !WinAppearance.reduceMotion {
            let fade = ScalarTransition()
            fade.duration = TimeSpan(duration: Int64(SiteControlCenterMotion.duration * 10_000_000))
            edit.opacityTransition = fade
        }
        container.children.append(edit)
        var over = false, focused = false
        func update() {
            let show = over || focused
            b.width = show ? width - edit.width : width
            words.maxWidth = show ? min(b.width - 35, Double(SiteRowTitle.hoverWidth)) : rest
            edit.isHitTestVisible = show
            edit.opacity = show ? 1 : 0
        }
        container.pointerEntered.addHandler { _, _ in over = true; update() }
        container.pointerExited.addHandler { _, _ in over = false; update() }
        container.gotFocus.addHandler { _, _ in focused = true; update() }
        container.lostFocus.addHandler { _, _ in focused = false; update() }
        return container
    }

    /// A section's title, and the word a hover on the section shows at its right end, fading in
    /// and out over Arc's 0.1 s (SiteControlCenterHeaders, #1815); a click on the word opens its page.
    private func header(_ kind: SiteControlCenterHeaders.Section, height: Double, in section: Panel, _ colors: Colors) -> FrameworkElement {
        let row = Grid()
        row.height = height
        row.columnDefinitions.append(UI.column(UI.star))
        row.columnDefinitions.append(UI.column(UI.auto))
        let title = UI.text(SiteControlCenterHeaders.title(kind), size: 12, color: colors.header)
        title.fontWeight = UWP.FontWeight(weight: 600)
        row.children.append(title)
        try? Grid.setColumn(title, 0)
        let word = UI.text(SiteControlCenterHeaders.hoverText(kind), size: 12, color: colors.secondary)
        word.fontWeight = UWP.FontWeight(weight: 600)
        word.opacity = 0
        let fade = ScalarTransition()
        fade.duration = TimeSpan(duration: Int64(SiteControlCenterHeaders.fadeDuration * 10_000_000))
        word.opacityTransition = fade
        // Shared by the handlers: a click counts only while the word shows.
        var hovered = false
        word.tapped.addHandler { [weak self] _, args in
            guard hovered else { return }
            args?.handled = true
            self?.actions.header(kind)
        }
        try? AutomationProperties.setName(word, SiteControlCenterHeaders.hoverText(kind))
        row.children.append(word)
        try? Grid.setColumn(word, 1)
        // Hit-testable over its gaps, so the hover holds across them. The section's handlers hold
        // the word's wrapper (one made from Swift is freed with its last Swift reference).
        section.background = UI.clear
        section.pointerEntered.addHandler { _, _ in hovered = true; word.opacity = 1 }
        section.pointerExited.addHandler { _, _ in hovered = false; word.opacity = 0 }
        return row
    }

    private func divider(_ colors: Colors) -> FrameworkElement {
        let line = Border()
        line.height = 1
        line.background = colors.divider
        line.margin = Thickness(left: 0, top: 0, right: 0, bottom: Double(M.afterDivider))
        return line
    }

    /// The connection pill on the left, "…" on the right.
    private func footer(secure: Bool, _ colors: Colors) -> FrameworkElement {
        let footer = Grid()
        footer.height = Double(M.footer)
        footer.columnDefinitions.append(UI.column(UI.star))
        footer.columnDefinitions.append(UI.column(UI.auto))

        let label = SiteControlCenter.securityLabel(secure: secure)
        let lock = FontIcon()
        lock.glyph = WinGlyph.code(secure ? "lock.fill" : "lock.open.fill")
        lock.fontSize = 12
        lock.foreground = colors.text
        let words = UI.text(label.title, size: 14, color: colors.text, trimmed: false)
        words.fontWeight = UWP.FontWeight(weight: 600)
        let pillContent = StackPanel()
        pillContent.orientation = .horizontal
        pillContent.spacing = 6
        pillContent.children.append(lock)
        pillContent.children.append(words)
        let certificate = actions.showCertificate
        let pill = UI.button(pillContent, fill: colors.footerFill, padding: Thickness(left: 10, top: 0, right: 10, bottom: 0)) {
            certificate?()
        }
        pill.height = Double(M.footer)
        pill.horizontalAlignment = .left
        pill.cornerRadius = CornerRadius(topLeft: 8, topRight: 8, bottomRight: 8, bottomLeft: 8)
        pill.isHitTestVisible = certificate != nil
        Self.keepFill(pill, colors.footerFill, hover: certificate != nil ? colors.footerHover : colors.footerFill)
        ArcTip.set(pill, label.help)
        try? AutomationProperties.setName(pill, label.title)
        footer.children.append(pill)
        try? Grid.setColumn(pill, 0)

        let dots = FontIcon()
        dots.glyph = WinGlyph.code("ellipsis")
        dots.fontSize = 13
        dots.foreground = colors.text
        let more = UI.button(dots, fill: colors.moreFill, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
            self?.showMoreMenu()
        }
        more.width = Double(M.footer)
        more.height = Double(M.footer)
        more.cornerRadius = CornerRadius(topLeft: 16, topRight: 16, bottomRight: 16, bottomLeft: 16)
        Self.keepFill(more, colors.moreFill, hover: colors.moreHover)
        ArcTip.set(more, L10n.tr("More"))
        try? AutomationProperties.setName(more, L10n.tr("More"))
        footer.children.append(more)
        try? Grid.setColumn(more, 1)
        if !WinAppearance.reduceMotion {
            if certificate != nil { Self.footerMotion(pill) }
            Self.footerMotion(more)
        }
        return footer
    }

    private static func footerMotion(_ button: Button) {
        let transform = CompositeTransform()
        button.renderTransform = transform
        func apply(_ hovered: Bool, _ pressed: Bool) {
            let scale = Double(SiteControlCenterMotion.footerScale(hovered: hovered, pressed: pressed))
            transform.scaleX = scale
            transform.scaleY = scale
        }
        button.pointerEntered.addHandler { [weak button] _, _ in
            guard let button else { return }
            transform.centerX = button.actualWidth / 2
            transform.centerY = button.actualHeight / 2
            apply(true, false)
        }
        button.pointerPressed.addHandler { _, _ in apply(true, true) }
        button.pointerReleased.addHandler { _, _ in apply(true, false) }
        button.pointerExited.addHandler { _, _ in apply(false, false) }
        button.pointerCanceled.addHandler { _, _ in apply(false, false) }
    }

    /// Arc's "…": a native menu at the pointer, as the Mac's NSMenu (a XAML flyout would be
    /// cut off at the edges of this small window).
    private func showMoreMenu() {
        var items: [SiteControlCenter.MoreItem?] = []
        for (i, group) in SiteControlCenter.moreMenu(extensions: showsExtensions, boosts: offersBoosts).enumerated() {
            if i > 0 { items.append(nil) }
            items += group.map { $0 }
        }
        WinShell.popupMenu(owner: ownerWindow(), items.map { $0?.title }) { [weak self] chosen in
            guard let self, let chosen, let item = items[chosen] else { return }
            self.actions.more(item)
        }
    }

    /// An extension tile's menu: Arc's (ExtensionActionMenu), Pin where a pinned one's says Unpin,
    /// as a native menu like "…". The rows only Chrome's own action fills (the extension's items,
    /// site access) and the Mac's Icon choices are left out on Windows.
    private func showExtensionMenu(_ tile: ExtensionTile) {
        var rows = ExtensionActionMenu.rows(name: tile.name, hasOptions: tile.hasOptions, fromWebStore: tile.fromWebStore,
                                            pinned: tile.pinned)
            .filter { ![.ownItems, .siteAccess, .icon].contains($0) }
        // No separator first, last or twice.
        rows = rows.enumerated().filter { i, row in
            row != .separator || (i > 0 && i < rows.count - 1 && rows[i - 1] != .separator)
        }.map(\.element)
        WinShell.popupMenu(owner: ownerWindow(), rows.map { $0 == .separator ? nil : $0.title }) { [weak self] chosen in
            guard let self, let chosen else { return }
            let row = rows[chosen]
            if case .name(_, let opens) = row, !opens { return }
            self.actions.extensionMenu(tile.id, row)
        }
    }

    /// A WinUI button paints its own hover and press fills over `background`; these keep the
    /// tile's own colours (as the Mac's tiles brighten a little on hover).
    private static func keepFill(_ b: Button, _ fill: Brush, hover: Brush) {
        _ = b.resources.insert("ButtonBackgroundPointerOver", hover)
        _ = b.resources.insert("ButtonBackgroundPressed", hover)
        _ = b.resources.insert("ButtonBorderBrushPointerOver", b.borderBrush ?? UI.clear)
        _ = b.resources.insert("ButtonBorderBrushPressed", b.borderBrush ?? UI.clear)
    }

    /// The Mac's SiteControlCenterColors (Arc 1.170's, sampled; light ones mirror them).
    @MainActor
    private struct Colors {
        let background, action, actionHover, actionOutline, text, header, secondary, divider: Brush
        let footerFill, footerHover, moreFill, moreHover, accent, inactive, glyphOnAccent, glyphOnInactive: Brush

        init(dark: Bool) {
            if dark {
                background = UI.brush("#272728")
                action = UI.brush("#2C2C2C")
                actionHover = UI.brush("#323232")
                actionOutline = UI.brush("#69696A", alpha: 90)
                text = UI.brush("#DCDCDC")
                header = UI.brush("#D4D4D5")
                secondary = UI.brush("#979798")
                divider = UI.brush(255, 255, 255, alpha: 26)
                // Arc lays 4 % white over the popover for the Secure pill and "…" alike, 8 % on
                // hover (SiteControlCenterTones, #1769); they were opaque greys.
                let fill = UI.byte(SiteControlCenterTones.darkFooterWhite), hover = UI.byte(SiteControlCenterTones.darkFooterHoverWhite)
                footerFill = UI.brush(255, 255, 255, alpha: fill)
                footerHover = UI.brush(255, 255, 255, alpha: hover)
                moreFill = UI.brush(255, 255, 255, alpha: fill)
                moreHover = UI.brush(255, 255, 255, alpha: hover)
                accent = UI.brush("#F0F1FE")
                inactive = UI.brush("#6A6A6F")
                glyphOnAccent = UI.brush("#232325")
                glyphOnInactive = UI.brush("#232325")
            } else {
                background = UI.brush("#F4F4F5")
                action = UI.brush("#F5F5F5")
                actionHover = UI.brush("#F9F9F9")
                actionOutline = UI.brush(0, 0, 0, alpha: 20)
                text = UI.brush("#232325")
                header = UI.brush("#2A2A2C")
                secondary = UI.brush("#6E6E73")
                divider = UI.brush(0, 0, 0, alpha: 26)
                footerFill = UI.brush(0, 0, 0, alpha: 13)
                footerHover = UI.brush(0, 0, 0, alpha: 20)
                moreFill = UI.brush(0, 0, 0, alpha: 20)
                moreHover = UI.brush(0, 0, 0, alpha: 28)
                accent = UI.brush("#232325")
                inactive = UI.brush("#C7C7CC")
                glyphOnAccent = UI.brush(255, 255, 255)
                glyphOnInactive = UI.brush("#3A3A3C")
            }
        }
    }
}
