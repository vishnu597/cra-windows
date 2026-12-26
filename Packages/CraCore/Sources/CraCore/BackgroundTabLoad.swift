import Foundation

/// Which tabs load behind the page in front as soon as they are made, and when (BrowserManager.loadBehind on the Mac):
/// a ⌘-clicked link, one Air Traffic Control sends to another space, ⌘Return in the command bar, Duplicate and
/// cra://open?background=1, so the title and favicon fill in and the page is ready when its tab is opened.
public enum BackgroundTabLoad {
    /// Whether to make the page of `item` now. Not an empty tab, which has nothing to load, nor one whose page some
    /// window has already.
    public static func makesPage(for item: SidebarItem?, loaded: Bool) -> Bool {
        guard let tab = item?.tab else { return false }
        return !tab.url.isEmpty && !loaded
    }

    /// "Load pinned tabs when Cra opens" (PinnedLaunchLoad): how long after launch the tab at `index` loads. The open tab
    /// has a second to itself, and the launch doesn't stall on making many pages at once.
    public static func pinnedDelay(index: Int) -> TimeInterval { 1 + Double(index) * 0.2 }
}
