import Foundation

/// What a tab, Peek or Little Window shows in the page's place from its first load until that page draws: Arc's canvas,
/// black while websites are dark (docs/arc-reverse-engineering.md, "The page area before a page paints"). The Mac's
/// engine draws it (applyCanvasBaseTo, bridge.mm); stock CEF, on Windows, shows its own white there, so Cra lays the
/// canvas over the page's window and this decides when it goes.
public struct PageCanvas: Equatable, Sendable {
    /// The canvas for a page about to load `url`, as 0xRRGGBB; nil for none: websites are light, and Chromium's white is
    /// Arc's canvas already, or a blank page, which draws nothing and has nothing to wait for.
    public static func rgb(loading url: String, websitesDark: Bool) -> UInt32? {
        websitesDark && PageHandover.leavesPage(loaded: url) ? 0x000000 : nil
    }

    public enum Event: Sendable {
        /// A document took the page's place: the first one, or one it went on to before it drew.
        case committed
        /// Something loads.
        case loadingStarted
        /// Nothing loads any more.
        case loadingEnded
        /// The document last committed drew its content.
        case painted
        /// The time of the last `watch` or `limit` went by.
        case limitReached(onScreen: Bool)
        /// The page came on screen, from behind another tab or a minimized window.
        case shown
    }

    public enum Step: Equatable, Sendable {
        case keep
        /// Ask the new document to say when it has drawn (`PageHandover.paintParams`), and give it `PageHandover.holdLimit`.
        case watch
        /// Give it this long from now, in place of any limit before.
        case limit(TimeInterval)
        /// No limit: a page is on its way, however slow its server.
        case wait
        case end
    }

    private var hasDocument = false

    public init() {}

    public mutating func step(after event: Event) -> Step {
        switch event {
        case .committed:
            hasDocument = true
            return .watch
        case .loadingStarted:
            return hasDocument ? .keep : .wait
        case .loadingEnded:
            // A download, a 204 or Stop Loading: no page is coming. Not at once: a new page's empty start can end before
            // its address begins to load. A page that has loaded can still draw late.
            return hasDocument ? .keep : .limit(PageHandover.paintCheckInterval)
        case .painted:
            return .end
        case .limitReached(let onScreen):
            // A page out of sight draws nothing, however long it has.
            return onScreen ? .end : .keep
        case .shown:
            return hasDocument ? .limit(PageHandover.holdLimit) : .keep
        }
    }
}
