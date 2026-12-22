import CraCore
import Foundation
import Testing

/// The Windows sidebar's Ctrl- and Shift-click picks on the store (#1972, #1931).
@MainActor
struct SidebarPicksTests {
    let f = StoreFixture()
    let picks: SidebarPicks
    let window: UUID
    /// A pinned folder with a tab inside, a second pinned folder, and three Today tabs, the first one open.
    let folder: UUID, inside: UUID, second: UUID
    let tabs: [UUID]

    init() {
        let store = f.store
        window = store.activeWindowID
        store.settings.newTabsAtTop = false
        folder = store.createFolder(named: "Work", in: f.space.pinnedContainerID, index: 0).id
        second = store.createFolder(named: "Play", in: f.space.pinnedContainerID, index: 1).id
        inside = store.createTab(url: "https://inside.test/", parent: folder, window: window).id
        tabs = (0..<3).map { store.createTab(url: "https://\($0).test/", window: store.activeWindowID).id }
        store.setExpanded(folder, true, window: window)
        store.selectTab(tabs[0], window: window)
        picks = SidebarPicks(store: store, windowID: window)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1972"))
    func ctrlAndShiftPickFoldersToo() {
        picks.pick(second, range: false)
        #expect(picks.ids == [tabs[0], second], "the open tab joins the picks")
        picks.clear()
        picks.pick(folder, range: false)
        picks.pick(second, range: true)
        #expect(picks.ids == [tabs[0], folder, inside, second])
        #expect(picks.group(for: folder) == [folder, second, tabs[0]], "the tab inside goes with its folder")
        #expect(picks.group(for: tabs[2]) == [tabs[2]], "a row not picked acts alone")
        #expect(picks.showsPickedMenu(on: second) && !picks.showsPickedMenu(on: tabs[2]))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1931"))
    func aNewTabEndsThePicksAndAPickedOneKeepsThem() {
        picks.pick(tabs[1], range: false)
        picks.sync(dragging: false)
        #expect(picks.ids == [tabs[0], tabs[1]])
        f.store.selectTab(tabs[1], window: window)
        picks.sync(dragging: false)
        #expect(picks.ids.count == 2)
        let new = f.store.createTab(url: "https://new.test/", window: window).id
        picks.sync(dragging: false)
        #expect(picks.ids.isEmpty && picks.anchor == new)
    }

    @Test func anotherSpaceEndsThePicksUnlessADragCarriesThem() {
        picks.pick(folder, range: false)
        picks.pick(second, range: false)
        // No tab open in the new space, so only the space can end them.
        let other = f.store.createSpace(title: "Other", emoji: "💼", focus: false)
        f.store.focusSpace(other.id, window: window)
        #expect(f.store.selectedTabID(window: window) == nil)
        picks.sync(dragging: true)
        #expect(picks.ids.count == 3)
        picks.sync(dragging: false)
        #expect(picks.ids.isEmpty)
    }

    /// The PC test: resting picked tabs on another space's icon showed that space and its open tab, which ended the picks,
    /// so only the pressed tab moved.
    @Test func aDragKeepsThePicksThroughAnotherSpacesOpenTab() {
        picks.pick(tabs[1], range: false)
        let other = f.store.createSpace(title: "Other", emoji: "💼", focus: false)
        f.store.focusSpace(other.id, window: window)
        let there = f.store.createTab(url: "https://there.test/", window: window).id
        #expect(f.store.selectedTabID(window: window) == there)
        picks.sync(dragging: true)
        #expect(picks.group(for: tabs[1]) == [tabs[0], tabs[1]])
        picks.sync(dragging: false)
        #expect(picks.ids.isEmpty)
    }

    @Test func aPickThatIsGoneIsLetGo() {
        picks.pick(tabs[1], range: false)
        picks.pick(tabs[2], range: false)
        f.store.archiveTab(tabs[2], reason: .manual)
        picks.sync(dragging: false)
        #expect(picks.ids == [tabs[0], tabs[1]])
    }

    @Test func ctrlWClosesPickedTabsTheOpenOneLastAndLeavesFolders() {
        #expect(picks.tabsToClose() == [tabs[0]])
        picks.pick(second, range: false)
        picks.pick(tabs[1], range: false)
        #expect(picks.tabsToClose() == [tabs[1], tabs[0]])
    }

    @Test func aPressThatBecameADragPutsThePicksBack() {
        picks.pick(tabs[1], range: false)
        let before = picks.state
        picks.pick(tabs[1], range: false)
        #expect(picks.ids == [tabs[0]])
        picks.restore(before)
        #expect(picks.ids == [tabs[0], tabs[1]] && picks.anchor == tabs[1])
    }

    @Test func pickedRowsDragTogether() {
        let row = { (id: UUID, i: Int, y: Double) in
            SidebarDropPlan.Row(itemID: id, parent: f.space.todayContainerID, index: i, depth: 0, minY: y, maxY: y + 30, minX: 0, maxX: 200)
        }
        let layout = SidebarDropPlan.Layout(rows: [row(tabs[0], 0, 10), row(tabs[1], 1, 42), row(tabs[2], 2, 74)],
                                            pinnedMinY: 0, pinnedMaxY: 0, todayMinY: 10, rowSpacing: 2)
        func resolve(_ id: UUID, _ group: [UUID], y: Double) -> SidebarDropPlan.Drop {
            SidebarDropPlan.resolve(dragged: id, group: group, at: (50, y), layout: layout, space: f.space.id, store: f.store)
        }
        #expect(resolve(tabs[1], [folder, tabs[1]], y: 25).target != .split(with: tabs[0], leading: true), "a folder goes into no split")
        let drop = resolve(tabs[1], [tabs[1], tabs[2]], y: 25)
        #expect(drop.target == .split(with: tabs[0], leading: true))
        #expect(SidebarDropPlan.apply(drop, group: [tabs[1], tabs[2]], store: f.store, window: window))
        #expect(f.store.paneTabIDs(for: tabs[0]).count == 3)
        #expect(SidebarDropPlan.endsPicks(drop, store: f.store))
    }

    @Test func picksThatDoNotAllFitASplitMakeNone() {
        let store = f.store
        let more = (3..<7).map { store.createTab(url: "https://\($0).test/", window: window).id }
        let split = store.createSplit(with: [tabs[1], tabs[2]])!
        let row = { (id: UUID, i: Int, y: Double) in
            SidebarDropPlan.Row(itemID: id, parent: f.space.todayContainerID, index: i, depth: 0, minY: y, maxY: y + 30, minX: 0, maxX: 200)
        }
        let layout = SidebarDropPlan.Layout(rows: [row(tabs[0], 0, 10), row(split.id, 1, 42)], pinnedMinY: 0, pinnedMaxY: 0, todayMinY: 10, rowSpacing: 2)
        func target(_ group: [UUID], y: Double) -> SidebarDropPlan.Target? {
            SidebarDropPlan.resolve(dragged: more[0], group: group, at: (50, y), layout: layout, space: f.space.id, store: store).target
        }
        // On a tab's middle three picks make Arc's four panes; four reorder instead.
        #expect(target(Array(more.prefix(3)), y: 24) == .split(with: tabs[0], leading: true))
        #expect(target(more, y: 24) == .insert(parent: f.space.todayContainerID, index: 0))
        // A split of two takes two more, not three.
        #expect(target(Array(more.prefix(2)), y: 57) == .into(split.id))
        #expect(target(Array(more.prefix(3)), y: 57) == nil)
    }

    @Test func aPickedFolderTakesNoDropInsideItself() {
        let row = SidebarDropPlan.Row(itemID: inside, parent: folder, index: 0, depth: 1, minY: 32, maxY: 62, minX: 0, maxX: 200)
        let layout = SidebarDropPlan.Layout(rows: [row], pinnedMinY: 0, pinnedMaxY: 70, todayMinY: 80, rowSpacing: 2)
        let drop = SidebarDropPlan.resolve(dragged: tabs[1], group: [folder, tabs[1]], at: (50, 34), layout: layout, space: f.space.id, store: f.store)
        #expect(drop.target == nil)
    }

    @Test func ofSeveralPicksThePageTakesThePressedTab() {
        picks.pick(tabs[1], range: false)
        picks.pick(folder, range: false)
        #expect(picks.group(for: tabs[1]).count == 3)
        #expect(picks.pageTab(dragging: tabs[1]) == tabs[1])
        #expect(picks.pageTab(dragging: folder) == nil)
    }
}
