import CraCore
import Foundation
import Testing

/// Windows moves a tab's one live page to the window in use, and the others show the card (#1499).
struct PageElsewherePartTests {
    let a = UUID(), b = UUID()

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1499"))
    func theWindowInUseTakesThePageAndTheOtherShowsTheCard() {
        // Both show the tab; A holds its page; B comes into use.
        var windows = [PageElsewhere.Window(id: a, shows: true, holdsPage: true), PageElsewhere.Window(id: b, shows: true, holdsPage: false)]
        #expect(PageElsewhere.part(in: b, windows: windows, activeWindow: b) == .take(from: a))
        // Once B has it, A shows the card.
        windows = [PageElsewhere.Window(id: a, shows: true, holdsPage: false), PageElsewhere.Window(id: b, shows: true, holdsPage: true)]
        #expect(PageElsewhere.part(in: a, windows: windows, activeWindow: b) == .standIn)
        #expect(PageElsewhere.part(in: b, windows: windows, activeWindow: b) == .own)
    }

    @Test func aWindowThatSwitchedAwayGivesThePageBack() {
        // B holds the page in the background but shows another tab: A, still showing it, takes it back.
        let windows = [PageElsewhere.Window(id: a, shows: true, holdsPage: false), PageElsewhere.Window(id: b, shows: false, holdsPage: true)]
        #expect(PageElsewhere.part(in: a, windows: windows, activeWindow: b) == .take(from: b))
    }

    @Test func aTabNoOtherWindowHasIsTheWindowsOwn() {
        let windows = [PageElsewhere.Window(id: a, shows: true, holdsPage: false)]
        #expect(PageElsewhere.part(in: a, windows: windows, activeWindow: a) == .own)
    }
}
