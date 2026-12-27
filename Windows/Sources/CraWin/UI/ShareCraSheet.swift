import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinSDK
import WinUI

/// Share Cra with a Friend (Arc's "Share Arc with a friend" sheet, the Mac's ShareCraSheet): Cra's mark, a big title,
/// "Thanks for sharing Cra!", and a ticket with torn ends holding the message and the link over a green COPY LINK
/// button, which reads COPIED! for two seconds; then Share…, Windows' Share window. A close button and Esc close it. The
/// sheet floats over its window as Arc's dialog card does (FloatingWindow). Colours, size and edges: CraCore's
/// `ShareCraTicket`.
@MainActor
final class ShareCraSheet {
    private let root = Grid()
    private var window: FloatingWindow?
    private var ownerWindow: AppWindow?
    private let share: () -> Void
    /// Copy Link's title, back to COPY LINK after `ShareCraTicket.copiedSeconds`.
    private let copyTitle = UI.text(ShareCraTicket.buttonTitle(copied: false), size: 13, color: UI.brush(255, 255, 255), trimmed: false)
    private var copyTimer: WinAppSDK.DispatcherQueueTimer?
    // The ticket's parts, held here: the outline's handler captures them weakly, and a control made from Swift without
    // a subclass is only a wrapper that goes once nothing in Swift holds it.
    private let ticketGrid = Grid()
    private let shape = WinUI.Path()
    private let band = WinUI.Path()
    private let rim = WinUI.Path()
    private var copyButton: Button?
    private static var showing: Set<UInt64> = []
    /// Kept until it closes: the window's handlers hold it weakly.
    private static var open: [ObjectIdentifier: ShareCraSheet] = [:]

    init(share: @escaping () -> Void) {
        self.share = share
    }

    func present(over owner: AppWindow) {
        let key = owner.id.value
        guard !Self.showing.contains(key) else { return }
        ownerWindow = owner
        build()
        do {
            let window = try FloatingWindow(owner: owner, content: root)
            window.onClose = { [weak self] in self?.close() }
            self.window = window
        } catch {
            print("Cra: the Share Cra sheet's window could not be made: \(error)")
            return
        }
        Self.showing.insert(key)
        Self.open[ObjectIdentifier(self)] = self
        place()
        window?.show { [weak self] in _ = try? self?.root.focus(.programmatic) }
    }

    private func close() {
        guard let owner = ownerWindow else { return }
        Self.showing.remove(owner.id.value)
        ownerWindow = nil
        try? copyTimer?.stop()
        copyTimer = nil
        let window = self.window
        self.window = nil
        // After the click's event: the XAML that delivered it goes with the window.
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { window?.destroy() }
        window?.hide()
        Self.open[ObjectIdentifier(self)] = nil
    }

    private func place() {
        guard let window, let owner = ownerWindow else { return }
        let width = ShareCraTicket.sheetWidth
        try? root.measure(WindowsFoundation.Size(width: Float(width), height: .infinity))
        let dpi = GetDpiForWindow(HWND(bitPattern: UInt(owner.id.value)))
        let scale = dpi > 0 ? Double(dpi) / 96 : 1
        let w = (width * scale).rounded(), h = (Double(root.desiredSize.height) * scale).rounded(.up)
        let position = owner.position, size = owner.size
        let left = Double(position.x) + (Double(size.width) - w) / 2
        let top = Double(position.y) + max(0, (Double(size.height) - h) / 2)
        window.place(origin: PointInt32(x: Int32(left.rounded()), y: Int32(top.rounded())),
                     size: SizeInt32(width: Int32(w), height: Int32(h)))
    }

    private static func brush(_ c: ShareCraTicket.RGB, alpha: UInt8 = 255) -> SolidColorBrush {
        UI.brush(c.r, c.g, c.b, alpha: alpha)
    }

    // MARK: The sheet

    private func build() {
        root.children.clear()
        root.background = Self.brush(ShareCraTicket.sheet)
        root.requestedTheme = .dark
        root.isTabStop = true
        root.padding = Thickness(left: 28, top: 20, right: 28, bottom: 26)
        try? AutomationProperties.setName(root, L10n.tr("Share Cra with a friend"))
        let stack = StackPanel()
        stack.orientation = .vertical
        stack.horizontalAlignment = .center

        let closeGlyph = FontIcon()
        closeGlyph.glyph = "\u{E711}"  // Cancel
        closeGlyph.fontSize = 13
        closeGlyph.foreground = UI.brush(255, 255, 255, alpha: 204)
        let closeButton = UI.button(closeGlyph) { [weak self] in self?.close() }
        closeButton.horizontalAlignment = .right
        try? AutomationProperties.setName(closeButton, L10n.tr("Close"))
        root.children.append(closeButton)

        if let data = Self.markPNG(), let bitmap = Pixels.decode(data, side: 128)?.bitmap() {
            let mark = UI.image(bitmap, size: 64)
            mark.margin = Thickness(left: 0, top: 4, right: 0, bottom: 0)
            stack.children.append(mark)
        }
        let title = UI.text("Share Cra\nwith a friend", size: 40, color: UI.brush(255, 255, 255), trimmed: false)
        title.fontWeight = UWP.FontWeight(weight: 900)
        title.textAlignment = .center
        title.lineHeight = 42
        title.horizontalAlignment = .center
        title.margin = Thickness(left: 0, top: 14, right: 0, bottom: 0)
        stack.children.append(title)
        let thanks = UI.text(L10n.tr("Thanks for sharing Cra!"), size: 15, color: UI.brush(255, 255, 255, alpha: 217), trimmed: false)
        thanks.horizontalAlignment = .center
        thanks.margin = Thickness(left: 0, top: 14, right: 0, bottom: 0)
        stack.children.append(thanks)
        stack.children.append(ticket())

        let shareGlyph = FontIcon()
        shareGlyph.glyph = WinGlyph.code("square.and.arrow.up")
        shareGlyph.fontSize = 13
        let shareRow = StackPanel()
        shareRow.orientation = .horizontal
        shareRow.spacing = 6
        shareRow.children.append(shareGlyph)
        let shareLabel = UI.text(L10n.tr("Share…"), size: 13, color: UI.brush(255, 255, 255, alpha: 217), trimmed: false)
        shareLabel.fontWeight = UWP.FontWeight(weight: 500)
        shareRow.children.append(shareLabel)
        shareGlyph.foreground = UI.brush(255, 255, 255, alpha: 217)
        let shareButton = UI.button(shareRow) { [weak self] in self?.share() }
        shareButton.horizontalAlignment = .center
        shareButton.margin = Thickness(left: 0, top: 18, right: 0, bottom: 0)
        try? AutomationProperties.setName(shareButton, L10n.tr("Share…"))
        stack.children.append(shareButton)

        root.children.append(stack)
        root.keyDown.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            if Int32(truncatingIfNeeded: args.key.rawValue) == 0x1B {  // Escape
                args.handled = true
                self.close()
            }
        }
    }

    /// The ticket: the message and the link, then COPY LINK on a green band, inside a torn outline.
    private func ticket() -> UIElement {
        let width = ShareCraTicket.width
        let grid = self.ticketGrid, shape = self.shape, band = self.band, rim = self.rim
        grid.width = width
        grid.margin = Thickness(left: 0, top: 26, right: 0, bottom: 0)
        shape.fill = Self.brush(ShareCraTicket.ticket)
        band.fill = Self.brush(ShareCraTicket.green, alpha: 191)
        rim.stroke = Self.brush(ShareCraTicket.green)
        rim.strokeThickness = 1.5
        // The outline lives on canvases, which take no room: Paths sized by their geometry fed the grid's height back
        // into the sizeChanged that draws them, and WinUI stopped Cra with a layout cycle (PC test, 13 Dec 2026).
        let ground = Canvas(), outline = Canvas()
        ground.isHitTestVisible = false
        outline.isHitTestVisible = false
        ground.children.append(shape)
        ground.children.append(band)
        outline.children.append(rim)
        grid.children.append(ground)

        let content = StackPanel()
        content.orientation = .vertical
        let words = StackPanel()
        words.orientation = .vertical
        words.spacing = 16
        words.padding = Thickness(left: 16, top: 28, right: 16, bottom: 24)
        for text in [ShareCra.message, ShareCra.link] {
            let line = UI.text(text, size: 14, color: UI.brush(255, 255, 255), trimmed: false)
            line.textWrapping = .wrap
            words.children.append(line)
        }
        content.children.append(words)
        copyTitle.fontWeight = UWP.FontWeight(weight: 700)
        copyTitle.horizontalAlignment = .center
        let copy = UI.button(copyTitle, fill: Self.brush(ShareCraTicket.green), padding: Thickness(left: 0, top: 6, right: 0, bottom: 6)) { [weak self] in
            self?.copyLink()
        }
        copy.horizontalAlignment = .stretch
        copy.horizontalContentAlignment = .center
        copy.minHeight = 30
        copy.margin = Thickness(left: 8, top: 8, right: 8, bottom: 12)
        try? AutomationProperties.setName(copy, L10n.tr("Copy Link"))
        content.children.append(copy)
        copyButton = copy
        grid.children.append(content)
        grid.children.append(outline)

        // The outline follows the ticket's height, which its wrapped lines decide.
        grid.sizeChanged.addHandler { [weak self] _, _ in
            guard let self, let copy = self.copyButton else { return }
            let grid = self.ticketGrid, shape = self.shape, band = self.band, rim = self.rim
            let height = grid.actualHeight
            shape.data = Self.geometry(ShareCraTicket.outline(width: width, height: height))
            rim.data = Self.geometry(ShareCraTicket.outline(width: width, height: height))
            // The band starts 8 above COPY LINK, as the Mac's padding round the button.
            let top = height - copy.actualHeight - 20
            band.data = Self.geometry(ShareCraTicket.band(width: width, height: height, top: top))
        }
        return grid
    }

    /// Cra's mark in colour, beside Cra.exe (resources/brand, copied by build.ps1).
    static func markPNG() -> Data? {
        let brand = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("brand")
        return (try? Data(contentsOf: brand.appendingPathComponent("cra-mark@2x.png")))
            ?? (try? Data(contentsOf: brand.appendingPathComponent("cra-mark.png")))
    }

    private static func geometry(_ points: [CGPoint]) -> PathGeometry {
        let geometry = PathGeometry()
        guard let first = points.first else { return geometry }
        let figure = PathFigure()
        figure.startPoint = WindowsFoundation.Point(x: Float(first.x), y: Float(first.y))
        figure.isClosed = true
        figure.isFilled = true
        let segments = PathSegmentCollection()
        for point in points.dropFirst() {
            let line = LineSegment()
            line.point = WindowsFoundation.Point(x: Float(point.x), y: Float(point.y))
            segments.append(line)
        }
        figure.segments = segments
        let figures = PathFigureCollection()
        figures.append(figure)
        geometry.figures = figures
        return geometry
    }

    private func copyLink() {
        guard WinShell.copy(ShareCra.link) else { return }
        copyTitle.text = ShareCraTicket.buttonTitle(copied: true)
        try? copyTimer?.stop()
        guard let timer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer() else { return }
        timer.interval = TimeSpan(duration: Int64(ShareCraTicket.copiedSeconds * 10_000_000))
        timer.isRepeating = false
        timer.tick.addHandler { [weak self] _, _ in
            guard let self else { return }
            self.copyTitle.text = ShareCraTicket.buttonTitle(copied: false)
            self.copyTimer = nil
        }
        copyTimer = timer
        try? timer.start()
    }
}
