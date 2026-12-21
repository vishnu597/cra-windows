import CraCore
import Foundation
import Testing

/// Delete Space… asks first when the space holds something, in Arc's words, and the last space can't go.
@MainActor
struct SpaceDeleteConfirmationTests {
    @Test
    func asksBeforeArchivingTheSpacesTabs() {
        let p = SpaceDeleteConfirmation.prompt(title: "Work", spaceCount: 3)
        #expect(p.canDelete)
        #expect(p.title == "Delete your “Work” Space?")
        #expect(p.message == "This will archive all the tabs and folders inside it.")
    }

    @Test
    func theLastSpaceStays() {
        let p = SpaceDeleteConfirmation.prompt(title: "Only", spaceCount: 1)
        #expect(!p.canDelete && p.message == nil && p.title == "You need at least one space.")
    }

    @Test
    func onlyTheRedDeleteDeletes() {
        let p = SpaceDeleteConfirmation.prompt(title: "Work", spaceCount: 2)
        #expect(p.actions.map(\.title) == ["Delete", "Cancel"])
        #expect(p.actions.first?.role == .destructive)
        #expect(p.deletes(picked: 0))
        #expect(!p.deletes(picked: 1) && !p.deletes(picked: nil))
    }

    @Test
    func theLastSpacesNoticeHasOnlyOK() {
        let p = SpaceDeleteConfirmation.prompt(title: "Only", spaceCount: 1)
        #expect(p.actions.map(\.title) == ["OK"])
        #expect(!p.deletes(picked: 0))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1944"))
    func anEmptySpaceGoesWithoutAsking() {
        let f = StoreFixture()
        let first = f.space.id
        #expect(SpaceDeleteConfirmation.prompt(deleting: first, in: f.store)?.canDelete == false, "the only space stays, empty or not")
        let work = f.store.createSpace(title: "Work", emoji: "💼")
        #expect(SpaceDeleteConfirmation.prompt(deleting: work.id, in: f.store) == nil)
        #expect(SpaceDeleteConfirmation.prompt(deleting: UUID(), in: f.store) == nil)

        _ = f.store.createFolder(named: "Plans", in: work.pinnedContainerID)
        #expect(SpaceDeleteConfirmation.prompt(deleting: work.id, in: f.store)?.title == "Delete your “Work” Space?",
                "a folder is archived as much as a tab")
    }
}
