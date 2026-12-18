import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinUI

/// Arc's Peek badge on a favorite tile (the Mac's FavoritePeekBadge, #381, #1767): while a Peek
/// opened from the favorite is up, a 20 DIP square, white (black on a dark space) with 6 DIP
/// corners and the peeked page's 16 DIP favicon, stands 16 DIPs in from the tile's right edge and
/// 4 DIPs above its top. It springs out of the tile's middle from a tenth of its size and clear,
/// overshooting its corner (FavoritePeekBadgeMotion's spring, stepped here), and eases back into
/// the middle in 0.1 s when the Peek ends. Before the page has an icon it holds Arc's grey square.
@MainActor
final class FavoritePeekBadgeWin {
    static let side = 20.0
    let body = Border()
    private let transform = CompositeTransform()
    private(set) var tileID: UUID?
    private var iconKey: String?
    private var timer: WinAppSDK.DispatcherQueueTimer?
    private var started = 0.0
    private var entering = true
    /// Where the badge was when it turned round, 0 at the middle and 1 at the corner.
    private var leaveFrom = 1.0
    private var progress = 0.0
    private weak var tile: FrameworkElement?

    init() {
        body.width = Self.side
        body.height = Self.side
        body.cornerRadius = CornerRadius(topLeft: 6, topRight: 6, bottomRight: 6, bottomLeft: 6)
        body.isHitTestVisible = false
        body.horizontalAlignment = .right
        body.verticalAlignment = .top
        body.margin = Thickness(left: 0, top: -4, right: 16 - Self.side, bottom: 0)
        transform.centerX = Self.side / 2
        transform.centerY = Self.side / 2
        body.renderTransform = transform
        body.opacity = 0
        try? AutomationProperties.setName(body, "Peek")
    }

    /// The badge on `tileID`'s tile (`tile`, laid out in the favorites grid at `row`, `column`) with
    /// the peeked page's icon, or going (nil). Called on each build of the grid.
    func place(on id: UUID?, tile: FrameworkElement?, row: Int, column: Int, iconKey key: String?, dark: Bool,
               favicons: Favicons, in grid: Grid) {
        if let id, id != tileID || !entering {
            tileID = id
            entering = true
            start()
        } else if id == nil, tileID != nil, entering {
            entering = false
            leaveFrom = progress
            start()
        }
        guard tileID != nil else { return }
        body.visibility = .visible
        if let tile { self.tile = tile }
        iconKey = key
        body.background = dark ? UI.brush(0, 0, 0) : UI.brush(255, 255, 255)
        if let bitmap = favicons.bitmap(forKey: key, onDark: dark) {
            body.child = UI.image(bitmap, size: 16)
        } else {
            // Arc's grey square where the icon will be, the badge's opposite colour at 13 %.
            let square = Border()
            let p = Double(FavoritePeekBadgeMotion.placeholderSide), r = Double(FavoritePeekBadgeMotion.placeholderCorner)
            square.width = p
            square.height = p
            square.cornerRadius = CornerRadius(topLeft: r, topRight: r, bottomRight: r, bottomLeft: r)
            let v: UInt8 = dark ? 255 : 0
            square.background = UI.brush(v, v, v, alpha: UI.byte(Double(FavoritePeekBadgeMotion.placeholderOpacity)))
            body.child = square
        }
        guard body.parent == nil else { return }
        grid.children.append(body)
        try? Grid.setRow(body, Int32(row))
        try? Grid.setColumn(body, Int32(column))
        try? Canvas.setZIndex(body, 20)
    }

    private func start() {
        started = ProcessInfo.processInfo.systemUptime
        if WinAppearance.reduceMotion { return finish() }
        if timer == nil {
            guard let made = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer() else { return finish() }
            made.interval = WindowsFoundation.TimeSpan(duration: 16 * 10_000)
            made.isRepeating = true
            made.tick.addHandler { [weak self] _, _ in self?.frame() }
            timer = made
        }
        try? timer?.start()
        frame()
    }

    private func frame() {
        let t = ProcessInfo.processInfo.systemUptime - started
        if entering {
            progress = FavoritePeekBadgeMotion.springProgress(at: t)
            if t >= FavoritePeekBadgeMotion.springSettles { return finish() }
        } else {
            let out = FavoritePeekBadgeMotion.outDuration
            progress = leaveFrom * (1 - TimingCurve.easeOut.progress(at: t / out))
            if t >= out { return finish() }
        }
        draw()
    }

    private func finish() {
        try? timer?.stop()
        progress = entering ? 1 : 0
        draw()
        // Gone: hidden until the grid's next build drops it.
        if !entering {
            tileID = nil
            body.visibility = .collapsed
        }
    }

    /// The badge `progress` of the way from the tile's middle at a tenth of its size to its corner.
    private func draw() {
        let w = tile?.actualWidth ?? 0, h = tile?.actualHeight ?? 0
        let badge = CGRect(x: w - 16, y: -4, width: Self.side, height: Self.side)
        let o = FavoritePeekBadgeMotion.offset(badge: badge, tile: CGRect(x: 0, y: 0, width: w, height: h))
        let p = progress, small = Double(FavoritePeekBadgeMotion.smallScale)
        transform.translateX = Double(o.dx) * (1 - p)
        transform.translateY = Double(o.dy) * (1 - p)
        let s = max(small, small + (1 - small) * p)
        transform.scaleX = s
        transform.scaleY = s
        body.opacity = min(1, max(0, p))
    }
}
