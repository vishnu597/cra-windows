import CraCEFWin
import CraCore
import Foundation
import UWP
import WinAppSDK
import WinSDK
import WindowsFoundation
import WinUI

/// A borderless window owned by the browser window, so its XAML floats over the page
/// (Chromium's child windows sit above anything XAML draws in the browser window itself, the
/// reason HostWindow keeps its XAML to the sidebar): the command bar (CommandBarPanel on the
/// Mac) and the find bar (FindBarPanel).
///
/// Main thread only, like the XAML it holds.
final class FloatingWindow {
    private let appWindow: AppWindow
    /// Keep a text prompt over the owned panel which requested it.
    var dialogOwner: AppWindow { appWindow }
    let hwnd: UInt
    private let xaml = DesktopWindowXamlSource()
    private var poll: WinAppSDK.DispatcherQueueTimer?
    private var wasInFront = false
    /// Shown but out of sight until its content is drawn (`show(focus:drawn:)`).
    private var firstDraw: FirstDraw?
    /// The client area the XAML was last sized to.
    private var filled: SizeInt32?
    private var frames: EventCleanup?
    private var drawLimit: WinAppSDK.DispatcherQueueTimer?
    private var onDrawn: (() -> Void)?
    /// The content's own background, for the window to show until the content does (`setGround`).
    private var ground: UInt32?
    /// Another window came to the front (a click on the page or another app), or Alt+F4. Set,
    /// the window watches for that while it is shown (the command bar closes); nil, it stays
    /// up behind other windows (the find bar).
    var onDeactivate: (() -> Void)?
    /// Alt+F4 when there's no `onDeactivate`.
    var onClose: (() -> Void)?

    convenience init(owner: HostWindow, content: UIElement) throws {
        try self.init(owner: owner.appWindow, content: content)
    }

    /// Owned by any of Cra's windows (Settings is an AppWindow of its own).
    init(owner: AppWindow, content: UIElement) throws {
        guard let presenter = try OverlappedPresenter.create() else { throw FloatingWindowError.noPresenter }
        presenter.isResizable = false
        presenter.isMaximizable = false
        presenter.isMinimizable = false
        // A border without a title bar: Windows 11 rounds it and gives it a shadow.
        try presenter.setBorderAndTitleBar(true, false)
        guard let window = try AppWindow.create(presenter, owner.id) else { throw FloatingWindowError.noWindow }
        appWindow = window
        hwnd = UInt(window.id.value)
        appWindow.isShownInSwitchers = false
        try xaml.initialize(appWindow.id)
        xaml.content = content
        appWindow.closing.addHandler { [weak self] _, args in
            args?.cancel = true
            if let deactivate = self?.onDeactivate { deactivate() } else { self?.onClose?() }
        }
    }

    var isVisible: Bool { appWindow.isVisible }

    /// Places the window: `origin` its client area's top left on screen, `size` that area, in
    /// physical pixels.
    func place(origin: PointInt32, size: SizeInt32) {
        let wanted = FloatingPlacement(x: Int(origin.x), y: Int(origin.y), width: Int(size.width), height: Int(size.height))
        // In one step (FloatingPlacement), not by resizeClient: it sizes the frame as if the window had a title bar,
        // which left an unpainted strip under the content for a frame. A move to a monitor of another scale changes
        // the border, so it is measured again.
        for _ in 0..<2 {
            let position = appWindow.position, outer = appWindow.size, inner = appWindow.clientSize
            let now = FloatingPlacement(x: Int(position.x), y: Int(position.y), width: Int(outer.width), height: Int(outer.height))
            guard let frame = FloatingPlacement.move(client: wanted, outer: now,
                                                     inner: (width: Int(inner.width), height: Int(inner.height))) else { break }
            try? appWindow.moveAndResize(RectInt32(x: Int32(frame.x), y: Int32(frame.y),
                                                   width: Int32(frame.width), height: Int32(frame.height)))
        }
        let client = appWindow.clientSize
        if filled.map({ $0.width != client.width || $0.height != client.height }) ?? true {
            filled = client
            try? xaml.siteBridge?.moveAndResize(RectInt32(x: 0, y: 0, width: client.width, height: client.height))
        }
    }

    /// The window's own edge in a card's colours: Windows draws a light line round a window that doesn't say it is dark.
    /// Whether Windows draws `rim` round it (Windows 11); otherwise the card draws its own.
    @MainActor
    func paintFrame(_ ground: RGB, rim: RGB) -> Bool {
        func pack(_ c: RGB) -> UInt32 { UInt32(UI.byte(c.r)) << 16 | UInt32(UI.byte(c.g)) << 8 | UInt32(UI.byte(c.b)) }
        return cra_window_paint_dark_frame(hwnd, pack(ground), pack(rim)) != 0
    }

    /// Shows the content's background, not white, wherever the content isn't on screen yet: XAML can have begun its
    /// first frames (FirstDraw) well before they reach the screen, as while Cra is still starting (PR #284's PC test).
    @MainActor
    func setGround(_ ground: RGB, rim: RGB) {
        self.ground = UInt32(UI.byte(ground.r)) << 16 | UInt32(UI.byte(ground.g)) << 8 | UInt32(UI.byte(ground.b))
        _ = paintFrame(ground, rim: rim)
    }

    /// Shows the window in front and gives its XAML the keyboard; `focus` then focuses a field.
    func show(focus: @escaping () -> Void) {
        try? appWindow.show(true)
        if let bridge = xaml.siteBridge, let window = HWND(bitPattern: UInt(bridge.windowId.value)) {
            _ = SetFocus(window)
        }
        focus()
        wasInFront = false
        startWatching()
    }

    /// `show(focus:)` for a window's first time: a new window is white until its XAML's first frame, so it stays out
    /// of sight until then (FirstDraw decides). `drawn` runs as it comes into sight.
    func show(focus: @escaping () -> Void, drawn: @escaping () -> Void) {
        showOnceDrawn(drawn) { show(focus: focus) }
    }

    /// `showInactive()` for a window's first time, out of sight until its XAML's first frame.
    func showInactiveOnceDrawn() {
        showOnceDrawn({}) { showInactive() }
    }

    private func showOnceDrawn(_ drawn: @escaping () -> Void, _ show: () -> Void) {
        reveal()
        firstDraw = FirstDraw()
        onDrawn = drawn
        cra_window_set_cloaked(hwnd, 1)
        show()
        if let ground { cra_window_set_fill(hwnd, ground) }
        frames = CompositionTarget.rendering.addHandler { [weak self] _, _ in
            guard let self else { return }
            let loaded = (self.xaml.content as? FrameworkElement)?.isLoaded ?? true
            if self.firstDraw?.frame(loaded: loaded) == true { self.reveal() }
        }
        guard let timer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer() else { return reveal() }
        timer.interval = TimeSpan(duration: Int64(FirstDraw.limit * 10_000_000))
        timer.isRepeating = false
        timer.tick.addHandler { [weak self] _, _ in
            if self?.firstDraw?.timeUp() == true { self?.reveal() }
        }
        drawLimit = timer
        try? timer.start()
    }

    /// Lets a window kept out of sight be seen.
    private func reveal() {
        guard firstDraw != nil else { return }
        firstDraw = nil
        frames?.dispose()
        frames = nil
        try? drawLimit?.stop()
        drawLimit = nil
        cra_window_set_cloaked(hwnd, 0)
        let drawn = onDrawn
        onDrawn = nil
        drawn?()
    }

    /// Shows the window without taking the front or the keyboard (a toast).
    func showInactive() {
        try? appWindow.show(false)
    }

    /// The pointer is over the window.
    var hasPointer: Bool {
        var cursor = POINT(), frame = RECT()
        guard GetCursorPos(&cursor), GetWindowRect(HWND(bitPattern: hwnd), &frame) else { return false }
        return cursor.x >= frame.left && cursor.x < frame.right && cursor.y >= frame.top && cursor.y < frame.bottom
    }

    func hide() {
        stopWatching()
        try? appWindow.hide()
        onDrawn = nil
        reveal()
    }

    /// Hides it and lets the window and its XAML go (a dialog's card, made for one question).
    func destroy() {
        hide()
        try? xaml.close()
        try? appWindow.destroy()
    }

    /// Windows has no event for another window taking the front from this one that reaches us
    /// here (WM_ACTIVATE goes to the window procedure AppWindow owns), so the window looks every
    /// tenth of a second while it is open, which costs nothing measurable.
    private func startWatching() {
        stopWatching()
        guard onDeactivate != nil else { return }
        poll = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer()
        poll?.interval = TimeSpan(duration: 100 * 10_000)
        poll?.isRepeating = true
        poll?.tick.addHandler { [weak self] _, _ in self?.checkFront() }
        try? poll?.start()
    }

    private func stopWatching() {
        try? poll?.stop()
        poll = nil
    }

    private func checkFront() {
        let front = UInt(bitPattern: GetForegroundWindow())
        if front == hwnd {
            wasInFront = true
        } else if wasInFront {
            stopWatching()
            onDeactivate?()
        }
    }
}

enum FloatingWindowError: Swift.Error {
    case noPresenter
    case noWindow
}
