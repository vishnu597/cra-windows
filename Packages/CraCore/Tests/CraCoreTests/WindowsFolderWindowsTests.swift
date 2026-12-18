import CraCore
import Foundation
import Testing

/// The Windows sidebar opens and closes folders through `SidebarStore` with its own window's id (#1664): each browser
/// window draws and changes its own folders, whichever window is in front. Before, it passed none, so a sidebar read
/// and changed the folders of the window in front (`activeWindowID`).
@MainActor
struct WindowsFolderWindowsTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1664"))
    func aWindowBehindChangesOnlyItsOwnFolders() {
        let f = StoreFixture()
        let first = f.store.window().id
        let folder = f.store.createFolder(named: "Work", in: f.space.pinnedContainerID).id
        let second = f.store.addWindow(spaceID: f.space.id, frame: nil).id
        #expect(f.store.isExpanded(folder, window: first) && f.store.isExpanded(folder, window: second),
                "a new window opens with the folders of the one it came from")

        // The first window is in front; the second, behind it, closes the folder from its own sidebar.
        f.store.activeWindowID = first
        f.store.setExpanded(folder, false, window: second)
        #expect(!f.store.isExpanded(folder, window: second))
        #expect(f.store.isExpanded(folder, window: first), "the window in front keeps it open")
        #expect(f.store.isExpanded(folder), "and so does what reads the window in use")

        // Revealing a tab inside opens the folder in the window that asked only.
        let tab = f.store.createTab(url: "https://example.com/", parent: folder, window: second)
        f.store.setExpanded(folder, false, window: first)
        f.store.revealInSidebar(tab.id, window: second)
        #expect(f.store.isExpanded(folder, window: second) && !f.store.isExpanded(folder, window: first))
    }
}
