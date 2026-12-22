import CraCore
import Testing

/// The Escape that cancels a sidebar drag on Windows keeps the picks.
struct DragEscapeTests {
    @Test func theKeyThatCancelsADragDoesNothingElse() {
        let escape = Escape()
        #expect(escape.takes(isRepeat: false, dragging: true, at: 0))
        #expect(escape.takes(isRepeat: true, dragging: false, at: 0.6), "still held")
        #expect(!escape.takes(isRepeat: false, dragging: false, at: 0.8), "the next press is its own")
    }

    @Test func theKeyThatTheDragSawFirstIsTakenWhenItsMessageComes() {
        let escape = Escape()
        escape.dragSawKey(at: 0)
        #expect(escape.takes(isRepeat: false, dragging: false, at: 0.02))
        #expect(escape.takes(isRepeat: true, dragging: false, at: 0.6))
        #expect(!escape.takes(isRepeat: false, dragging: false, at: 0.7))
    }

    @Test func aMessageThatNeverCameTakesNoLaterEscape() {
        let escape = Escape()
        escape.dragSawKey(at: 0)
        #expect(!escape.takes(isRepeat: false, dragging: false, at: 3))
        #expect(!escape.takes(isRepeat: true, dragging: false, at: 3.5))
    }

    @Test func withoutADragEscapeIsNotTaken() {
        let escape = Escape()
        #expect(!escape.takes(isRepeat: false, dragging: false, at: 1))
    }

    /// `#expect` can't call a mutating method.
    private final class Escape {
        private var value = DragEscape()
        func dragSawKey(at now: Double) { value.dragSawKey(at: now) }
        func takes(isRepeat: Bool, dragging: Bool, at now: Double) -> Bool { value.takes(isRepeat: isRepeat, dragging: dragging, at: now) }
    }
}
