import CraCore
import Foundation
import Testing

/// A click on a folder opened it on the press and closed it again on the release (PC test, 21 Dec 2026).
@MainActor
struct SidebarPressTests {
    let f = StoreFixture()

    @Test func aClickOpensAFolderAndTheNextOneClosesIt() {
        let store = f.store, window = store.activeWindowID
        let folder = store.createFolder(named: "Work", in: f.space.pinnedContainerID, index: 0).id
        store.setExpanded(folder, false, window: window)
        SidebarPress.folder(folder, store: store, window: window).released()
        #expect(store.isExpanded(folder, window: window))
        SidebarPress.folder(folder, store: store, window: window).released()
        #expect(!store.isExpanded(folder, window: window))
    }

    @Test func aDragLeavesTheFolderAsItWas() {
        let store = f.store, window = store.activeWindowID
        let folder = store.createFolder(named: "Work", in: f.space.pinnedContainerID, index: 0).id
        for open in [false, true] {
            store.setExpanded(folder, open, window: window)
            let press = SidebarPress.folder(folder, store: store, window: window)
            #expect(store.isExpanded(folder, window: window) != open)
            press.becameDrag()
            #expect(store.isExpanded(folder, window: window) == open)
        }
    }

    @Test func aWaitingPressActsOnlyOnItsRelease() {
        var clicks = 0
        SidebarPress.waits { clicks += 1 }.becameDrag()
        #expect(clicks == 0)
        SidebarPress.waits { clicks += 1 }.released()
        #expect(clicks == 1)
    }
}
