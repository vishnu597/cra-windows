import CraCEFWin
import CraCore
import Foundation
import WinAppSDK
import WindowsFoundation
import WinSDK

/// Arc's link preview (the Mac's StatusBubbleView, #689, #1771): the link under the pointer at the
/// bottom left of its page, a dark capsule in the space's colour (LinkPreview.fill) with the
/// address dim, and while Shift, Ctrl or Alt is held what a click will do there ("Open <address>
/// in Peek"), the address bright (LinkPreview.text, the keys read as LinkPreview.modifiers(windowsKeys:), Ctrl as ⌘ and Alt as ⌥).
/// It comes and goes as Chrome's status bubble does (LinkPreviewFade, #1810): up once the pointer rests on a link, kept
/// up across short gaps between links, faded in and out.
/// It floats in a window the mouse goes through (cra_link_preview_*), so the page keeps its hover.
@MainActor
final class LinkPreviewView {
    private let preview: UInt
    /// The link shown: the last one's, kept while the preview waits to go and fades out.
    private var status = ""
    private var keys = -1
    private var fade = LinkPreviewFade()
    /// The wait or the fade under way; the next one replaces it.
    private var stepTimer: WinAppSDK.DispatcherQueueTimer?
    private var poll: WinAppSDK.DispatcherQueueTimer?

    /// Where the link is: a Peek's or a Little Window's preview names other clicks than a tab's.
    var surface: () -> LinkPreview.Surface = { .tab }
    /// Settings ▸ Links' Shift-click Peek for these pages; false where there's no Peek (incognito).
    var peekOnShiftClick: () -> Bool = { true }
    /// Whether a Ctrl+Alt-click here opens a Little Window (Settings ▸ Tabs ▸ Little Window, not in private windows).
    var optionCommandOpensLittleWindow: () -> Bool = { false }
    /// The focused space's colour, which the capsule is a dark shade of.
    var themeColor: () -> String? = { nil }
    /// The link's page on screen, physical pixels: its left, bottom and width, and pixels a DIP.
    var page: () -> (left: Int32, bottom: Int32, width: Int32, scale: Double)? = { nil }

    /// The Mac's 6 DIPs in from the page's bottom left, and at most the page's width less 12.
    static let inset = 6.0

    init(owner: UInt) {
        preview = UInt(cra_link_preview_create(UInt(owner)))
    }

    /// What the page says is under the pointer; empty lets the preview go.
    func show(status: String) {
        guard !status.isEmpty else {
            run(fade.hide(at: Self.now))
            return
        }
        self.status = status
        run(fade.show(at: Self.now))
        draw()
    }

    /// The window moved: draw again where the page is now.
    func place() { draw() }

    /// The pointer left the links.
    func hide() { show(status: "") }

    /// The link's page is no longer on screen: gone at once, without the wait and the fade.
    func hideNow() {
        fade = LinkPreviewFade()
        run(.hide)
    }

    func close() {
        stopStep()
        stopPoll()
        cra_link_preview_destroy(UInt(preview))
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// Does what LinkPreviewFade answers.
    private func run(_ step: LinkPreviewFade.Step) {
        switch step {
        case .nothing:
            break
        case .wait(let seconds):
            startStep(every: seconds, repeats: false) { [weak self] in
                guard let self else { return }
                self.stopStep()
                self.run(self.fade.waitEnded(at: Self.now))
            }
        case .cancelWait:
            stopStep()
        case .fade(_, let over):
            let end = Self.now + over
            cra_link_preview_set_opacity(UInt(preview), fade.opacity(at: Self.now))
            draw()
            startPoll()
            startStep(every: 0.016, repeats: true) { [weak self] in
                guard let self else { return }
                let now = Self.now
                cra_link_preview_set_opacity(UInt(self.preview), self.fade.opacity(at: now))
                guard now >= end else { return }
                self.stopStep()
                self.run(self.fade.fadeEnded())
            }
        case .hide:
            stopStep()
            stopPoll()
            cra_link_preview_set_opacity(UInt(preview), 0)
            cra_link_preview_hide(UInt(preview))
        }
    }

    private func startStep(every seconds: Double, repeats: Bool, _ tick: @escaping @MainActor () -> Void) {
        stopStep()
        stepTimer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer()
        stepTimer?.interval = TimeSpan(duration: Int64(seconds * 10_000_000))
        stepTimer?.isRepeating = repeats
        stepTimer?.tick.addHandler { _, _ in tick() }
        try? stepTimer?.start()
    }

    private func stopStep() {
        try? stepTimer?.stop()
        stepTimer = nil
    }

    /// The keys held are read again while it shows: the page has the keyboard, not Cra.
    private func startPoll() {
        guard poll == nil else { return }
        poll = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer()
        poll?.interval = TimeSpan(duration: 1_000_000)
        poll?.isRepeating = true
        poll?.tick.addHandler { [weak self] _, _ in
            guard let self, Self.heldKeys() != self.keys else { return }
            self.draw()
        }
        try? poll?.start()
    }

    private func stopPoll() {
        try? poll?.stop()
        poll = nil
    }

    /// 1 Shift, 2 Ctrl, 4 Alt, as the bridge reports a click's keys.
    private static func heldKeys() -> Int {
        (GetKeyState(0x10) < 0 ? 1 : 0) | (GetKeyState(0x11) < 0 ? 2 : 0) | (GetKeyState(0x12) < 0 ? 4 : 0)
    }

    private func draw() {
        guard fade.isOnScreen else { return }
        guard let page = page(), page.width > 0 else {
            cra_link_preview_hide(UInt(preview))
            return
        }
        keys = Self.heldKeys()
        let text = LinkPreview.text(status, modifiers: LinkPreview.modifiers(windowsKeys: keys), surface: surface(),
                                    peekOnShiftClick: peekOnShiftClick(),
                                    optionCommandOpensLittleWindow: optionCommandOpensLittleWindow())
        let fill = LinkPreview.fill(themeColor: themeColor())
        func rgb(_ c: RGB) -> UInt32 { UInt32(UI.byte(c.r)) << 16 | UInt32(UI.byte(c.g)) << 8 | UInt32(UI.byte(c.b)) }
        let inset = Int32((Self.inset * page.scale).rounded())
        let maxWidth = Double(page.width) / page.scale - 2 * Self.inset
        cra_link_preview_show(UInt(preview), page.left + inset, page.bottom - inset, maxWidth, page.scale,
                              text.lead, text.emphasis, text.trail, rgb(fill), 0xAFAFAF, 0xFFFFFF)
    }
}
