import Foundation

/// Arc's Air Traffic Control sheet (Settings ▸ Tabs ▸ Links ▸ "Air Traffic Control…"): its words
/// and its destination menu, which the Mac's AirTrafficControlView and Windows' sheet both show.
public enum AirTrafficControl {
    public static var title: String { L10n.tr("Air Traffic Control") }
    public static var openInSpaceTitle: String { L10n.tr("Open in Space") }
    public static var littleWindowInTitle: String { L10n.tr("Little Window in") }
    public static var emptyNote: String { L10n.tr("Add a route to open matching links from other apps in a chosen space.") }
    public static let placeholder = "crabrowser.app"
    public static var settingsNote: String { L10n.tr("Choose which space links from other apps open in.") }

    /// Next to the Settings button: nothing, "1 route", "3 routes".
    public static func summary(routes: Int) -> String {
        switch routes {
        case ...0: return ""
        case 1: return "1 route"
        default: return "\(routes) routes"
        }
    }

    /// The description under the Links pane's Air Traffic Control row.
    public static func routesDetail(routes: Int) -> String {
        let lead = "Send links from other apps to the space you choose, by what their address contains."
        guard routes > 0 else { return lead }
        return lead + " \(routes) \(routes == 1 ? "route" : "routes") set."
    }

    /// One entry of the destination menu.
    public struct Choice: Equatable {
        public let destination: LinkDestination
        public let title: String
        /// The first entry after Arc's separator (Little Window).
        public let afterSeparator: Bool
    }

    /// Arc's menu: Most Recent Space and every space (under "Open in Space"), then Little Window
    /// after a separator.
    public static func choices(spaces: [Space]) -> [Choice] {
        [Choice(destination: .mostRecentSpace, title: "Most Recent Space", afterSeparator: false)]
            + spaces.map { Choice(destination: .space($0.id), title: $0.emoji.isEmpty ? $0.title : "\($0.emoji) \($0.title)", afterSeparator: false) }
            + [Choice(destination: .littleWindowInUse, title: "Little Window", afterSeparator: true)]
    }

    /// The secondary space menu for a Little Window: the space in use or a named space.
    public static func littleWindowChoices(spaces: [Space]) -> [Choice] {
        choices(spaces: spaces).compactMap { choice in
            switch choice.destination {
            case .mostRecentSpace:
                return Choice(destination: .littleWindowInUse, title: choice.title, afterSeparator: false)
            case .space(let id):
                return Choice(destination: .littleWindow(space: id), title: choice.title, afterSeparator: false)
            case .littleWindow:
                return nil
            }
        }
    }

    /// The named space a Little Window uses, nil for the space in use or one deleted since.
    public static func littleWindowSpace(_ destination: LinkDestination, spaces: [Space]) -> UUID? {
        guard case .littleWindow(let id) = destination else { return nil }
        return id.flatMap { id in spaces.contains(where: { $0.id == id }) ? id : nil }
    }

    /// Re-selecting the primary Little Window entry keeps its secondary space selection.
    public static func selecting(_ destination: LinkDestination, current: LinkDestination) -> LinkDestination {
        destination.isLittleWindow && current.isLittleWindow ? current : destination
    }

    /// What the menu shows for `destination`: a route to a deleted space opens in the most recent
    /// one, so it shows that way.
    public static func shown(_ destination: LinkDestination, spaces: [Space]) -> LinkDestination {
        if destination.isLittleWindow { return .littleWindowInUse }
        if case .space(let id) = destination, !spaces.contains(where: { $0.id == id }) { return .mostRecentSpace }
        return destination
    }
}
