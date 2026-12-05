import Foundation

/// Settings search's Windows adapter (Discussion #1089). The generated Mac index remains the source;
/// this allowlist names the working Windows controls and where its older sidebar layout puts them.
public enum WindowsSettingsSearch {
    public struct Destination: Hashable, Sendable {
        public let pane: DiaSettingsPane
        public let target: String
        public init(pane: DiaSettingsPane, target: String) { self.pane = pane; self.target = target }
    }

    public struct Result: Hashable, Sendable {
        public let entry: SettingsEntry
        public let destination: Destination
    }

    private struct Route {
        let sourceTab: SettingsTab
        let sourceTitle: String
        let destination: Destination
        let title: String
        let detail: String?
        init(_ tab: SettingsTab, _ title: String, _ pane: DiaSettingsPane,
             named: String? = nil, target: String? = nil, detail: String? = nil) {
            sourceTab = tab
            sourceTitle = title
            self.title = named ?? title
            destination = Destination(pane: pane, target: target ?? named ?? title)
            self.detail = detail
        }
    }

    // Only unconditional rows belong here. A conditional native control must also be removed through
    // `unavailable` when absent; a stale result is checked against the newly rendered pane before reveal.
    private static let routes: [Route] = [
        Route(.general, "Default browser", .general),
        Route(.general, "Open Cra at login", .general, detail: "Cra opens when you log in to Windows."),
        Route(.general, "Warn before quitting", .general),
        Route(.advanced, "Import from another browser", .general),
        Route(.advanced, "Export spaces and pinned tabs", .general, detail: "Save favorites, pinned tabs and folders as a bookmarks file."),
        Route(.icon, "Choose Image…", .general, named: "App icon", target: "Choose Image…"),
        Route(.general, "New tabs at the top", .tabs, named: "Add new tabs to the top"),
        Route(.general, "New Tab button above tabs", .tabs, named: "Show the New Tab button above tabs"),
        Route(.general, "Colorful favorite outline", .tabs),
        Route(.general, "Reopen tabs from this Space only", .tabs, detail: "Restore Last Closed Tab brings back the last tab closed in this Space."),
        Route(.general, "Space header with one space", .tabs, named: "Show the space header with only one space"),
        Route(.advanced, "Show full URL when Toolbar is enabled", .tabs, named: "Show the full URL in the toolbar"),
        Route(.general, "Hide the toolbar until you need it", .tabs, named: "Hide the toolbar until the pointer reaches the top of the page"),
        Route(.general, "Sidebar on the right", .tabs, detail: "The sidebar sits on the right of the window."),
        Route(.general, "Share Favorites across Spaces", .tabs),
        Route(.profiles, "Archive tabs after", .tabs, named: "Archive tabs I haven’t used in:"),
        Route(.general, "Free memory from unused tabs", .tabs, named: "Free memory from tabs I haven’t used in:"),
        Route(.general, "Always keep these sites active", .tabs, named: "Always Keep Sites Active…"),
        Route(.links, "Open Little Window when I press … in any app", .links,
              named: "Open Little Window from any app", target: "Little Window shortcut", detail: "The global keyboard shortcut opens Little Window."),
        Route(.links, "Links from other apps open in Little Window", .links),
        Route(.links, "Open a Peek window when clicking on links with Shift held", .links),
        Route(.links, "Open a Peek window when clicking on links to other sites", .links),
        Route(.links, "Peek at links to other sites in every tab", .links),
        Route(.general, "Folders", .links),
        Route(.links, "Air Traffic Control…", .links),
        Route(.links, "Switch to links opened in new tabs", .links, detail: "Open Link in New Tab brings the new tab to the front."),
        Route(.privacy, "Block ads and trackers", .privacy),
        Route(.privacy, "Block cookie banners", .privacy),
        Route(.privacy, "Block lists", .privacy),
        Route(.privacy, "Add List…", .privacy),
        Route(.privacy, "Always use secure connections", .privacy),
        Route(.privacy, "DNS over HTTPS", .privacy, named: "Secure DNS"),
        Route(.privacy, "Clear browsing data", .privacy),
        Route(.advanced, "Search engine", .profiles),
        Route(.profiles, "Include search engine suggestions", .profiles),
        Route(.profiles, "Download location", .profiles, detail: "Where the Default profile saves downloads."),
        Route(.extensions, "Add Unpacked Extension…", .extensions),
        Route(.extensions, "Open Chrome’s Extension Manager", .extensions),
        Route(.advanced, "Fill the command bar with the site’s color", .advanced),
        Route(.advanced, "Only this space’s tabs", .advanced),
        Route(.advanced, "When opening Cra, restore windows from previous session", .advanced),
        Route(.advanced, "Allow window dragging from the top of webpages", .advanced),
        Route(.advanced, "Start on a new tab", .advanced),
        Route(.advanced, "Keep Cra in the menu bar", .advanced, named: "Keep Cra in the notification area",
              detail: "Closing the last window keeps Cra running behind its icon by the clock."),
        Route(.advanced, "Swipe between spaces in the sidebar", .advanced),
        Route(.advanced, "Enable Picture in Picture when you leave a video tab", .advanced),
    ]

    private static let catalog: [Result] = routes.compactMap { route in
        guard let source = SettingsIndex.entries.first(where: { $0.tab == route.sourceTab && $0.title == route.sourceTitle }),
              let tab = SettingsTab(pane: route.destination.pane.rawValue) else { return nil }
        let entry = SettingsEntry(tab: tab, section: route.destination.pane.title, title: route.title,
                                  detail: route.detail ?? source.detail, marked: true)
        return Result(entry: entry, destination: route.destination)
    } + [
        Result(entry: SettingsEntry(tab: .general, section: "Tabs", title: "Show the address in a toolbar above the page",
                                    detail: "Move the address between the sidebar and the toolbar.", marked: true),
               destination: Destination(pane: .tabs, target: "Show the address in a toolbar above the page")),
        Result(entry: SettingsEntry(tab: .shortcuts, section: "Shortcuts", title: "Keyboard shortcuts",
                                    detail: "Search actions and change their keys.", marked: true),
               destination: Destination(pane: .shortcuts, target: "Search shortcuts")),
    ]

    public static func selection(afterMoving by: Int, from current: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        return min(max(0, current + by), count - 1)
    }

    public static var entries: [SettingsEntry] { catalog.map(\.entry) }

    public static func results(for query: String, unavailable: Set<Destination> = [], limit: Int = 60) -> [Result] {
        let available = catalog.filter { !unavailable.contains($0.destination) }
        return SettingsSearch.results(for: query, in: available.map(\.entry), limit: limit).compactMap { entry in
            available.first { $0.entry == entry }
        }
    }

    /// A native pane supplies the targets it actually built. Missing/conditional controls never get a
    /// fallback to an unrelated row or a no-op result. The entry's Mac target is deliberately not used.
    public static func destination(for entry: SettingsEntry, availableTargets: Set<String>? = nil) -> Destination? {
        guard let result = catalog.first(where: { $0.entry == entry }),
              availableTargets?.contains(result.destination.target) != false else { return nil }
        return result.destination
    }
}
