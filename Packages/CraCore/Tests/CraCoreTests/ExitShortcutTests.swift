import CraCore
import Testing

/// GitHub #1512: Arc's Exit, ⎋ by default, a shortcut of its own that full screen and Peek follow.
struct ExitShortcutTests {
    static let esc = KeyChord.Press(characters: "\u{1B}", keyCode: 53, modifiers: 0)

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1512"))
    func escapeByDefault() {
        let chords = [ExitShortcut.defaultChord]
        #expect(ExitShortcut.matches(Self.esc, chords: chords, typable: { _ in true }))
        // Caps Lock doesn't count; ⇧⎋ is another key (Task Manager, #855).
        #expect(ExitShortcut.matches(.init(characters: "\u{1B}", keyCode: 53, modifiers: 1 << 16), chords: chords, typable: { _ in true }))
        #expect(!ExitShortcut.matches(.init(characters: "\u{1B}", keyCode: 53, modifiers: KeyChord.Modifiers.shift.rawValue), chords: chords, typable: { _ in true }))
        #expect(ExitShortcut.keys(chords) == "⎋")
        #expect(ExitShortcut.entryText(keys: "⎋") == "To exit full screen, press ⎋.", "Arc's words, as before #1512")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1512"))
    func anotherKeyTakesItsPlace() {
        let chords = [KeyChord(key: "e", modifiers: KeyChord.Modifiers.control.rawValue)]
        #expect(ExitShortcut.matches(.init(characters: "e", keyCode: 14, modifiers: KeyChord.Modifiers.control.rawValue), chords: chords, typable: { _ in true }))
        #expect(!ExitShortcut.matches(Self.esc, chords: chords, typable: { _ in true }), "⎋ no longer exits")
        #expect(ExitShortcut.keys(chords) == "⌃E")
        #expect(ExitShortcut.entryText(keys: "⌃E") == "To exit full screen, press ⌃E.")
    }

    /// Windows reads a press as its VK_* code: Esc (0x1B) is Exit's default key there too, although no command's
    /// chord can be Esc (PC test, 18 Dec 2026: Esc did nothing in full screen or a Peek).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1512"))
    func windowsEscapeByDefault() {
        let chords = [ExitShortcut.defaultChord]
        #expect(ExitShortcut.matches(windowsVirtualKey: 0x1B, control: false, shift: false, alt: false, chords: chords))
        #expect(!ExitShortcut.matches(windowsVirtualKey: 0x1B, control: false, shift: true, alt: false, chords: chords), "Shift+Esc is another key")
        #expect(!ExitShortcut.matches(windowsVirtualKey: 0x1B, control: true, shift: false, alt: false, chords: chords))
        #expect(!ExitShortcut.matches(windowsVirtualKey: 0x45, control: false, shift: false, alt: false, chords: chords))
        #expect(!ExitShortcut.matches(windowsVirtualKey: 0x1B, control: false, shift: false, alt: false, chords: []))

        let ctrlE = [KeyChord(key: "e", modifiers: KeyChord.Modifiers.control.rawValue)]
        #expect(ExitShortcut.matches(windowsVirtualKey: 0x45, control: true, shift: false, alt: false, chords: ctrlE))
        #expect(!ExitShortcut.matches(windowsVirtualKey: 0x1B, control: false, shift: false, alt: false, chords: ctrlE), "Esc no longer exits")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1512"))
    func noKeysNothingExitsByKey() {
        #expect(!ExitShortcut.matches(Self.esc, chords: [], typable: { _ in true }))
        #expect(ExitShortcut.keys([]) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1512"))
    func neverLookedUpAsACommand() {
        // Plain ⎋ is the page's and then whatever is open: a key lookup that found Exit would take every Esc.
        #expect(!ExitShortcut.isLookedUpByKey("exit"))
        #expect(ExitShortcut.isLookedUpByKey("closeTab"))
    }
}
