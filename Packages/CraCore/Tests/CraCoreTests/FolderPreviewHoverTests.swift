import CraCore
import Foundation
import Testing

/// When the Windows folder preview opens and closes.
struct FolderPreviewHoverTests {
    let a = UUID(), b = UUID()
    let delay = FolderPreviewList.openDelay, grace = FolderPreviewList.closeGrace

    @Test func restingOnAFolderOpensItsPreview() {
        let hover = Hover()
        hover.entered(a, at: 0)
        #expect(hover.tick(at: delay / 2, open: nil, held: false) { $0 == a } == .none)
        #expect(hover.tick(at: delay, open: nil, held: false) { $0 == a } == .open(a))
        #expect(!hover.isWaiting)
    }

    @Test func leavingBeforeTheDelayOpensNothing() {
        let hover = Hover()
        hover.entered(a, at: 0)
        #expect(hover.tick(at: 0.1, open: nil, held: false) { _ in false } == .none)
        #expect(!hover.isWaiting)
    }

    /// The PC test: after a Ctrl-click the redrawn row says the pointer came on again.
    @Test func aPressedFolderStaysQuietUntilThePointerHasLeftIt() {
        let hover = Hover()
        hover.entered(a, at: 0)
        hover.pressed(a)
        hover.entered(a, at: 0.1)
        #expect(hover.tick(at: 5, open: nil, held: false) { $0 == a } == .none)
        #expect(hover.tick(at: 6, open: nil, held: false) { _ in false } == .none)
        #expect(!hover.isWaiting)
        hover.entered(a, at: 7)
        #expect(hover.tick(at: 7 + delay, open: nil, held: false) { $0 == a } == .open(a))
    }

    /// No exit event is needed: the row it would come from may be gone.
    @Test func theCardClosesOnceThePointerIsOffTheFolderAndTheCard() {
        let hover = Hover()
        #expect(hover.tick(at: 0, open: a, held: false) { $0 == a } == .none)
        #expect(hover.tick(at: 1, open: a, held: false) { _ in false } == .none)
        #expect(hover.tick(at: 1 + grace / 2, open: a, held: true) { _ in false } == .none, "it reached the card")
        #expect(hover.tick(at: 2, open: a, held: false) { _ in false } == .none)
        #expect(hover.tick(at: 2 + grace, open: a, held: false) { _ in false } == .close)
    }

    @Test func movingStraightToAnotherFolderOpensThatOne() {
        let hover = Hover()
        hover.entered(b, at: 0)
        #expect(hover.tick(at: 0, open: a, held: false) { $0 == b } == .none)
        #expect(hover.tick(at: grace, open: a, held: false) { $0 == b } == .close)
        hover.reset(keepingNext: true)
        #expect(hover.tick(at: delay, open: nil, held: false) { $0 == b } == .open(b))
    }

    /// `#expect` can't call a mutating method.
    private final class Hover {
        private var value = FolderPreviewHover()
        var isWaiting: Bool { value.isWaiting }
        func entered(_ id: UUID, at now: Double) { value.entered(id, at: now) }
        func reset(keepingNext: Bool) { value.reset(keepingNext: keepingNext) }
        func pressed(_ id: UUID) { value.pressed(id) }
        func tick(at now: Double, open: UUID?, held: Bool, over: (UUID) -> Bool) -> FolderPreviewHover.Step {
            value.tick(at: now, open: open, held: held, over: over)
        }
    }
}
