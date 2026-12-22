import CraCore
import Foundation
import UWP
import WinAppSDK
import WinSDK
import WindowsFoundation
import WinUI

/// Arc's toast (the Mac's ShinyToast): a short confirmation at the top right of the page,
/// "Copied Current URL" or "Screenshot Copied to Clipboard" with a Save button, in Arc 1.177's
/// look (CraCore's ToastTones, #1531): the space's colours at 80 % under a sheen, semibold text.
/// Its window is opaque, so it paints what Arc's shows over the page's background. It floats in a window of its own that never takes the
/// keyboard, and goes 4.85 s after the last message, or once the pointer leaves it. One shown
/// with `onClose` (the slow-response notice) stays until its ✕ is pressed or it is hidden. A drag up,
/// or two fingers swiped up on a touchpad, sends a timed one away (ToastSwipe, #1967).
@MainActor
final class ToastView {
    struct Action {
        let title: String
        let run: @MainActor () -> Void
    }

    /// The toast's fill, to the window's edges: Windows rounds the window, and anything rounder in it leaves the bare
    /// window showing at the corners.
    private let root = Border()
    /// The one-pixel outline, along the window's own corners.
    private let outline = Border()
    /// Windows 11's window corners, in DIPs (Arc's toast has 12, ToastTones.cornerRadius).
    private static let windowCorner = 8.0
    /// Chromium's classic scrollbar on Windows, in DIPs.
    private static let scrollbar = 15.0

    private let label = TextBlock()
    private let buttonLabel = TextBlock()
    private var button: Button!
    private var closeButton: Button!
    private let closeGlyph = FontIcon()
    private var action: Action?
    /// The ✕'s: set while the toast stays until it is closed.
    private var onClose: (() -> Void)?
    /// What is up, to place again when the window moves.
    private var shown: (text: String, theme: SpaceTheme, page: String?)?
    private var window: FloatingWindow?
    private var timer: WinAppSDK.DispatcherQueueTimer?
    /// The button held on the toast, and where the pointer was at the last move of it.
    private var drag = ToastSwipe()
    private var dragPoint: (x: Double, y: Double)?
    private var wheel = ToastWheelSwipe()
    /// The page's frame on screen in physical pixels, and the scale: where the toast goes.
    private let page: () -> (left: Int32, top: Int32, right: Int32, scale: Double)?
    /// The window the toast belongs to, which takes the front back when the button is pressed.
    private let owner: UInt

    init(owner: HostWindow, page: @escaping () -> (left: Int32, top: Int32, right: Int32, scale: Double)?) {
        self.page = page
        self.owner = owner.hwnd
        build()
        do {
            window = try FloatingWindow(owner: owner, content: root)
            window?.onClose = { [weak self] in
                // Alt+F4 on it: as its ✕.
                let closed = self?.onClose
                self?.hide()
                closed?()
            }
        } catch {
            print("The toast's window could not be made: \(error)")
        }
    }

    var isShown: Bool { window?.isVisible == true }
    /// What the toast says while it shows (the full-screen hint asks whether it is still the one up).
    var shownText: String? { isShown ? shown?.text : nil }
    /// Up until its ✕ (or `hide`).
    var isPersistent: Bool { isShown && onClose != nil }

    /// `onClose`: the toast stays up, with a ✕ that hides it and calls this.
    /// `pageBackground`: the page's colour (`#RRGGBB`), which Arc's toast shows through.
    func show(_ text: String, action: Action? = nil, theme: SpaceTheme, pageBackground: String? = nil,
              onClose: (() -> Void)? = nil) {
        guard let window, let page = page() else { return }
        self.action = action
        self.onClose = onClose
        shown = (text, theme, pageBackground)
        let tones = ToastTones(colors: theme.resolved(systemDark: WinAppearance.isDark).colors)
        let paint = tones.opaque(over: pageBackground)
        func brush(_ c: RGB, alpha: UInt8 = 255) -> SolidColorBrush {
            UI.brush(UI.byte(c.r), UI.byte(c.g), UI.byte(c.b), alpha: alpha)
        }
        // Arc's sheen, top to bottom, over the fill as the page shows it.
        let fill = LinearGradientBrush()
        fill.startPoint = WindowsFoundation.Point(x: 0, y: 0)
        fill.endPoint = WindowsFoundation.Point(x: 0, y: 1)
        for (offset, color) in [(0.0, paint.top), (1.0, paint.bottom)] {
            let stop = GradientStop()
            stop.color = brush(color).color
            stop.offset = offset
            fill.gradientStops.append(stop)
        }
        root.background = fill
        outline.borderBrush = brush(paint.outline)
        label.text = text
        label.foreground = brush(tones.text)
        buttonLabel.foreground = brush(tones.text)
        button.background = brush(tones.text, alpha: 40)
        _ = button.resources.insert("ButtonBackgroundPointerOver", brush(tones.text, alpha: 60))
        _ = button.resources.insert("ButtonBackgroundPressed", brush(tones.text, alpha: 80))
        buttonLabel.text = action?.title ?? ""
        button.visibility = action == nil ? .collapsed : .visible
        closeGlyph.foreground = brush(tones.text)
        _ = closeButton.resources.insert("ButtonBackgroundPointerOver", brush(tones.text, alpha: 30))
        _ = closeButton.resources.insert("ButtonBackgroundPressed", brush(tones.text, alpha: 50))
        closeButton.visibility = onClose == nil ? .collapsed : .visible

        // Its text's width decides its own: 12 either side, then the button and 8 around it.
        let infinite = WindowsFoundation.Size(width: .infinity, height: .infinity)
        try? label.measure(infinite)
        var width = Double(label.desiredSize.width).rounded(.up) + 2 * Double(ToastStyle.padding)
        if action != nil {
            try? button.measure(infinite)
            // Its desired size has the gap before it (its margin).
            width += Double(button.desiredSize.width).rounded(.up)
                - Double(ToastStyle.padding) + Double(ToastStyle.height - ToastStyle.buttonHeight) / 2
        }
        if onClose != nil {
            // The ✕ ends the row as the button does: (42 - 26) / 2 from the edge.
            if action == nil { width += Double(ToastStyle.height - ToastStyle.closeSize) / 2 - Double(ToastStyle.padding) }
            width += Double(ToastStyle.closeGap) + Double(ToastStyle.closeSize)
        }
        let scale = page.scale
        let w = Int32((width * scale).rounded()), h = Int32((Double(ToastStyle.height) * scale).rounded())
        // Clear of Chromium's scrollbar, which on Windows takes room at the page's edge (the
        // Mac's overlays it).
        let inset = Double(ToastStyle.trailingInset) + Self.scrollbar
        let x = page.right - Int32((inset * scale).rounded()) - w
        let y = page.top + Int32((Double(ToastStyle.topInset) * scale).rounded())
        window.place(origin: PointInt32(x: max(page.left, x), y: y), size: SizeInt32(width: w, height: h))
        window.showInactive()
        if onClose == nil {
            restartTimer()
        } else {
            try? timer?.stop()
            timer = nil
        }
    }

    /// Without calling `onClose`: whoever hides it knows.
    func hide() {
        try? timer?.stop()
        timer = nil
        action = nil
        onClose = nil
        shown = nil
        endDrag()
        giveBackFront()
        window?.hide()
    }

    /// A press on the toast made it the active window: its own window takes the front, and its page the keyboard, back. Left
    /// to Windows, the keys stay with the toast after it is hidden.
    private func giveBackFront() {
        guard let window, UInt(bitPattern: GetForegroundWindow()) == window.hwnd, let front = HWND(bitPattern: self.owner) else { return }
        _ = SetForegroundWindow(front)
    }

    // MARK: Sent away by a drag or a swipe up (#1967)

    /// The press on the toast, off its buttons: those act on the press itself (UI.button).
    private func beginDrag(_ args: PointerRoutedEventArgs?) {
        guard isShown, !isPersistent, let point = position(args) else { return }
        dragPoint = point
        drag.begin()
    }

    private func moveDrag(_ args: PointerRoutedEventArgs?) {
        guard isShown, !isPersistent, let last = dragPoint, let point = position(args) else { return }
        dragPoint = point
        // Up is smaller y here and + for the swipe.
        if drag.move(dx: CGFloat(point.x - last.x), dy: CGFloat(last.y - point.y), inverted: false) { hide() }
    }

    private func endDrag() {
        drag.end()
        dragPoint = nil
    }

    private func position(_ args: PointerRoutedEventArgs?) -> (x: Double, y: Double)? {
        guard let args, let point = try? args.getCurrentPoint(root) else { return nil }
        return (Double(point.position.x), Double(point.position.y))
    }

    private func scrolled(_ args: PointerRoutedEventArgs?) {
        guard isShown, !isPersistent, let args, let point = try? args.getCurrentPoint(root), let properties = point.properties else { return }
        let direction = WinRegistry.dword(#"Software\Microsoft\Windows\CurrentVersion\PrecisionTouchPad"#, "ScrollDirection")
        args.handled = true
        if wheel.move(delta: Int(properties.mouseWheelDelta), horizontal: properties.isHorizontalMouseWheel,
                      inverted: ToastWheelSwipe.inverted(scrollDirection: direction), at: ProcessInfo.processInfo.systemUptime) { hide() }
    }

    /// The window moved: a toast that stays goes along, a passing one goes.
    func ownerMoved() {
        guard let shown, isPersistent else { return hide() }
        show(shown.text, action: action, theme: shown.theme, pageBackground: shown.page, onClose: onClose)
    }

    private func restartTimer(after seconds: TimeInterval = ToastStyle.visibleFor) {
        try? timer?.stop()
        timer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer()
        timer?.interval = TimeSpan(duration: Int64(seconds * 10_000_000))
        timer?.isRepeating = false
        // A pointer on its way to the button keeps it up.
        timer?.tick.addHandler { [weak self] _, _ in
            guard let self else { return }
            if self.window?.hasPointer == true { self.restartTimer(after: 1) } else { self.hide() }
        }
        try? timer?.start()
    }

    private func build() {
        outline.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        let corner = Self.windowCorner
        outline.cornerRadius = CornerRadius(topLeft: corner, topRight: corner, bottomRight: corner, bottomLeft: corner)
        let row = StackPanel()
        row.orientation = .horizontal
        row.spacing = 0
        row.verticalAlignment = .center
        row.horizontalAlignment = .center
        label.fontSize = Double(ToastStyle.fontSize)
        label.fontWeight = UWP.FontWeight(weight: UInt16(ToastTones.textWeight))
        label.verticalAlignment = .center
        row.children.append(label)
        buttonLabel.fontSize = Double(ToastStyle.buttonFontSize)
        buttonLabel.fontWeight = UWP.FontWeight(weight: 600)
        button = UI.button(buttonLabel, padding: Thickness(left: Double(ToastStyle.buttonPadding), top: 0,
                                                           right: Double(ToastStyle.buttonPadding), bottom: 0)) { [weak self] in
            guard let self, let action = self.action else { return }
            // The click made the toast the active window; hidden, Windows would hand the front to
            // whatever app is next, and Share opens nothing over a window that isn't in front
            // (PR #36's PC test). Its own window takes the front first.
            if let owner = HWND(bitPattern: self.owner) { _ = SetForegroundWindow(owner) }
            // One that stays keeps standing through its button: only the ✕ closes it (the Mac's ShinyToast).
            if self.onClose == nil { self.hide() }
            action.run()
        }
        button.margin = Thickness(left: Double(ToastStyle.buttonGap), top: 0, right: 0, bottom: 0)
        let capsule = Double(ToastStyle.buttonHeight) / 2
        button.height = Double(ToastStyle.buttonHeight)
        button.cornerRadius = CornerRadius(topLeft: capsule, topRight: capsule, bottomRight: capsule, bottomLeft: capsule)
        button.verticalAlignment = .center
        row.children.append(button)
        closeGlyph.glyph = WinGlyph.code("xmark")
        closeGlyph.fontSize = 11
        closeButton = UI.button(closeGlyph, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
            guard let self else { return }
            if let owner = HWND(bitPattern: self.owner) { _ = SetForegroundWindow(owner) }
            let closed = self.onClose
            self.hide()
            closed?()
        }
        let round = Double(ToastStyle.closeSize) / 2
        closeButton.width = Double(ToastStyle.closeSize)
        closeButton.height = Double(ToastStyle.closeSize)
        closeButton.cornerRadius = CornerRadius(topLeft: round, topRight: round, bottomRight: round, bottomLeft: round)
        closeButton.margin = Thickness(left: Double(ToastStyle.closeGap), top: 0, right: 0, bottom: 0)
        closeButton.verticalAlignment = .center
        closeButton.visibility = .collapsed
        ArcTip.set(closeButton, "Close")
        try? AutomationProperties.setName(closeButton, "Close")
        row.children.append(closeButton)
        outline.child = row
        root.child = outline
        root.pointerPressed.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            self.beginDrag(args)
            // The toast is 42 DIPs tall: the drag goes on past its top.
            if self.dragPoint != nil { _ = try? self.root.capturePointer(args.pointer) }
        }
        root.pointerMoved.addHandler { [weak self] _, args in self?.moveDrag(args) }
        root.pointerReleased.addHandler { [weak self] _, _ in
            self?.endDrag()
            self?.giveBackFront()
        }
        root.pointerCaptureLost.addHandler { [weak self] _, _ in self?.endDrag() }
        root.pointerWheelChanged.addHandler { [weak self] _, args in self?.scrolled(args) }
    }
}
