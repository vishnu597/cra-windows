import Foundation

/// Arc's reload button and per-site Ignore Cache choice (#942). A button stops a load; a reload
/// command always reloads, with an explicit Force Refresh overriding the site's remembered choice.
public struct ReloadControl: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case stop
        case reload(ignoringCache: Bool)
    }

    public let isLoading: Bool
    public let ignoresCache: Bool

    public init(isLoading: Bool, ignoresCache: Bool) {
        self.isLoading = isLoading
        self.ignoresCache = ignoresCache
    }

    public var buttonAction: Action { isLoading ? .stop : .reload(ignoringCache: ignoresCache) }
    public var name: String { isLoading ? "Stop" : ignoresCache ? "Refresh (Ignore Cache)" : "Refresh" }

    public static func command(ignoringCache force: Bool, remembered: Bool) -> Action {
        .reload(ignoringCache: force || remembered)
    }

    /// The Mac's checkmark convention: Reload is a toggle, Force Refresh is checked only when chosen.
    public static func checked(_ action: String, ignoresCache: Bool) -> Bool? {
        action == "reload" ? !ignoresCache : action == "hardReload" && ignoresCache ? true : nil
    }

    /// Only Developer Mode's selector remembers a mode. A context-menu Force Refresh is one refresh.
    public static func cacheChoice(_ action: String, remembersMode: Bool) -> Bool? {
        guard remembersMode else { return nil }
        switch action {
        case "reload": return false
        case "hardReload": return true
        default: return nil
        }
    }
}

/// A menu belongs to the page it opened for, even if another tab takes the focus. The shell keeps
/// that page weakly; closing/replacing it or navigating while the menu is open cancels its action.
public struct ReloadMenuContext<Target: Equatable>: Equatable {
    public struct Selection: Equatable {
        public let target: Target
        public let action: String
        public let cacheChoice: Bool?
    }

    public let target: Target
    public let url: String
    public let developerMode: Bool
    public let remembersMode: Bool

    public init(target: Target, url: String, developerMode: Bool, remembersMode: Bool) {
        self.target = target
        self.url = url
        self.developerMode = developerMode
        self.remembersMode = remembersMode
    }

    public func selection(_ action: String, liveTarget: Target?, currentURL: String, isClosed: Bool) -> Selection? {
        guard liveTarget == target, !isClosed, currentURL == url,
              ReloadMenuRows.shown(developerMode: developerMode).joined().contains(action) else { return nil }
        return Selection(target: target, action: action,
                         cacheChoice: ReloadControl.cacheChoice(action, remembersMode: developerMode && remembersMode))
    }
}

/// The extra chevron behind Arc's reload arrowhead (#942), from SidebarSymbols' measured fractions.
/// Both shells draw it over their native clockwise arrow; `flipped` is the Windows canvas's y down.
public enum IgnoreCacheReloadGlyph {
    public static func extraHead(size: CGSize, flipped: Bool = false) -> [CGPoint] {
        let tip = CGPoint(x: size.width * (0.75 - 0.27), y: size.height * 0.73)
        let arm = size.width * 0.16
        let points = [CGPoint(x: tip.x - arm, y: tip.y + arm), tip, CGPoint(x: tip.x - arm, y: tip.y - arm)]
        return flipped ? points.map { CGPoint(x: $0.x, y: size.height - $0.y) } : points
    }

    public static func strokeWidth(width: CGFloat) -> CGFloat { width * 0.085 }
}
