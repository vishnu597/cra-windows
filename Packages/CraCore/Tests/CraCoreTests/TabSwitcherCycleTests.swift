import CraCore
import Foundation
import Testing

/// Arc's tab switcher on Ctrl+Tab: its cards and selection (Windows reads it; the Mac's
/// TabSwitcher keeps the same rules).
struct TabSwitcherCycleTests {
    let tabs = (0..<4).map { _ in UUID() }

    @Test func closingACardKeepsItsSlotAndDropsTheLastOne() {
        var cycle = TabSwitcherCycle()
        _ = cycle.open(tabs, delta: 1)
        cycle.replaceAfterClosing([tabs[0], tabs[2], tabs[3]])
        #expect(cycle.selected == tabs[2])
        cycle.select(2)
        cycle.replaceAfterClosing([tabs[0], tabs[2]])
        #expect(cycle.selected == tabs[2])
        cycle.replaceAfterClosing([])
        #expect(!cycle.isOpen)
        let choice = cycle.close(commit: true)
        #expect(choice == nil)
    }

    @Test func aSplitClosesAsOneCardWithTheOpenPaneLast() {
        let order = TabSwitcherKeys.tabsToClose(tab: tabs[1], panes: tabs, pinned: false)
        #expect(order == [tabs[0], tabs[2], tabs[3], tabs[1]])
        var record = ReopenClosedPicks.Records()
        record.keep(order, front: tabs[1])
        let archive = Array(order.reversed())
        let reopened = record.reopening(tabs[1], inPlace: true, archived: archive)
        #expect(reopened?.tabs == archive)
        #expect(TabSwitcherKeys.tabsToClose(tab: tabs[1], panes: tabs, pinned: true) == [tabs[1]])
        #expect(TabSwitcherKeys.tabsToClose(tab: tabs[0], panes: [], pinned: false) == [tabs[0]])
    }

    @Test func theFirstPressOpensOnTheNextCardOrTheLast() {
        var forward = TabSwitcherCycle(), backward = TabSwitcherCycle(), one = TabSwitcherCycle(), none = TabSwitcherCycle()
        let opened = [forward.open(tabs, delta: 1), backward.open(tabs, delta: -1), one.open([tabs[0]], delta: 1), none.open([], delta: 1)]
        #expect(opened == [true, true, true, false])
        #expect(forward.selected == tabs[1])
        #expect(backward.selected == tabs[3])
        #expect(one.selected == tabs[0])
        #expect(!none.isOpen)
    }

    @Test func movingWrapsRoundTheEnds() {
        var cycle = TabSwitcherCycle()
        _ = cycle.open(tabs, delta: 1)
        cycle.move(1); cycle.move(1); cycle.move(1)
        #expect(cycle.selectedIndex == 0)
        cycle.move(-1)
        #expect(cycle.selected == tabs[3])
        cycle.select(2)
        #expect(cycle.selected == tabs[2])
        cycle.select(9)
        #expect(cycle.selected == tabs[2], "no card there")
    }

    @Test func committingAnswersTheCardAndCancellingNothing() {
        var cycle = TabSwitcherCycle()
        _ = cycle.open(tabs, delta: 1)
        let committed = cycle.close(commit: true)
        #expect(committed == tabs[1] && !cycle.isOpen)
        _ = cycle.open(tabs, delta: 1)
        let cancelled = cycle.close(commit: false)
        #expect(cancelled == nil && !cycle.isOpen)
        let again = cycle.close(commit: true)
        #expect(again == nil, "closed already")
    }

    @Test func theCardsLeaveOutUnloadedPinnedTabsAndStopAtFive() {
        let ids = (0..<8).map { _ in UUID() }
        let pinned: Set<UUID> = [ids[1], ids[2], ids[0]]
        let loaded: Set<UUID> = [ids[2]]
        let cards = TabSwitcherCycle.cards(recent: ids, selected: ids[0], isPinned: pinned.contains, isLoaded: loaded.contains)
        // The open pinned tab stays, the loaded one too, the unloaded one goes.
        #expect(cards == [ids[0], ids[2], ids[3], ids[4], ids[5]])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/554")) func aSplitsCardStaysWhileAnyPaneIsOpen() {
        let ids = (0..<4).map { _ in UUID() }
        let pinnedSplit = UUID(), closedSplit = UUID()
        let recent = [
            RecentTabOrder.Card(id: pinnedSplit, panes: [ids[0], ids[1]], opens: ids[0], isSplit: true),
            RecentTabOrder.Card(id: closedSplit, panes: [ids[2], ids[3]], opens: ids[2], isSplit: true),
        ]
        let pinned = Set(ids), loaded: Set<UUID> = [ids[1]]
        let cards = TabSwitcherCycle.cards(recent, selected: nil, isPinned: pinned.contains, isLoaded: loaded.contains)
        #expect(cards.map(\.id) == [pinnedSplit], "one open pane keeps the split; none drops it")
        #expect(TabSwitcherCycle.cards(recent, selected: ids[3], isPinned: pinned.contains, isLoaded: { _ in false }).map(\.id) == [closedSplit])
    }

    @Test func thePanelIsArcsSize() {
        #expect(TabSwitcherLayout.panelSize(count: 3) == CGSize(width: 577, height: 190))
        #expect(TabSwitcherLayout.panelSize(count: 0) == TabSwitcherLayout.panelSize(count: 1))
        let window: CGFloat = 213 + 80
        #expect(abs(TabSwitcherLayout.windowSize(count: 1).width - window) < 0.001)
    }

    @Test func theSelectedCardTakesTheSpacesHue() {
        let grey = SpaceTheme.presets[0]
        let dark = grey.switcherHighlightRGBA(dark: true), light = grey.switcherHighlightRGBA(dark: false)
        for c in [dark, light] { #expect((0...1).contains(c.r) && (0...1).contains(c.g) && (0...1).contains(c.b)) }
        var red = grey
        red.accent = "#FF0000"
        let r = red.switcherHighlightRGBA(dark: true)
        #expect(r.a == 0.48 && red.switcherHighlightRGBA(dark: false).a == 1)
        #expect(r.r > r.g && r.r > r.b, "a red space's card is red")
        var none = grey
        none.accent = "#808080"
        let g = none.switcherHighlightRGBA(dark: true)
        #expect(g == (1, 1, 1, 0.10))
        #expect(none.switcherHighlightRGBA(dark: false) == (0, 0, 0, 0.24))
    }
}
