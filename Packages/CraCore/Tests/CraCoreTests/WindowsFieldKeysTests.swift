import CraCore
import Testing

struct WindowsFieldKeysTests {
    /// PC test, 21 Dec 2026: Ctrl+Tab while editing the toolbar's address cleared it and switched no tab.
    @Test func controlTabIsCrasInAnAddressField() {
        #expect(WindowsFieldKeys.goesToShortcutsFirst(virtualKey: 0x09, control: true))
        // Tab alone moves the focus, and the editing keys stay the field's.
        #expect(!WindowsFieldKeys.goesToShortcutsFirst(virtualKey: 0x09, control: false))
        #expect(!WindowsFieldKeys.goesToShortcutsFirst(virtualKey: 0x41, control: true), "Ctrl+A selects all")
    }
}
