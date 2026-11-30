import Foundation

/// A button's second action on a held press (#416, the Mac's ButtonHold): Back and Forward show
/// the tab's history when held, as in Arc (LongPressButton, its menu 0.79–0.85 s after the press,
/// live 13 Nov 2026). A release before the delay is the button's own click; once the hold acted,
/// the release does nothing more.
public enum PressHold {
    public static let delay: TimeInterval = 0.75

    public enum Step: Equatable, Sendable {
        /// Still down and not held long enough: keep waiting.
        case wait
        /// Let go in time, or nothing to hold for (a key press): the button's own action.
        case click
        /// Held past the delay: the second action, and the release does nothing.
        case hold
    }

    /// What a press `elapsed` seconds old does now, the mouse button still `down` or not.
    /// `holds`: the button has a second action now (an enabled Back or Forward).
    public static func step(elapsed: TimeInterval, down: Bool, holds: Bool) -> Step {
        guard down else { return .click }
        guard holds else { return .click }
        return elapsed >= delay ? .hold : .wait
    }
}
