import CraCore
import Testing

/// Windows keeps Ctrl+J for Downloads outside the bar, and Ctrl+N/P for New Window/Print.
struct WindowsCommandBarSelectionKeysTests {
    private func route(_ key: Int32, _ modifiers: KeyChord.Modifiers = .control,
                       visible: Bool = true, repeated: Bool = false) -> CommandBarSelectionKeys.WindowsRoute {
        CommandBarSelectionKeys.route(windowsVirtualKey: key, modifiers: modifiers,
                                      visible: visible, isRepeat: repeated)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1102"))
    func theVisibleBarTakesJAndKBeforeAppShortcuts() {
        #expect(route(0x4A) == .move(1))
        #expect(route(0x4B) == .move(-1))
        #expect(route(0x4A, visible: false) == .shortcuts)
        #expect(route(0x4B, visible: false) == .shortcuts)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1102"))
    func heldNavigationStillMovesButGlobalCommandsDoNotRepeat() {
        #expect(route(0x4A, repeated: true) == .move(1))
        #expect(route(0x4B, repeated: true) == .move(-1))
        #expect(route(0x4A, visible: false, repeated: true) == .pass)
        #expect(route(0x4B, visible: false, repeated: true) == .pass)
        #expect(route(0x09, visible: false, repeated: true) == .shortcuts, "Ctrl+Tab keeps cycling")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1102"))
    func onlyControlIsNavigation() {
        let chords: [KeyChord.Modifiers] = [[], .shift, .option, .command,
                                          [.control, .shift], [.control, .option], [.control, .command]]
        for modifiers in chords {
            #expect(route(0x4A, modifiers) == .shortcuts)
            #expect(route(0x4B, modifiers) == .shortcuts)
        }
        #expect(route(0x41) == .shortcuts, "Ctrl+A stays with the field")
        #expect(route(0x10) == .shortcuts, "a modifier alone is not navigation")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1102"))
    func downloadsNewWindowAndPrintKeepTheirWindowsDefaults() throws {
        let actions = KeyBindingDefaults.windows
        let defaults: [(Int32, String)] = [(0x4A, "viewDownloads"), (0x4E, "newWindow"), (0x50, "print")]
        for (key, id) in defaults {
            let chord = try #require(KeyChord(windowsVirtualKey: key, control: true, shift: false, alt: false))
            #expect(actions.first { $0.shortcuts.contains(chord) }?.id == id)
            #expect(route(key, visible: false) == .shortcuts)
        }
        #expect(route(0x4E) == .shortcuts, "Ctrl+N is not a row alias on Windows")
        #expect(route(0x50) == .shortcuts, "Ctrl+P is not a row alias on Windows")
    }
}
