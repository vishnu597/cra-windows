import CraCore
import Testing

struct CommandBarFieldKeysTests {
    /// Ctrl+Tab, Ctrl+1 and Ctrl+Y reach the window's shortcuts with the bar open (#1428, PC test 13 Dec 2026).
    @Test func tabSwitchingChordsReachTheWindow() {
        #expect(CommandBarFieldKeys.passesToWindow(windowsVirtualKey: 0x09, control: true, shift: false, alt: false))
        #expect(CommandBarFieldKeys.passesToWindow(windowsVirtualKey: 0x09, control: true, shift: true, alt: false))
        #expect(CommandBarFieldKeys.passesToWindow(windowsVirtualKey: 0x31, control: true, shift: false, alt: false))
        #expect(CommandBarFieldKeys.passesToWindow(windowsVirtualKey: 0x59, control: true, shift: false, alt: false))
        #expect(CommandBarFieldKeys.passesToWindow(windowsVirtualKey: 0x27, control: true, shift: false, alt: true))
    }

    @Test func theFieldKeepsTypingAndItsEditingKeys() {
        #expect(!CommandBarFieldKeys.passesToWindow(windowsVirtualKey: 0x09, control: false, shift: false, alt: false))
        #expect(!CommandBarFieldKeys.passesToWindow(windowsVirtualKey: 0x41, control: false, shift: true, alt: false))
        for key: Int32 in [0x41, 0x43, 0x56, 0x58, 0x5A] {
            #expect(!CommandBarFieldKeys.passesToWindow(windowsVirtualKey: key, control: true, shift: false, alt: false))
        }
        #expect(CommandBarFieldKeys.passesToWindow(windowsVirtualKey: 0x43, control: true, shift: true, alt: false))
    }

    @Test func returnWithCtrlOrAltStaysTheBars() {
        #expect(!CommandBarFieldKeys.passesToWindow(windowsVirtualKey: 0x0D, control: true, shift: false, alt: false))
        #expect(!CommandBarFieldKeys.passesToWindow(windowsVirtualKey: 0x0D, control: false, shift: false, alt: true))
    }
}
