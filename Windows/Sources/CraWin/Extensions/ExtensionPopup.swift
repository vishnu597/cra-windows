import CraCEFWin
import CraCore
import Foundation
import WinAppSDK
import WinSDK
import WinUI

/// An extension's popup page in a card of its own under the Site Control Center's sliders: what
/// ExtensionLaunch.popupWindow asks for when there is no toolbar for Chrome's own popup to hang
/// from, as on Windows (the Mac's ExtensionPopupWindow). It closes on Escape, when the page
/// closes itself (window.close()), and when another window becomes active, as Chrome's popups do.
/// With Settings ▸ Extensions ▸ Popups ▸ Attach popups to their icon (#1379) it is a popover
/// instead: no title, an arrow up to the extension's button, the body centred under it
/// (CraCore ExtensionPopover), drawn with a window region.
@MainActor
final class ExtensionPopup {
    /// The size each popup had last, by its page and profile: it opens so and is measured again (CraCore
    /// ExtensionPopupSize, in DIPs).
    private static var lastSizes: [String: CGSize] = [:]
    private var size: ExtensionPopupSize
    private let limit: CGSize
    private let sizeKey: String
    private let place: @MainActor (CGSize) -> Void
    private let clock: any Scheduler
    private var measureTimer: ScheduledWork?
    private var measuring = false

    private let window: HostWindow
    private var page: WebPage?
    private var closing = false
    private let openedAt = Date()
    /// How long after opening a lost activation is the opening click's, not the user leaving.
    private static let openingGrace: TimeInterval = 0.4
    private var destroyed = false
    /// After it closed, for its owner to let go of it.
    var onClose: (() -> Void)?
    /// A link the popup opens in a tab (target=_blank, Ctrl-click): its owner's tab.
    var openTab: ((String) -> Void)?
    /// As it starts closing, however it closes (Escape, a click elsewhere, its page, its owner):
    /// the click on its extension's button that took its activation runs after this, and closes
    /// it rather than opening it again (ExtensionPopupToggle, #1654).
    var onCloseStarted: (() -> Void)?
    /// The extension it is the popup of, and the profile it runs in (nil: Default), which
    /// ExtensionPopupToggle compares with the next run's.
    let extensionID: String
    let profilePath: String?
    /// Whether it is open and not on its way out.
    var isOpen: Bool { !closing }

    /// The arrow's height in pixels above the page: 0 for Arc's window.
    private let arrow: Int32

    /// Opens `extensionID`'s popup page `url` in `profilePath`'s profile, hanging from `corner`
    /// (screen pixels) by `edge`: its top right under a button, its top left at the window's
    /// corner for a popup run without one (ExtensionPopupCorner, #1703).
    /// `keptRightOf`: a window hanging by its top right starts no further left than this (screen pixels).
    /// `attached`: a popover whose arrow points at the button `corner` hangs under.
    /// `pageURL`: the address of the tab it opens over, which its chrome.tabs takes for the current
    /// window's active tab (CraCore ExtensionPopupTabs), as Chrome's own popup would.
    init(extensionID: String, url: String, profilePath: String?, owner: HostWindow, corner: POINT,
         edge: ExtensionPopupCorner.Edge = .topRight, keptRightOf windowLeft: Int32? = nil, attached: Bool = false,
         pageURL: String = "", clock: any Scheduler) throws {
        self.extensionID = extensionID
        self.profilePath = profilePath
        self.clock = clock
        let window = try HostWindow(content: Grid(), sidebarWidth: 0, owner: owner, frameless: attached)
        self.window = window
        window.background = HostColor(r: 255, g: 255, b: 255)
        let scale = owner.scale
        let work = Self.workArea(at: corner)
        let arrowHeight = attached ? ExtensionPopover.arrowHeight : 0
        let arrow = Int32((Double(arrowHeight) * scale).rounded())
        self.arrow = arrow
        limit = ExtensionPopupSize.limit(visible: CGSize(width: CGFloat(Double(work.right - work.left) / scale),
                                                         height: CGFloat(Double(work.bottom - work.top) / scale)), chrome: arrowHeight)
        sizeKey = (profilePath ?? "") + "\n" + url
        let start = ExtensionPopupSize.fitted(Self.lastSizes[sizeKey] ?? ExtensionPopupSize.unknown, limit: limit)
        size = ExtensionPopupSize(shown: start)
        place = { size in
            let width = Int32((Double(size.width) * scale).rounded(.up)), height = Int32((Double(size.height) * scale).rounded(.up))
            if attached {
                // CraCore lays it out in AppKit's terms, y up and in points: Windows' y flipped, in DIPs.
                let layout = ExtensionPopover.layout(
                    page: size,
                    anchor: CGPoint(x: CGFloat(Double(corner.x) / scale), y: CGFloat(-Double(corner.y) / scale)),
                    visible: CGRect(x: CGFloat(Double(work.left) / scale), y: CGFloat(-Double(work.bottom) / scale),
                                    width: CGFloat(Double(work.right - work.left) / scale), height: CGFloat(Double(work.bottom - work.top) / scale)))
                let x = Int32((Double(layout.frame.minX) * scale).rounded()), y = Int32((-Double(layout.frame.maxY) * scale).rounded())
                window.placeClient(x: x, y: y, width: width, height: height + arrow)
                Self.shape(window, arrow: arrow, width: width, height: height, arrowX: Int32((Double(layout.arrowX) * scale).rounded()), scale: scale)
            } else {
                var hangsFrom = Double(corner.x)
                if edge == .topRight, let windowLeft {
                    hangsFrom = ExtensionPopupCorner.keptInWindow(anchorX: hangsFrom, width: Double(width), windowLeft: Double(windowLeft))
                }
                // CraCore places it in AppKit's terms (y up): Windows' y flipped.
                let topLeft = ExtensionPopupCorner.topLeft(anchor: CGPoint(x: CGFloat(hangsFrom), y: CGFloat(-corner.y)), edge: edge,
                                                           width: CGFloat(width), offset: .zero)
                // A tall one moves up to stay on the screen.
                let y = max(work.top, min(Int32((-topLeft.y).rounded()), work.bottom - height))
                window.placeClient(x: max(work.left, Int32(topLeft.x.rounded())), y: y, width: width, height: height)
            }
        }
        place(start)
        // The click that opened it ends in its owner, which takes the activation back at once
        // (PC test, 24 Nov 2026: the popup closed as it opened). Then the popup takes it back,
        // once; a later deactivation (a click elsewhere) closes it.
        window.onDeactivate = { [weak self] in
            guard let self else { return }
            if Date().timeIntervalSince(self.openedAt) < Self.openingGrace {
                _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [weak self] in
                    guard let self, !self.closing else { return }
                    self.window.activate()
                    self.page?.setFocused(true)
                }
            } else {
                self.close()
            }
        }
        window.onClose = { [weak self] in self?.close() }
        window.onLayout = { [weak self] frame in
            guard let self else { return }
            self.page?.frame = self.body(frame)
        }
        page = WebPage(parent: window.hwnd, frame: body(window.contentFrame), url: url, profilePath: profilePath,
                       startScript: ExtensionPopupTabs.script(pageURL: pageURL), delegate: self)
        window.activate()
        page?.setFocused(true)
        measure(every: ExtensionPopupSize.firstInterval)
    }

    /// Asks the page its size while the popup is open, and gives the window what it settles on.
    private func measure(every interval: TimeInterval) {
        measureTimer?.cancel()
        measureTimer = clock.every(interval) { [weak self] in self?.measure() }
    }

    private func measure() {
        guard let page, page.isCreated, !page.isClosed, !closing, !measuring else { return }
        measuring = true
        page.sendDevToolsMethod("Runtime.evaluate", params: ExtensionPopupSize.evaluateParams(maxWidth: limit.width)) { [weak self] reply, _ in
            guard let self else { return }
            self.measuring = false
            guard !self.closing, let natural = ExtensionPopupSize.size(reply: reply) else { return }
            let wasMeasured = self.size.isMeasured
            let change = self.size.measured(ExtensionPopupSize.fitted(natural, limit: self.limit))
            if self.size.isMeasured, !wasMeasured { self.measure(every: ExtensionPopupSize.interval) }
            guard let change else { return }
            Self.lastSizes[self.sizeKey] = change
            // A turn later: this is inside Chromium's callback, and the window's new size reaches the page's.
            _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [weak self] in
                guard let self, !self.closing else { return }
                self.place(change)
            }
        }
    }

    /// The page's place: under the arrow, if there is one.
    private func body(_ frame: PixelRect) -> PixelRect {
        PixelRect(x: frame.x, y: frame.y + arrow, width: frame.width, height: max(0, frame.height - arrow))
    }

    /// The popover's outline (ExtensionPopover.outline on the Mac): the body's rounded rect, and the
    /// arrow on its top edge at `arrowX`, up to the window's top.
    private static func shape(_ window: HostWindow, arrow: Int32, width: Int32, height: Int32, arrowX: Int32, scale: Double) {
        guard let hwnd = HWND(bitPattern: window.hwnd) else { return }
        // A window region counts from the window's corner, not its client area's.
        var client = POINT(x: 0, y: 0), outer = RECT()
        _ = ClientToScreen(hwnd, &client)
        _ = GetWindowRect(hwnd, &outer)
        let dx = client.x - outer.left, dy = client.y - outer.top
        let round = Int32((Double(ExtensionPopover.cornerRadius) * 2 * scale).rounded())
        let half = Int32((Double(ExtensionPopover.arrowWidth) / 2 * scale).rounded())
        guard let region = CreateRoundRectRgn(dx, dy + arrow, dx + width + 1, dy + arrow + height + 1, round, round) else { return }
        var points = [POINT(x: dx + arrowX - half, y: dy + arrow + 1), POINT(x: dx + arrowX, y: dy),
                      POINT(x: dx + arrowX + half, y: dy + arrow + 1)]
        if let tip = CreatePolygonRgn(&points, 3, 2 /* WINDING */) {
            _ = CombineRgn(region, region, tip, 2 /* RGN_OR */)
            _ = DeleteObject(UnsafeMutableRawPointer(tip))
        }
        // The window owns the region from here.
        _ = SetWindowRgn(hwnd, region, true)
        // A thin line, or its white can't be told from a white page (PC test, 22 Dec 2026).
        cra_window_set_edge(window.hwnd, edgeAlpha)
    }

    /// The line round the popover: a quarter black, as faint as the shadow's edge round the Mac's.
    private static let edgeAlpha: Int32 = 64

    private static func workArea(at point: POINT) -> RECT {
        var info = MONITORINFO()
        info.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
        if let monitor = MonitorFromPoint(point, DWORD(MONITOR_DEFAULTTONEAREST)), GetMonitorInfoW(monitor, &info) { return info.rcWork }
        return RECT(left: 0, top: 0, right: 1920, bottom: 1080)
    }

    /// Deferred a turn: it is often asked from inside the window's own messages (its
    /// deactivation, a key), and a window destroyed there crashed Cra (PR #18). The queued work
    /// holds the popup until then, as its owner may have let go of it already.
    func close() {
        guard !closing else { return }
        closing = true
        measureTimer?.cancel()
        onCloseStarted?()
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { self.finish() }
    }

    /// Hides the card and closes its page; the window itself goes only once Chromium is done
    /// with the page (`pageDidClose`). Chromium makes a page's window a turn after
    /// cra_browser_create, as a child of this one: destroying the parent first left it a dead
    /// handle, and CreateWindowEx failing there is a CHECK in gfx::WindowImpl::Init that took
    /// all of Cra down (PC test, 23 and 24 Nov 2026: a click on a pinned extension).
    private func finish() {
        window.onClose = nil
        window.onDeactivate = nil
        cra_window_set_edge(window.hwnd, 0)
        if let hwnd = HWND(bitPattern: window.hwnd) { _ = ShowWindow(hwnd, SW_HIDE) }
        guard let page, !page.isClosed else { return destroyWindow() }
        page.close()
    }

    private func destroyWindow() {
        guard !destroyed else { return }
        destroyed = true
        page = nil
        window.close()
        onClose?()
    }
}

extension ExtensionPopup: WebPageDelegate {
    func page(_ page: WebPage, handleKey key: KeyPress) -> Bool {
        guard key.keyCode == 0x1B, !key.control, !key.alt, !key.shift else { return false }
        close()
        return true
    }

    func page(_ page: WebPage, requestsNewTabWithURL url: String, inBackground background: Bool) {
        openTab?(url)
        close()
    }

    func page(_ page: WebPage, popupHostForURL url: String, inBackground background: Bool) -> WebPage? {
        openTab?(url)
        close()
        return nil
    }

    /// Chromium is done with the page: closed by `finish`, or by itself (window.close()).
    func pageDidClose(_ page: WebPage) {
        guard self.page === page else { return }
        // A turn later, as LittleWindow does: this comes from inside CEF's OnBeforeClose, and
        // destroying the window Chromium's browser lives in from there left its close task with
        // a freed Browser, which crashed in Browser::TabStripEmpty (PC test, 24 Nov 2026).
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue {
            if self.closing { self.destroyWindow() } else { self.closing = true; self.measureTimer?.cancel(); self.onCloseStarted?(); self.finish() }
        }
    }
}
