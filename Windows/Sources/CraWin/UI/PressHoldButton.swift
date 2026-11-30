import CraCore
import Foundation
import WinAppSDK
import WindowsFoundation
import WinSDK
import WinUI

/// A held press on a button (CraCore PressHold, the Mac's ButtonHold): WinUI's buttons here click
/// on the press (UI.button), so the press starts timing and the mouse button is watched. A release
/// before the delay runs the button's action; held past it, `hold` runs (Back and Forward open
/// their history menu) and the release does nothing more. A key press acts at once.
@MainActor
enum PressHoldButton {
    private static var timer: DispatcherQueueTimer?

    static func press(_ action: @escaping @MainActor () -> Void, hold: (@MainActor () -> Void)?) {
        try? timer?.stop()
        timer = nil
        let start = GetTickCount64()
        func step() -> PressHold.Step {
            PressHold.step(elapsed: Double(GetTickCount64() &- start) / 1000, down: mouseDown(), holds: hold != nil)
        }
        switch step() {
        case .click: return action()
        case .hold: return hold?() ?? action()
        case .wait: break
        }
        guard let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil, let t = try? queue.createTimer() else {
            return action()
        }
        t.interval = TimeSpan(duration: 16 * 10_000)
        t.isRepeating = true
        t.tick.addHandler { _, _ in
            let now = step()
            guard now != .wait else { return }
            try? timer?.stop()
            timer = nil
            if now == .hold { hold?() } else { action() }
        }
        try? t.start()
        timer = t
    }

    /// The primary mouse button is down (the right one with the buttons swapped).
    private static func mouseDown() -> Bool {
        GetAsyncKeyState(GetSystemMetrics(23) != 0 ? 0x02 : 0x01) < 0  // SM_SWAPBUTTON, VK_RBUTTON, VK_LBUTTON
    }

    /// `menu` under `button`, as a right-click would show it.
    static func show(_ menu: MenuFlyout?, at button: FrameworkElement) {
        guard let menu else { return }
        try? menu.showAt(button)
    }
}
