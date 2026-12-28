import CraCore
import Foundation
import WinAppSDK
import WindowsFoundation

/// The selected browser page or the dedicated Peek the Library just opened.
/// Keep tools, refresh and the Zap shelf together even if a tab changes underneath.
@MainActor
protocol BoostToolHost: AnyObject {
    var boostToolPage: WebPage? { get }
    var boostToolWindow: UInt { get }
    var zapShelfTones: ZapShelfTones { get }
    var zapShelf: ZapShelfWin? { get }
    func showZapShelf(_ shelf: ZapShelfWin?)
    func reloadShownPage()
}

extension BrowserWindow: BoostToolHost {}

/// The Boost editor's two tools on the page beside it, one at a time (the Mac's setZapping and setPicking): Zap
/// (CraCore BoostZap: a highlight, a confirm popover, and the shelf under the page) and the code panel's selector
/// picker (BoostPicker: outlines, and Arc's menu on a click). Each runs its script in the page and asks it every
/// 150 ms what was picked, which also puts the script back after a navigation. A tool belongs to the page it
/// started on: another page in front ends it.
@MainActor
final class BoostPageTools {
    enum Tool: Equatable { case zap, pick }

    private(set) var tool: Tool?
    /// What Zap or the picker's menu hid.
    var onZapped: ([String]) -> Void = { _ in }
    /// A shelf cell was clicked: show the element again.
    var onUnzap: (String) -> Void = { _ in }
    /// The tool ended other than by its button: Done on the shelf, another page in front.
    var onEnded: () -> Void = {}

    private weak var owner: BoostToolHost?
    private weak var page: WebPage?
    private var timer: WinAppSDK.DispatcherQueueTimer?
    /// A pick's menu is up (a modal loop, in which the timer still runs).
    private var asking = false

    func start(_ tool: Tool, in owner: BoostToolHost, zapped: [String]) {
        stop()
        guard let page = owner.boostToolPage else { return }
        self.tool = tool
        self.owner = owner
        self.page = page
        page.executeJavaScript(tool == .zap ? BoostZap.script : BoostPicker.script)
        if tool == .zap {
            let shelf = ZapShelfWin(tones: owner.zapShelfTones, zapped: zapped)
            shelf.onUnzap = { [weak self] in self?.onUnzap($0) }
            shelf.onDim = { [weak self] on in self?.page?.executeJavaScript(BoostZap.dimExpression(on)) }
            shelf.onDone = { [weak self] in self?.end() }
            owner.showZapShelf(shelf)
        }
        timer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer()
        timer?.interval = WindowsFoundation.TimeSpan(duration: 150 * 10_000)
        timer?.isRepeating = true
        timer?.tick.addHandler { [weak self] _, _ in self?.poll() }
        try? timer?.start()
    }

    /// Off, without telling the editor (its own button, or its panel closing).
    func stop() {
        try? timer?.stop()
        timer = nil
        if tool == .zap { owner?.showZapShelf(nil) }
        if let tool, let page, !page.isClosed {
            page.executeJavaScript(tool == .zap ? BoostZap.stopExpression : BoostPicker.stopExpression)
        }
        tool = nil
        page = nil
        owner = nil
    }

    /// The Boost's zaps as they are now (a zap, an unzap, Undo, Reset all Edits).
    func show(zapped: [String]) { owner?.zapShelf?.show(zapped: zapped) }

    private func end() {
        stop()
        onEnded()
    }

    private func poll() {
        guard let tool, !asking else { return }
        guard let page, !page.isClosed, page === owner?.boostToolPage else { return end() }
        let expression = tool == .zap ? BoostZap.script + ";" + BoostZap.takeExpression : BoostPicker.script + ";" + BoostPicker.takeExpression
        page.sendDevToolsMethod("Runtime.evaluate", params: PictureInPictureRequest.evaluateParams(expression, userGesture: false)) { [weak self, weak page] reply, _ in
            guard let self, let page, page === self.page, tool == self.tool,
                  let value = PictureInPictureRequest.value(fromReply: reply) else { return }
            switch tool {
            case .zap:
                let selectors = BoostZap.parseTaken(value)
                if !selectors.isEmpty { self.onZapped(selectors) }
            case .pick:
                if let pick = BoostPicker.parse(value) { self.offer(pick, on: page) }
            }
        }
    }

    /// Arc's menu after a click with the picker, at the pointer: copy this element's selector or the related ones',
    /// or zap them all.
    private func offer(_ pick: BoostPicker.Pick, on page: WebPage) {
        guard let owner, !asking else { return }
        asking = true
        let actions = BoostPicker.Action.allCases
        let grey = Set(actions.indices.filter { !actions[$0].isEnabled(for: pick) })
        WinShell.popupMenu(owner: owner.boostToolWindow, actions.map(\.title), disabled: grey) { [weak self, weak page] chosen in
            guard let self else { return }
            self.asking = false
            // The editor may have closed, or the page gone, while the menu was up.
            guard let page, self.tool == .pick, page === self.page, !page.isClosed else { return }
            page.executeJavaScript(BoostPicker.resumeExpression)
            guard let chosen, actions.indices.contains(chosen) else { return }
            let selector = actions[chosen].selector(for: pick)
            switch actions[chosen] {
            case .copyThis, .copyRelated: WinShell.copy(selector)
            case .zapRelated: if BoostZap.isPlainSelector(selector) { self.onZapped([selector]) }
            }
        }
    }
}
