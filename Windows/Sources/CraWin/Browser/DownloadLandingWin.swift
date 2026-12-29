import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinSDK
import WinUI

/// The temporary Library button a download flies to over a page without a sidebar.
/// The panel is shown without activation. The owner opens Downloads only on a click.
@MainActor
final class DownloadLandingWin {
    private typealias M = DownloadLandingButton
    private weak var host: HostWindow?
    private let dispatcher: WinAppSDK.DispatcherQueue
    private let button: Button
    private let symbol = FontIcon()
    private let mark = FontIcon()
    private let bounce = CompositeTransform()
    private let hop = CompositeTransform()
    private let reduced = WinAppearance.reduceMotion
    private var panel: FloatingWindow?
    private var timer: WinAppSDK.DispatcherQueueTimer?
    private var started = ProcessInfo.processInfo.systemUptime
    private var landing = 0.0
    private let available: @MainActor () -> Bool
    private let open: @MainActor () -> Void

    init?(owner: HostWindow, dispatcher: WinAppSDK.DispatcherQueue,
          available: @escaping @MainActor () -> Bool, open: @escaping @MainActor () -> Void) {
        self.host = owner
        self.dispatcher = dispatcher
        self.available = available
        self.open = open
        let icon = Grid()
        icon.width = Double(M.size)
        icon.height = Double(M.size)
        symbol.glyph = WinGlyph.code("arrow.down.circle")
        symbol.fontSize = 22
        symbol.foreground = UI.brush(255, 255, 255)
        symbol.horizontalAlignment = .center
        symbol.verticalAlignment = .center
        symbol.renderTransform = bounce
        icon.children.append(symbol)
        mark.glyph = "\u{E915}"
        mark.fontSize = 10
        mark.foreground = UI.brush(149, 196, 255)
        mark.horizontalAlignment = owner.sidebarSide == .right ? .left : .right
        mark.verticalAlignment = .top
        mark.margin = Thickness(left: 3, top: 3, right: 3, bottom: 0)
        mark.renderTransform = hop
        icon.children.append(mark)
        button = UI.button(icon, fill: UI.brush(M.fill), padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) {}
        let corner = Double(M.corner)
        button.cornerRadius = CornerRadius(topLeft: corner, topRight: corner, bottomRight: corner, bottomLeft: corner)
        guard let window = try? FloatingWindow(owner: owner, content: button) else { return nil }
        panel = window
        window.setGround(M.fill, rim: M.fill)
        window.onClose = { [weak self] in self?.close() }
        try? AutomationProperties.setName(button, L10n.tr("Downloads"))
        ArcTip.set(button, L10n.tr("Downloads"))
        button.click.addHandler { [weak self] _, _ in
            guard let self, self.panel != nil else { return }
            self.close()
            self.open()
        }
    }

    /// Client coordinates in pixels become DIPs first. Only the final frame is rounded.
    private func geometry() -> (button: CGRect, badge: CGPoint)? {
        guard let host else { return nil }
        let f = host.contentFrame, scale = host.scale
        let rect = CGRect(x: Double(f.x) / scale, y: Double(f.y) / scale,
                          width: Double(f.width) / scale, height: Double(f.height) / scale)
        return M.topDown(page: rect, right: host.sidebarSide == .right)
    }

    func launch(from: POINT) {
        guard let host, let handle = HWND(bitPattern: host.hwnd), let layout = geometry(),
              let timer = try? dispatcher.createTimer() else { return close() }
        let scale = host.scale
        var target = POINT(x: Int32((Double(layout.badge.x) * scale).rounded()), y: Int32((Double(layout.badge.y) * scale).rounded()))
        _ = ClientToScreen(handle, &target)
        landing = DownloadFlight.launch(owner: host.hwnd, from: from, to: target, scale: scale,
                                         dispatcher: dispatcher, landed: Double(M.badge))
        started = ProcessInfo.processInfo.systemUptime
        self.timer = timer
        timer.interval = TimeSpan(duration: reduced ? 100 * 10_000 : 16 * 10_000)
        timer.isRepeating = true
        timer.tick.addHandler { [weak self] _, _ in self?.frame() }
        frame()
        guard let panel else { return }
        panel.showInactive()
        do { try timer.start() } catch { close() }
    }

    private func frame() {
        guard let host, let panel, let handle = HWND(bitPattern: host.hwnd), IsWindowVisible(handle),
              !IsIconic(handle), available(), let layout = geometry() else { return close() }
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        let t = elapsed - landing
        let visible = M.fraction(at: elapsed, landing: landing, reducedMotion: reduced)
        if visible <= 0 && elapsed > M.stays { return close() }
        // Grow the clipped area from the edge. No hit target extends into another app.
        let right = host.sidebarSide == .right
        let slide = Double(M.inset + M.size) * (1 - visible)
        let scale = host.scale
        let edge = Double(layout.button.minX)
        let left = right ? edge + min(slide, Double(M.inset + M.size) - 1) : edge - min(slide, Double(M.inset))
        var point = POINT(x: Int32((left * scale).rounded()),
                          y: Int32((Double(layout.button.minY) * scale).rounded()))
        _ = ClientToScreen(handle, &point)
        let size = Int32((Double(M.size) * scale).rounded())
        let clipped = Int32((max(0, slide - Double(M.inset)) * scale).rounded())
        panel.place(origin: PointInt32(x: point.x, y: point.y), size: SizeInt32(width: max(1, size - clipped), height: size))
        if !reduced {
            bounce.translateY = DownloadLanding.offset(after: max(0, t), glyph: true)
            hop.translateY = DownloadLanding.offset(after: max(0, t), glyph: false)
        }
        mark.opacity = t < 0 ? 0 : reduced ? 1 : min(1, t / DownloadLanding.fade)
    }

    func close() {
        try? timer?.stop()
        timer = nil
        let panel = self.panel
        self.panel = nil
        panel?.hide()
        // Let the click leave WinUI before destroying its window.
        if let panel { _ = try? dispatcher.tryEnqueue { panel.destroy() } }
    }
}
