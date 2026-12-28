import CraCore
import Foundation
import UWP
import WinSDK
import WinUI

/// Arc's Peek card bar (the Mac's PeekBarView): the page card's own 32 DIP toolbar. Back, forward
/// and refresh from the card's edge, the address centred with its copy-link glyph, in the page's
/// colour (white until it reports one; PeekLayout.BarColors). HostWindow shows it in its strip
/// over the page.
@MainActor
final class PeekBarView {
    var onBack: () -> Void = {}
    var onForward: () -> Void = {}
    /// Refresh, or stop while the page loads.
    var onReload: () -> Void = {}
    /// The address: the command bar on it.
    var onEditURL: () -> Void = {}
    var onCopy: () -> Void = {}
    let siteMenu = MenuFlyout()
    private let siteGlyph = FontIcon()
    private var siteButton: Button!
    /// A key the bar doesn't use itself (it has the keyboard after a click): Cra's shortcuts.
    var onKey: (KeyPress) -> Bool = { _ in false }
    var reloadMenu: MenuFlyout? { didSet { reload?.contextFlyout = reloadMenu } }

    let root = Grid()
    private var back: Button!
    private var forward: Button!
    private var reload: Button!
    private let backGlyph = FontIcon(), forwardGlyph = FontIcon()
    private let reloadIcon = ReloadIconView(size: 15)
    private var address: Button!
    private let host = TextBlock()
    private let path = TextBlock()
    private let copyGlyph = FontIcon()
    private var copy: Button!

    private struct Shown: Equatable {
        var url = "", themeColor: String?
        var canGoBack = false, canGoForward = false, isLoading = false
        var ignoresCache = false
    }
    private var shown: Shown?

    init() {
        build()
        show(url: "", themeColor: nil, canGoBack: false, canGoForward: false, isLoading: false)
    }

    func show(url: String, themeColor: String?, canGoBack: Bool, canGoForward: Bool, isLoading: Bool, ignoresCache: Bool = false) {
        let state = Shown(url: url, themeColor: themeColor, canGoBack: canGoBack, canGoForward: canGoForward, isLoading: isLoading, ignoresCache: ignoresCache)
        guard state != shown else { return }
        shown = state
        let colors = PeekLayout.BarColors(reported: themeColor)
        let fill = brush(colors.fill), ink = brush(colors.ink, alpha: colors.inkAlpha), dim = brush(colors.dimInk, alpha: colors.dimInkAlpha)
        let hover = UI.brush(255, 255, 255, alpha: UI.byte(PeekLayout.BarColors.hoverAlpha))
        // On a white bar white at 10 % shows nothing: a dark wash instead (Arc's hover reads on both).
        let hot = colors.light ? UI.brush(0, 0, 0, alpha: 20) : hover
        root.background = fill
        root.requestedTheme = colors.light ? .light : .dark
        for (button, glyph) in [(back!, backGlyph), (forward!, forwardGlyph), (copy!, copyGlyph), (siteButton!, siteGlyph)] {
            glyph.foreground = dim
            paintStates(button, hover: hot, ink: dim)
        }
        // Never disabled, which WinUI draws as a grey block: a dimmer glyph says there's no history.
        backGlyph.opacity = canGoBack ? 1 : 0.4
        forwardGlyph.opacity = canGoForward ? 1 : 0.4
        let control = ReloadControl(isLoading: isLoading, ignoresCache: ignoresCache)
        // Each Peek has its bar: a load it opens with still turns ↻ into ✕ only half a second in (#1733).
        reloadIcon.show(key: "peek", isLoading: isLoading, ignoresCache: ignoresCache, developerMode: false, ink: dim)
        paintStates(reload, hover: hot, ink: dim)
        ArcTip.set(reload, control.name + (isLoading ? "" : keyHint("reload")))
        try? AutomationProperties.setName(reload, control.name)
        let human = SuggestionEngine.humanURL(url)
        let site = AppSettings.siteKey(for: url) ?? human
        // Arc's Peek shows the path too ("example.com/peek"), dimmed after the host.
        host.text = site
        host.foreground = ink
        path.text = human.hasPrefix(site) ? String(human.dropFirst(site.count)) : ""
        path.foreground = dim
        address.visibility = url.isEmpty ? .collapsed : .visible
        siteButton.visibility = AppSettings.filterHost(url) != nil ? .visible : .collapsed
        paintStates(address, hover: colors.light ? UI.brush(0, 0, 0, alpha: 14) : UI.brush(255, 255, 255, alpha: 20), ink: ink)
        ArcTip.set(address, url)
    }

    // MARK: Layout

    private func build() {
        root.height = Double(PeekLayout.barHeight)
        // 2.5 in, the three buttons, then the address centred on the bar, clear of them.
        root.columnDefinitions.append(UI.column(UI.star))
        let buttons = StackPanel()
        buttons.orientation = .horizontal
        buttons.horizontalAlignment = .left
        buttons.verticalAlignment = .center
        buttons.margin = Thickness(left: 2.5, top: 0, right: 0, bottom: 0)
        back = glyphButton(backGlyph, symbol: "arrow.left", name: "Go Back", tip: "Go Back" + keyHint("goBack")) { [weak self] in self?.onBack() }
        forward = glyphButton(forwardGlyph, symbol: "arrow.right", name: "Go Forward", tip: "Go Forward" + keyHint("goForward")) { [weak self] in
            self?.onForward()
        }
        reload = UI.button(reloadIcon.root, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in self?.onReload() }
        reload.width = 37
        reload.height = 26
        for b in [back!, forward!, reload!] { buttons.children.append(b) }
        root.children.append(buttons)

        let label = StackPanel()
        label.orientation = .horizontal
        label.verticalAlignment = .center
        host.fontSize = 13
        host.fontWeight = UWP.FontWeight(weight: 500)
        host.verticalAlignment = .center
        label.children.append(host)
        path.fontSize = 13
        path.verticalAlignment = .center
        path.textTrimming = .characterEllipsis
        label.children.append(path)
        address = UI.button(label, padding: Thickness(left: 8, top: 0, right: 8, bottom: 0)) { [weak self] in self?.onEditURL() }
        address.height = 28
        try? AutomationProperties.setName(address, L10n.tr("Address"))

        copyGlyph.glyph = WinGlyph.code("link")
        copyGlyph.fontSize = 13
        copy = UI.button(copyGlyph, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in self?.onCopy() }
        copy.width = 26
        copy.height = 26
        ArcTip.set(copy, L10n.tr("Copy URL") + keyHint("copyURL"))
        try? AutomationProperties.setName(copy, L10n.tr("Copy URL"))

        let centre = StackPanel()
        centre.orientation = .horizontal
        centre.spacing = 2
        centre.horizontalAlignment = .center
        centre.verticalAlignment = .center
        // Clear of the three buttons on either side (3 × 37 + 2.5, and 14 more), as on the Mac.
        centre.margin = Thickness(left: 128, top: 0, right: 128, bottom: 0)
        centre.children.append(address)
        centre.children.append(copy)
        root.children.append(centre)

        // The card's menu belongs to this page, independent of the tab underneath it.
        let controls = L10n.tr("Site Control Center")
        siteButton = glyphButton(siteGlyph, symbol: "slider.horizontal.3", name: controls, tip: controls) {}
        siteButton.horizontalAlignment = .right
        siteButton.verticalAlignment = .center
        siteButton.margin = Thickness(left: 0, top: 0, right: 3, bottom: 0)
        siteButton.flyout = siteMenu
        root.children.append(siteButton)

        // Cra's shortcuts while the bar has the keyboard (the page reports its own).
        root.keyDown.addHandler { [weak self] _, args in
            guard let self, let args, !args.handled else { return }
            let key = KeyPress(keyCode: Int32(truncatingIfNeeded: args.key.rawValue), control: GetKeyState(0x11) < 0,
                               shift: GetKeyState(0x10) < 0, alt: GetKeyState(0x12) < 0)
            if self.onKey(key) { args.handled = true }
        }
    }

    /// The keyboard in the bar (its address), for its key handler to hear: the card's page
    /// isn't made yet. Win32 focus must be in the strip's XAML first (HostWindow.focusTopBar).
    func takeKeyboard() {
        _ = try? address.focus(.programmatic)
    }

    private func glyphButton(_ glyph: FontIcon, symbol: String, name: String, tip: String, _ action: @escaping @MainActor () -> Void) -> Button {
        glyph.glyph = WinGlyph.code(symbol)
        glyph.fontSize = 15
        let b = UI.button(glyph, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0), action)
        b.width = 37
        b.height = 26
        ArcTip.set(b, tip)
        try? AutomationProperties.setName(b, name)
        return b
    }

    private func keyHint(_ action: String) -> String {
        WinKeyBindings.shared.action(action)?.primary.map { " (\($0.windowsDisplay))" } ?? ""
    }

    /// The hover and press fill, keeping the content's own colour (WinUI's default turns it white).
    private func paintStates(_ b: Button, hover: Brush, ink: Brush) {
        for key in ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed"] { _ = b.resources.insert(key, hover) }
        for key in ["ButtonForegroundPointerOver", "ButtonForegroundPressed"] { _ = b.resources.insert(key, ink) }
    }

    private func brush(_ c: RGB, alpha: Double = 1) -> SolidColorBrush {
        UI.brush(UI.byte(c.r), UI.byte(c.g), UI.byte(c.b),
                 alpha: UI.byte(alpha))
    }
}
