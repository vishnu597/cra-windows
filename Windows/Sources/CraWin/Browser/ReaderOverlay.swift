import CraCore
import Foundation
import UWP
import WinAppSDK
import WinSDK
import WindowsFoundation
import WinUI

/// Reader on Windows (#1202; ReaderOverlayView on the Mac): the tab's article alone (CraCore
/// ReaderArticle), over its page in the page's place. The page stays loaded underneath with its
/// history and scroll; Ctrl+Alt+R, the ✕ or Escape go back to it. A Chromium page of its own on
/// the article's HTML, whose content security policy runs no script and loads nothing but
/// pictures; a clicked link leaves Reader and opens in the tab (Ctrl-click: a new tab behind).
/// The Aa button holds the reading settings, one set for the whole app (ReaderSettings). The Aa
/// and ✕ float at the reader's top right in a window of their own, as the find bar does.
@MainActor
final class ReaderOverlay: WebPageDelegate {
    let tabID: UUID
    let article: ReaderArticle
    private(set) var settings: ReaderSettings
    let page: WebPage
    /// The address of the page it was read from: the tab going anywhere else leaves Reader.
    let sourceURL: String

    /// A link was clicked: where, and whether in a new tab behind.
    var onLink: (String, Bool) -> Void = { _, _ in }
    var onClose: () -> Void = {}
    /// The Aa menu changed a setting.
    var onSettings: (ReaderSettings) -> Void = { _ in }
    /// The window's shortcuts, before and after the reader's page sees a key.
    var onKey: (KeyPress) -> Bool = { _ in false }
    var onUnhandledKey: (KeyPress) -> Bool = { _ in false }

    /// Its own address: anything else it is sent to is a link followed.
    private let address: String
    private let bar = StackPanel()
    private var barWindow: FloatingWindow?
    private let menu = MenuFlyout()
    private var aa: Button!
    private var shown = false

    /// The Aa and ✕ buttons' side, and the bar's inset from the page's top right (the Mac's 28 and 12).
    static let button = 28.0, gap = 4.0, inset = 12.0
    /// Room above the title for the buttons (the Mac's 56).
    static let top = 56

    init(tabID: UUID, article: ReaderArticle, settings: ReaderSettings, owner: HostWindow, parent: UInt,
         frame: PixelRect, profilePath: String?, sourceURL: String) {
        self.tabID = tabID
        self.sourceURL = sourceURL
        self.article = article
        self.settings = settings
        address = "data:text/html;charset=utf-8;base64," + Data(article.page(settings: settings, top: Self.top).utf8).base64EncodedString()
        page = WebPage(parent: parent, frame: frame, url: address, profilePath: profilePath, delegate: nil)
        page.delegate = self
        buildBar()
        do {
            barWindow = try FloatingWindow(owner: owner, content: bar)
        } catch {
            print("The reader's buttons could not be made: \(error)")
        }
    }

    /// Over its tab's page while that page shows, at `frame` (window pixels); hidden otherwise.
    func place(_ frame: PixelRect?, host: UInt, scale: Double) {
        guard let frame else {
            page.isVisible = false
            if shown { barWindow?.hide() }
            shown = false
            return
        }
        page.frame = frame
        page.isVisible = true
        guard let barWindow, let window = HWND(bitPattern: host) else { return }
        let width = ((Self.button * 2 + Self.gap) * scale).rounded(), height = (Self.button * scale).rounded()
        let inset = (Self.inset * scale).rounded()
        var corner = POINT(x: frame.x + frame.width, y: frame.y)
        _ = ClientToScreen(window, &corner)
        barWindow.place(origin: PointInt32(x: corner.x - Int32(width + inset), y: corner.y + Int32(inset)),
                        size: SizeInt32(width: Int32(width), height: Int32(height)))
        if !shown { barWindow.showInactive() }
        shown = true
    }

    /// The window is minimized: the article stops drawing with the page under it (WebPage.windowMinimized).
    var windowMinimized: Bool {
        get { page.windowMinimized }
        set { page.windowMinimized = newValue }
    }

    /// The keys go to the article.
    func focus() { page.setFocused(true) }

    func close() {
        barWindow?.destroy()
        barWindow = nil
        page.delegate = nil
        page.close()
    }

    /// The Aa menu changed `settings` here or in another reader: the page restyles where it is scrolled.
    func apply(_ settings: ReaderSettings) {
        guard settings != self.settings else { return }
        self.settings = settings
        page.executeJavaScript(ReaderArticle.restyleScript(settings))
    }

    // MARK: The Aa and ✕ buttons

    private func buildBar() {
        bar.orientation = .horizontal
        bar.spacing = Self.gap
        bar.background = UI.clear
        aa = chromeButton("\u{E8D2}", tip: "Reader Settings") { [weak self] in self?.showSettings() }  // Font
        let close = chromeButton("\u{E711}", tip: "Hide Reader (Ctrl+Alt+R)") { [weak self] in self?.onClose() }
        bar.children.append(aa)
        bar.children.append(close)
    }

    /// A glyph on a round fill that shows under the pointer, as the Mac's ReaderChromeButton.
    private func chromeButton(_ glyph: String, tip: String, _ action: @escaping @MainActor () -> Void) -> Button {
        let icon = FontIcon()
        icon.glyph = glyph
        icon.fontSize = 13
        let b = UI.button(icon, fill: UI.brush(128, 128, 128, alpha: 40), padding: Thickness(left: 0, top: 0, right: 0, bottom: 0), action)
        b.width = Self.button
        b.height = Self.button
        b.minWidth = 0
        b.minHeight = 0
        let round = Self.button / 2
        b.cornerRadius = CornerRadius(topLeft: round, topRight: round, bottomRight: round, bottomLeft: round)
        ArcTip.set(b, tip)
        try? AutomationProperties.setName(b, tip)
        return b
    }

    private func showSettings() {
        menu.items.clear()
        let s = settings
        func item(_ title: String, checked: Bool, _ change: @escaping (ReaderSettings) -> ReaderSettings) {
            let entry = ToggleMenuFlyoutItem()
            entry.text = title
            entry.isChecked = checked
            entry.click.addHandler { [weak self] _, _ in
                guard let self else { return }
                self.onSettings(change(self.settings))
            }
            menu.items.append(entry)
        }
        for font in ReaderSettings.Font.allCases {
            item(font.title, checked: s.font == font) { var n = $0; n.font = font; return n }
        }
        menu.items.append(MenuFlyoutSeparator())
        let smaller = UI.menuItem("Smaller Text  (\(Int(s.shownSize)) px)") { [weak self] in
            guard let self else { return }
            self.onSettings(self.settings.smaller())
        }
        smaller.isEnabled = s.canShrink
        menu.items.append(smaller)
        let larger = UI.menuItem(L10n.tr("Larger Text")) { [weak self] in
            guard let self else { return }
            self.onSettings(self.settings.larger())
        }
        larger.isEnabled = s.canGrow
        menu.items.append(larger)
        menu.items.append(MenuFlyoutSeparator())
        for width in ReaderSettings.Width.allCases {
            item(width.title, checked: s.width == width) { var n = $0; n.width = width; return n }
        }
        menu.items.append(MenuFlyoutSeparator())
        for theme in ReaderSettings.Theme.allCases {
            item(theme.title, checked: s.theme == theme) { var n = $0; n.theme = theme; return n }
        }
        try? menu.showAt(aa)
    }

    // MARK: The reader's page

    func page(_ page: WebPage, didChangeURL url: String) {
        // Only the article loads in here: a link followed goes to the tab.
        guard url != address, !url.hasPrefix("data:"), !url.isEmpty, url != "about:blank" else { return }
        page.stopLoading()
        if ["http", "https"].contains(URL(string: url)?.scheme?.lowercased() ?? "") { onLink(url, false) } else { onClose() }
    }

    func page(_ page: WebPage, requestsNewTabWithURL url: String, inBackground background: Bool) {
        if ["http", "https"].contains(URL(string: url)?.scheme?.lowercased() ?? "") { onLink(url, true) }
    }

    func page(_ page: WebPage, opensPeekForURL url: String, shiftClick: Bool, newTab: Bool) -> Bool {
        if ["http", "https"].contains(URL(string: url)?.scheme?.lowercased() ?? "") { onLink(url, newTab) }
        return true
    }

    func page(_ page: WebPage, handleKey key: KeyPress) -> Bool {
        // Escape leaves Reader, as it leaves full screen.
        if key.keyCode == 0x1B, !key.control, !key.shift, !key.alt {
            onClose()
            return true
        }
        return onKey(key)
    }

    func page(_ page: WebPage, handleUnhandledKey key: KeyPress) -> Bool { onUnhandledKey(key) }
}
