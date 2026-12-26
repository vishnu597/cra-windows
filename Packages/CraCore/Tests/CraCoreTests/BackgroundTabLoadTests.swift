import Foundation
import Testing
@testable import CraCore

/// A Ctrl-clicked tab waited to load until it was picked on Windows (PC test, 25 Dec 2026); the Mac loads it at once.
@MainActor
struct BackgroundTabLoadTests {
    @Test func aLinkOpenedBehindThePageLoadsAtOnce() {
        let store = StoreFixture().store
        let source = store.createTab(url: "https://example.com/")
        let link = store.openLinkTab("https://example.com/next", from: source.id, inBackground: true)
        #expect(store.selectedTabID(window: nil) == source.id)
        #expect(BackgroundTabLoad.makesPage(for: store.item(link.id), loaded: false))
    }

    @Test func aTabWithNothingToLoadOrWithItsPageMakesNone() {
        let store = StoreFixture().store
        let tab = store.createTab(url: "https://example.com/", select: false)
        #expect(!BackgroundTabLoad.makesPage(for: store.item(tab.id), loaded: true))
        #expect(!BackgroundTabLoad.makesPage(for: SidebarItem.tab("", parent: UUID()), loaded: false))
        // Closed before its turn came.
        #expect(!BackgroundTabLoad.makesPage(for: nil, loaded: false))
    }

    /// The store names the copy it made and the tab it is of, which is what the app loads it by.
    @Test func duplicateNamesTheCopyToLoad() {
        let store = StoreFixture().store
        let source = store.createTab(url: "https://example.com/")
        var asked: [(UUID, UUID)] = []
        store.duplicatePage = { asked.append(($0, $1)) }
        let copy = store.duplicateTab(source.id)
        #expect(asked.count == 1)
        #expect(asked.first?.0 == source.id)
        #expect(asked.first?.1 == copy?.id)
    }

    @Test func pinnedTabsLoadOneByOneAfterTheOpenTab() {
        #expect(BackgroundTabLoad.pinnedDelay(index: 0) == 1)
        #expect(abs(BackgroundTabLoad.pinnedDelay(index: 5) - 2) < 0.001)
    }
}
