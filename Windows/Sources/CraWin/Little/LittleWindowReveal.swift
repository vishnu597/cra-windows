import CraCore
import Foundation
import WinAppSDK
import WindowsFoundation
import WinSDK

/// Windows cannot apply the Mac window server transform. Reveal a progressively
/// larger region of a fully laid out Little Window, without resizing the page,
/// generating navigation events or changing the user's saved window dimensions.
/// HostWindow creates and closes this on its UI thread. Its DispatcherQueueTimer
/// delivers each intermediate frame on that same thread, like the other WinUI
/// callbacks on HostWindow.
final class LittleWindowReveal {
    private let hwnd: UInt
    private let start = ProcessInfo.processInfo.systemUptime
    private let bounds: CGRect
    private let pointer: CGPoint
    private var timer: WinAppSDK.DispatcherQueueTimer?
    private var clipped = false

    init?(hwnd: UInt, dispatcher: WinAppSDK.DispatcherQueue) {
        var r = RECT(), p = POINT()
        guard let handle = HWND(bitPattern: hwnd), GetWindowRect(handle, &r), GetCursorPos(&p),
              r.right > r.left, r.bottom > r.top, let timer = try? dispatcher.createTimer() else { return nil }
        self.hwnd = hwnd
        self.bounds = CGRect(x: Double(r.left), y: Double(r.top), width: Double(r.right - r.left), height: Double(r.bottom - r.top))
        self.pointer = CGPoint(x: Double(p.x), y: Double(p.y))
        self.timer = timer
        timer.interval = TimeSpan(duration: 16 * 10_000)
        timer.isRepeating = true
        timer.tick.addHandler { [weak self] _, _ in self?.tick() }
        do { try timer.start() } catch { return nil }
        tick()
    }

    private func tick() {
        guard let handle = HWND(bitPattern: hwnd) else { return finish() }
        var current = RECT()
        guard GetWindowRect(handle, &current), !IsIconic(handle),
              Double(current.right - current.left) == Double(bounds.width),
              Double(current.bottom - current.top) == Double(bounds.height) else { return finish() }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        let visible = LittleWindowGrowth.visibleRect(frame: bounds, pointer: pointer, after: elapsed)
        guard visible.width < bounds.width, elapsed < 0.25 else { return finish() }
        let radius = Int32(max(8, GetDpiForWindow(handle) / 6))
        guard let region = CreateRoundRectRgn(Int32(floor(visible.minX)), Int32(floor(visible.minY)),
                                              Int32(ceil(visible.maxX)) + 1, Int32(ceil(visible.maxY)) + 1,
                                              radius, radius) else { return finish() }
        // SetWindowRgn takes ownership only on success.
        guard SetWindowRgn(handle, region, true) != 0 else {
            _ = DeleteObject(UnsafeMutableRawPointer(region))
            return finish()
        }
        clipped = true
    }

    func finish() {
        try? timer?.stop()
        timer = nil
        if clipped, let handle = HWND(bitPattern: hwnd) { _ = SetWindowRgn(handle, nil, true) }
        clipped = false
    }
}
