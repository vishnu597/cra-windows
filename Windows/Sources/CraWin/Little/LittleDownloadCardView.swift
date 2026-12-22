import CraCEFWin
import CraCore
import Foundation
import UWP
import WinAppSDK
import WinSDK
import WinUI

/// Little Arc's download card (#1928; CraCore's `LittleDownloadCard`, the Mac's LittleDownloadCardPanel): a download this
/// Little Window's page started shows over the page's bottom left corner on a dark card, Arc's progress badge, its name,
/// how far it has got and, under the pointer, the ✕ that cancels it. It goes when the download ends. A window of its own
/// over the page, as the toast is, that never takes the keyboard when it shows.
@MainActor
final class LittleDownloadCardView {
    /// The page on screen, in physical pixels, and pixels a DIP.
    struct PageArea {
        let left: Int32, bottom: Int32, width: Int32, height: Int32
        let scale: Double
    }

    private var state = LittleDownloadCard()
    private var window: FloatingWindow?
    private let owner: HostWindow
    private let clock: WinScheduler
    /// nil while there is no page to stand on (minimized, closing, the page moved to a browser window).
    private let page: () -> PageArea?
    private var ticker: ScheduledWork?
    private var hovered = false
    /// The card has been on screen.
    private var drawn = false

    /// Arc's #1C1C1C, and white at 8 % over it.
    private static let ground = RGB(r: 28 / 255, g: 28 / 255, b: 28 / 255)
    private static let rim = RGB(r: 46 / 255, g: 46 / 255, b: 46 / 255)

    private let root = Grid()
    private let name = TextBlock()
    private let subtitle = TextBlock()
    private let ring = WinUI.Path()
    private var cancel: Button!

    init(owner: HostWindow, clock: WinScheduler, page: @escaping () -> PageArea?) {
        self.owner = owner
        self.clock = clock
        self.page = page
    }

    /// A report on one of this page's downloads, after the browser window has listed it (DownloadHistory).
    func report(_ download: DownloadInfo) {
        // A download that ended has no live row that runs (finished ones become files, the others are marked).
        let running = download.state == .inProgress && live(download.identifier)?.running != false
        state.report(download.identifier, running: running)
        refresh()
    }

    /// The window moved, or the page changed size.
    func refit() {
        if window?.isVisible == true { refresh() }
    }

    /// The window closes, or its page goes to a browser window.
    func close() {
        state = LittleDownloadCard()
        hide()
    }

    private func live(_ id: UInt32) -> DownloadHistory.Live? {
        DownloadHistory.shared.live.first { $0.id == id }
    }

    private func refresh() {
        guard let id = state.shown, let live = live(id), live.running else { return hide() }
        startTicking()
        guard let page = page(), page.scale > 0 else {
            // Windows hides an owned window with its minimized owner, and brings it back with it.
            return
        }
        // In the page's own DIPs, y up from its bottom left corner.
        let area = CGRect(x: 0, y: 0, width: Double(page.width) / page.scale, height: Double(page.height) / page.scale)
        guard let frame = LittleDownloadCard.frame(page: area) else {
            window?.hide()
            return
        }
        guard let window = window ?? makeWindow() else { return }
        show(live)
        func pixels(_ v: CGFloat) -> Int32 { Int32((Double(v) * page.scale).rounded()) }
        window.place(origin: PointInt32(x: page.left + pixels(frame.minX), y: page.bottom - pixels(frame.maxY)),
                     size: SizeInt32(width: pixels(frame.width), height: pixels(frame.height)))
        guard !window.isVisible else { return }
        // Its first time, once its XAML has drawn: a new window is white until then.
        if drawn { window.showInactive() } else { window.showInactiveOnceDrawn() }
        drawn = true
    }

    private func show(_ live: DownloadHistory.Live) {
        if name.text != live.name { name.text = live.name }
        let line = DownloadHistory.Listed.live(live).subtitle(now: clock.now)
        if subtitle.text != line { subtitle.text = line }
        let side = Double(LittleDownloadCard.badge)
        ring.data = UI.arc(size: side, radius: side / 2 - Double(DownloadBin.ringWidth) / 2, fraction: DownloadList.progress([live]) ?? 0)
        showCancel()
    }

    private func showCancel() {
        let running = state.shown.flatMap { live($0) }?.running == true
        cancel.visibility = LittleDownloadCard.showsCancel(running: running, hovered: hovered) ? .visible : .collapsed
    }

    /// "38s" counts down between Chromium's reports, and a row hidden or ended elsewhere takes the card with it.
    private func startTicking() {
        guard ticker == nil else { return }
        ticker = clock.every(1) { [weak self] in
            self?.pointerChanged()
            self?.refresh()
        }
    }

    private func hide() {
        ticker?.cancel()
        ticker = nil
        hovered = false
        window?.hide()
    }

    /// Asked of the pointer itself: XAML's enter and exit come and go as the row redraws under a still pointer.
    private func pointerChanged() {
        hovered = window?.isVisible == true && window?.hasPointer == true
        showCancel()
    }

    /// The click made the card the active window: its Little Window takes the front, and its page the keyboard, back.
    private func giveBackFront() {
        if let owner = HWND(bitPattern: owner.hwnd) { _ = SetForegroundWindow(owner) }
    }

    private func makeWindow() -> FloatingWindow? {
        build()
        do {
            let card = try FloatingWindow(owner: owner, content: root)
            // Windows 11 draws the rim along its rounded corners; the square one inside would show beside it.
            if card.paintFrame(Self.ground, rim: Self.rim) { root.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0) }
            window = card
        } catch {
            print("The Little Window's download card could not be made: \(error)")
        }
        return window
    }

    private func build() {
        // Arc's card is dark on every page, #1C1C1C with a faint rim; Windows rounds the window's corners.
        root.background = UI.brush(Self.ground)
        root.borderBrush = UI.brush(Self.rim)
        root.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        // The downloads list's row: its picture's column, the name over the line under it, and the ✕.
        for width in [UI.pixels(61), UI.star, UI.auto] { root.columnDefinitions.append(UI.column(width)) }

        let side = Double(LittleDownloadCard.badge), line = Double(DownloadBin.ringWidth)
        let badge = Grid()
        badge.width = side
        badge.height = side
        // Centred where the row's 40 DIP picture is, 8 in.
        badge.margin = Thickness(left: 8 + (40 - side) / 2, top: 0, right: 0, bottom: 0)
        badge.horizontalAlignment = .left
        badge.verticalAlignment = .center
        let disc = WinUI.Ellipse()  // not GDI's Ellipse
        disc.width = side
        disc.height = side
        disc.fill = UI.brush(DownloadBin.disc)
        let track = WinUI.Ellipse()
        track.width = side
        track.height = side
        track.strokeThickness = line
        track.stroke = UI.brush(DownloadBin.ink, alpha: UI.byte(Double(DownloadBin.trackOpacity)))
        ring.width = side
        ring.height = side
        ring.strokeThickness = line
        ring.stroke = UI.brush(DownloadBin.ink)
        let arrow = FontIcon()
        arrow.glyph = "\u{E74B}"  // Down
        arrow.fontSize = side * 0.45
        arrow.foreground = UI.brush(DownloadBin.ink)
        arrow.horizontalAlignment = .center
        arrow.verticalAlignment = .center
        badge.children.append(disc)
        badge.children.append(track)
        badge.children.append(ring)
        badge.children.append(arrow)
        root.children.append(badge)

        name.fontSize = 14
        name.foreground = UI.brush(255, 255, 255, alpha: 209)
        name.textTrimming = .characterEllipsis
        subtitle.fontSize = 12
        subtitle.foreground = UI.brush(255, 255, 255, alpha: 128)
        subtitle.textTrimming = .characterEllipsis
        let text = StackPanel()
        text.verticalAlignment = .center
        text.margin = Thickness(left: 0, top: 0, right: 8, bottom: 0)
        text.children.append(name)
        text.children.append(subtitle)
        root.children.append(text)
        try? Grid.setColumn(text, 1)

        let glyph = FontIcon()
        glyph.glyph = WinGlyph.code("xmark")
        glyph.fontSize = Double(DownloadsTrayRow.cancelGlyph)
        glyph.foreground = UI.brush(255, 255, 255, alpha: 128)
        cancel = UI.button(glyph, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
            guard let self else { return }
            if let id = self.state.shown, self.live(id)?.running == true { DownloadHistory.shared.control(id, CraDownloadControlCancel) }
            self.giveBackFront()
        }
        let box = Double(DownloadsTrayRow.cancelBox)
        cancel.width = box
        cancel.height = box
        cancel.verticalAlignment = .center
        cancel.margin = Thickness(left: 0, top: 0, right: Double(DownloadsTrayRow.pad + DownloadsTrayRow.cancelInset), bottom: 0)
        _ = cancel.resources.insert("ButtonBackgroundPointerOver", UI.brush(255, 255, 255, alpha: 26))
        _ = cancel.resources.insert("ButtonBackgroundPressed", UI.brush(255, 255, 255, alpha: 46))
        cancel.visibility = .collapsed
        try? AutomationProperties.setName(cancel, "Cancel Download")
        root.children.append(cancel)
        try? Grid.setColumn(cancel, 2)

        root.pointerEntered.addHandler { [weak self] _, _ in self?.pointerChanged() }
        root.pointerExited.addHandler { [weak self] _, _ in self?.pointerChanged() }
        root.tapped.addHandler { [weak self] _, _ in self?.giveBackFront() }
    }
}
