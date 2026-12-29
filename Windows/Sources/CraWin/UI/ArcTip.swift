import CraCEFWin
import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinSDK
import WinUI

/// Arc's hover tips (the Mac's ArcTooltipController) in place of WinUI's: the pointer rests
/// 1.6 s on a control (none when moving on from another tip), then a capsule in the window's
/// space tones hangs off its bottom-trailing corner, with its shortcut in key caps; a click hides
/// it. CraCore's ArcTooltipRules decides; CraTooltip.cpp draws.
@MainActor
enum ArcTip {
    /// The tones of the browser window whose top-level window is `hwnd` (WindowList sets it);
    /// nil, or another window, takes Little Arc's navy.
    static var tones: (UInt) -> TooltipTones? = { _ in nil }

    /// `help` ("Copy URL (Ctrl+Shift+C)") as `element`'s tip, replacing any it had; an empty
    /// help leaves it without one. The help is kept as the element's UI Automation help text
    /// (what a screen reader says for a Mac tip too), so nothing in Swift has to outlive the
    /// element's wrapper, and the handlers go on the first time only.
    /// `badge` is a space icon's profile, shown in a pill after the text (kept as the element's
    /// UI Automation item status, so a screen reader says it too).
    static func set(_ element: UIElement, _ help: String, placement: ArcTooltipRules.Placement = .corner, badge: String? = nil,
                    tabHint: (() -> Bool)? = nil) {
        let old = (try? AutomationProperties.getHelpText(element)) ?? ""
        try? AutomationProperties.setHelpText(element, help)
        try? AutomationProperties.setItemStatus(element, badge ?? "")
        if !old.isEmpty {
            // Its tip on screen follows (Refresh turning into Stop).
            if let hovered, hovered.shown, hovered.help == old, old != help { help.isEmpty ? hide() : show(update: help) }
            return
        }
        guard !help.isEmpty else { return }
        // The sender, not `element`: an element holding itself in its handlers would never go.
        element.pointerEntered.addHandler { sender, args in
            guard let args, let element = sender as? UIElement else { return }
            pointer(in: element, args, placement: placement, tabHint: tabHint)
        }
        element.pointerMoved.addHandler { sender, args in
            guard let args, let element = sender as? UIElement else { return }
            pointer(in: element, args, placement: placement, tabHint: tabHint)
        }
        element.pointerExited.addHandler { _, _ in exited() }
        element.pointerCanceled.addHandler { _, _ in exited() }
        element.pointerCaptureLost.addHandler { _, _ in exited() }
        element.pointerPressed.addHandler { _, _ in dismiss() }
        // A button keeps its press to itself (handled before handlers hear of it): its click says so instead.
        if let button = element as? ButtonBase { button.click.addHandler { _, _ in dismiss() } }
    }

    /// A click or a key: the tip goes, and the next one waits the whole delay again.
    static func dismiss() {
        cancelPending()
        hide()
        lastHiddenAt = nil
        var cursor = POINT(x: 0, y: 0)
        dismissedAt = GetCursorPos(&cursor) ? (Double(cursor.x), Double(cursor.y)) : nil
    }

    // MARK: State

    /// The control under the pointer: its help, the control's centre and the pointer on
    /// screen (physical pixels), its scale and placement, and whether its tip shows.
    private struct Hovered {
        var help: String
        var badge: String?
        var placement: ArcTooltipRules.Placement
        var centre: POINT
        var pointer: POINT
        /// The control's size in pixels and the window it is in (the island under the pointer), for `pointerRests`.
        var size: (width: Double, height: Double)
        var window: HWND?
        var scale: Double
        var shown = false
        var tabHint: (() -> Bool)?
    }

    private static var hovered: Hovered?
    private static var timer: WinAppSDK.DispatcherQueueTimer?
    private static var pendingHelp: String?
    private static var lastHiddenAt: Double?
    /// Where the pointer was at the last click or key: no tip again until it moves.
    private static var dismissedAt: (x: Double, y: Double)?
    /// When the pointer came onto the control, and how many moves started its wait over since.
    private static var cameOnAt = 0.0
    private static var restarts = 0
    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    private static func pointer(in element: UIElement, _ args: PointerRoutedEventArgs, placement: ArcTooltipRules.Placement,
                                tabHint: (() -> Bool)?) {
        let help = (try? AutomationProperties.getHelpText(element)) ?? ""
        let status = (try? AutomationProperties.getItemStatus(element)) ?? ""
        let badge: String? = status.isEmpty ? nil : status
        guard !help.isEmpty, let frame = element as? FrameworkElement, let point = try? args.getCurrentPoint(element) else { return }
        let position = point.position
        var cursor = POINT(x: 0, y: 0)
        _ = GetCursorPos(&cursor)
        let scale = element.xamlRoot.map { $0.rasterizationScale } ?? 1
        // The control's centre on screen: from the pointer back to the control's corner, then half of it.
        let cx = Double(cursor.x) + (frame.actualWidth / 2 - Double(position.x)) * scale
        let cy = Double(cursor.y) + (frame.actualHeight / 2 - Double(position.y)) * scale
        let centre = POINT(x: Int32(cx.rounded()), y: Int32(cy.rounded()))
        let size = (width: frame.actualWidth * scale, height: frame.actualHeight * scale)
        let window = WindowFromPoint(cursor)
        let same = hovered.map { $0.help == help && $0.centre.x == centre.x && $0.centre.y == centre.y } ?? false
        let anyShown = tipShowing
        if same, anyShown {
            hovered = Hovered(help: help, badge: badge, placement: placement, centre: centre, pointer: cursor, size: size, window: window,
                              scale: scale, shown: true, tabHint: tabHint)
            return
        }
        guard ArcTooltipRules.restartsWait(waiting: pendingHelp != nil, sameControl: same,
                                           from: hovered.map { (Double($0.pointer.x), Double($0.pointer.y)) } ?? (0, 0),
                                           to: (Double(cursor.x), Double(cursor.y)), dismissedAt: dismissedAt) else { return }
        dismissedAt = nil
        if !same { (cameOnAt, restarts) = (now, 0) } else { restarts += 1 }
        // Onto another control with a tip still up (a child inside its parent): that tip goes now,
        // and this one follows at once.
        if anyShown { hide() }
        hovered = Hovered(help: help, badge: badge, placement: placement, centre: centre, pointer: cursor, size: size, window: window, scale: scale, tabHint: tabHint)
        MessageLoop.onTipKey = { key, down in onMain { ArcTip.keyEvent(key, down: down) } }
        // A tab always has a full delay, even immediately after a nearby tip.
        let wait = tabHint != nil ? TabTooltip.delay : ArcTooltipRules.delay(tipShowing: anyShown, lastHiddenAt: lastHiddenAt, now: now,
                                         idleDelay: ArcTooltipRules.idleDelay(for: placement))
        guard wait > 0 else { return show() }
        pendingHelp = help
        try? timer?.stop()
        if timer == nil, let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil {
            timer = try? queue.createTimer()
            timer?.isRepeating = false
            timer?.tick.addHandler { _, _ in
                guard pendingHelp != nil, pendingHelp == hovered?.help else { return }
                pendingHelp = nil
                guard pointerRests else { return exited() }
                show()
                // For a tip that seems late: the wait itself, and what started it over.
                print("Cra: tip shown \(Int((now - cameOnAt) * 1000)) ms after the pointer came on, \(restarts) moves")
            }
        }
        timer?.interval = TimeSpan(duration: Int64(wait * 10_000_000))
        try? timer?.start()
    }

    // MARK: A control that went

    /// XAML says nothing when a control goes with its window under the pointer (a closed split pane's bar), so a tip
    /// that shows looks for itself, `watchInterval` apart.
    private static var watch: WinAppSDK.DispatcherQueueTimer?
    private static let watchInterval = 0.2

    /// The pointer is still on the control, in the same window, with nothing over it.
    private static var pointerRests: Bool {
        guard let target = hovered else { return false }
        var cursor = POINT(x: 0, y: 0)
        guard GetCursorPos(&cursor) else { return true }  // a locked screen: nothing to tell
        let on = ArcTooltipRules.pointerRests((Double(cursor.x), Double(cursor.y)), onControlAt: (Double(target.centre.x), Double(target.centre.y)),
                                              size: target.size)
        return TooltipGate.mayShow(pointerOnControl: on, ownWindowFrontmost: WindowFromPoint(cursor) == target.window,
                                   activeWhenWaitBegan: false, activeNow: false)
    }

    private static func startWatch() {
        if watch == nil, let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil {
            watch = try? queue.createTimer()
            watch?.isRepeating = true
            watch?.interval = TimeSpan(duration: Int64(watchInterval * 10_000_000))
            watch?.tick.addHandler { _, _ in if !pointerRests { exited() } }
        }
        try? watch?.start()
    }

    private static var tipShowing: Bool { hovered?.shown == true }

    private static func exited() {
        cancelPending()
        hide()
        hovered = nil
    }

    private static func cancelPending() {
        try? timer?.stop()
        pendingHelp = nil
        MessageLoop.onTipKey = nil
    }

    private static func hide() {
        MessageLoop.onTipKey = nil
        try? fade?.stop()
        fade = nil
        guard hovered?.shown == true else { return }
        try? watch?.stop()
        hovered?.shown = false
        lastHiddenAt = now
        cra_arc_tip_hide()
    }

    /// The hovered control's help changed while its tip shows (Refresh turning into Stop).
    private static func show(update help: String) {
        hovered?.help = help
        show()
    }

    private static var fade: WinAppSDK.DispatcherQueueTimer?

    private static func capState(_ keys: [String], key: Int32? = nil) -> ArcTooltipRules.CapState {
        ArcTooltipRules.keyCaps(keys, virtualKey: key, control: GetKeyState(0x11) < 0, alt: GetKeyState(0x12) < 0,
                               shift: GetKeyState(0x10) < 0, win: GetKeyState(0x5B) < 0 || GetKeyState(0x5C) < 0)
    }

    private static func keyEvent(_ key: Int32, down: Bool) {
        guard fade == nil, let target = hovered else { return }
        let keys = target.tabHint == nil ? ArcTooltipRules.split(target.help).keys : []
        let state = capState(keys, key: down ? key : nil)
        if state.dismiss || !tipShowing {
            if down { dismiss() }
            return
        }
        guard !keys.isEmpty else { return }
        show(pressed: state.pressed)
        guard state.fired else { return }
        guard !WinAppearance.reduceMotion,
              let timer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer() else { return dismiss() }
        let start = now
        timer.isRepeating = true
        timer.interval = TimeSpan(duration: 330_000)
        timer.tick.addHandler { [weak timer] _, _ in
            guard let timer, timer === fade else { return }
            let elapsed = now - start - TooltipKeys.firedStay
            guard elapsed > 0 else { return }
            if elapsed >= TooltipKeys.firedFade { return dismiss() }
            show(pressed: state.pressed, opacity: UI.byte(1 - elapsed / TooltipKeys.firedFade))
        }
        fade = timer
        do { try timer.start() } catch { dismiss() }
    }

    // MARK: Drawing

    private static func show(pressed: UInt32? = nil, opacity: UInt8 = 255) {
        try? timer?.stop()
        pendingHelp = nil
        guard let target = hovered else { return }
        let text: String, keys: [String]
        if let tabHint = target.tabHint {
            text = target.help + (tabHint() ? " · " + TabTooltip.renameHintText : "")
            keys = []
        } else {
            (text, keys) = ArcTooltipRules.split(target.help)
        }
        guard !text.isEmpty else { return }
        let mask = pressed ?? capState(keys).pressed
        let M = ArcTooltipRules.Metrics.self
        var textWidth = 0.0, textHeight = 0.0
        var glyphWidths = [Double](repeating: 0, count: keys.count)
        withCStrings(keys) { keyPointers in
            text.withCString { t in
                glyphWidths.withUnsafeMutableBufferPointer { widths in
                    cra_arc_tip_measure(t, M.maxTextWidth, keyPointers, keys.count, &textWidth, &textHeight, widths.baseAddress)
                }
            }
        }
        textWidth = textWidth.rounded(.up)
        textHeight = textHeight.rounded(.up)
        let capWidths = zip(glyphWidths, keys).map { M.capWidth(glyphWidth: $0, characters: $1.count) }
        let badge = target.badge
        let pillWidth = badge.map { name in name.withCString { M.pillWidth(nameWidth: cra_arc_tip_measure_badge($0)) } }
        let size = M.size(textWidth: textWidth, textHeight: textHeight, capWidths: capWidths, pillWidth: pillWidth)
        // A wrapped tip has no pill (the size left it out).
        let showsPill = pillWidth != nil && size.height <= M.height
        let scale = target.scale
        // In DIPs for the rules, then back to pixels.
        let screen = workArea(at: target.pointer)
        let origin = ArcTooltipRules.origin(
            placement: target.placement,
            centre: (Double(target.centre.x) / scale, Double(target.centre.y) / scale),
            pointer: (Double(target.pointer.x) / scale, Double(target.pointer.y) / scale),
            size: size,
            screen: (Double(screen.left) / scale, Double(screen.top) / scale,
                     Double(screen.right - screen.left) / scale, Double(screen.bottom - screen.top) / scale))
        let point = ArcTooltipRules.point(target.placement, origin: origin,
                                          centre: (Double(target.centre.x) / scale, Double(target.centre.y) / scale),
                                          pointerY: Double(target.pointer.y) / scale)
        let pointed: Int32 = point == .topLeading ? 1 : (point == .bottomLeading ? 2 : 0)
        var root = HWND(bitPattern: 0)
        if let under = WindowFromPoint(target.pointer) { root = GetAncestor(under, UINT(GA_ROOT)) }
        let colors = tones(UInt(bitPattern: root)).map(ArcTooltipRules.Colors.init) ?? .little
        var native = CraArcTipColors(fill: hex(colors.fill), title: hex(colors.title), cap: hex(colors.cap),
                                     cap_glyph: hex(colors.capGlyph), cap_edge: hex(colors.capEdge), ring: hex(colors.ring))
        let shownText = min(textWidth, M.maxTextWidth)
        let pillName = showsPill ? (badge ?? "") : ""
        let pillX = M.pillX(textWidth: textWidth)
        withCStrings(keys) { keyPointers in
            text.withCString { t in
                pillName.withCString { b in
                    capWidths.withUnsafeBufferPointer { widths in
                        cra_arc_tip_show(Int32((origin.x * scale).rounded()), Int32((origin.y * scale).rounded()), size.width, size.height,
                                         scale, M.cornerRadius(height: size.height), t, shownText, keyPointers, widths.baseAddress,
                                         keys.count, b, pillX, showsPill ? (pillWidth ?? 0) : 0, &native,
                                         pointed, mask, opacity)
                    }
                }
            }
        }
        hovered?.shown = true
        if !target.shown { startWatch() }
    }

    private static func hex(_ c: RGB) -> UInt32 {
        func byte(_ v: Double) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return byte(c.r) << 16 | byte(c.g) << 8 | byte(c.b)
    }

    private static func workArea(at point: POINT) -> RECT {
        var info = MONITORINFO()
        info.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
        if let monitor = MonitorFromPoint(point, DWORD(MONITOR_DEFAULTTONEAREST)), GetMonitorInfoW(monitor, &info) { return info.rcWork }
        return RECT(left: 0, top: 0, right: 1920, bottom: 1080)
    }

    /// `strings` as C strings for the length of `body`.
    private static func withCStrings(_ strings: [String], _ body: (UnsafePointer<UnsafePointer<CChar>?>?) -> Void) {
        let copies: [UnsafeMutablePointer<CChar>] = strings.map { text in
            let utf8 = text.utf8CString
            let copy = UnsafeMutablePointer<CChar>.allocate(capacity: utf8.count)
            for (i, c) in utf8.enumerated() { copy[i] = c }
            return copy
        }
        defer { copies.forEach { $0.deallocate() } }
        let pointers: [UnsafePointer<CChar>?] = copies.map { UnsafePointer($0) }
        pointers.withUnsafeBufferPointer { body($0.baseAddress) }
    }
}
