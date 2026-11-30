import CraCore
import Testing

/// Held Back and Forward show the history on Windows as on the Mac (#416).
struct PressHoldTests {
    @Test func aQuickReleaseClicks() {
        #expect(PressHold.step(elapsed: 0.1, down: true, holds: true) == .wait)
        #expect(PressHold.step(elapsed: 0.3, down: false, holds: true) == .click)
    }

    @Test func aHeldPressShowsTheMenu() {
        #expect(PressHold.step(elapsed: 0.74, down: true, holds: true) == .wait)
        #expect(PressHold.step(elapsed: PressHold.delay, down: true, holds: true) == .hold)
        #expect(PressHold.delay == 0.75, "Arc's menu showed 0.79–0.85 s after the press")
    }

    @Test func nothingToHoldForClicksAtOnce() {
        // A disabled Back, or a key press (no mouse button down).
        #expect(PressHold.step(elapsed: 0, down: true, holds: false) == .click)
        #expect(PressHold.step(elapsed: 0, down: false, holds: true) == .click)
    }
}
