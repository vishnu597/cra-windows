import Foundation
import Testing
@testable import CraCore

@Suite struct SidebarKeyRingWindowsTests {
    typealias R = SidebarKeyRing

    /// ↑ ↓ walk, Enter opens, Esc ends; Ctrl or Alt with any key is a shortcut that ends the ring and goes on.
    @Test
    func windowsKeysWalkTheRing() {
        #expect(R.key(virtualKey: 0x28, control: false, alt: false) == .down)
        #expect(R.key(virtualKey: 0x26, control: false, alt: false) == .up)
        #expect(R.key(virtualKey: 0x0D, control: false, alt: false) == .choose)
        #expect(R.key(virtualKey: 0x1B, control: false, alt: false) == .end)
        #expect(R.key(virtualKey: 0x28, control: true, alt: false) == .pass)
        #expect(R.key(virtualKey: 0x41, control: false, alt: true) == .pass)
        for kept: Int32 in [0x25, 0x27, 0x09, 0x08, 0x2E] { #expect(R.key(virtualKey: kept, control: false, alt: false) == .keep) }
    }

    /// Ctrl pressed on its own (on the way to Ctrl+Space again) doesn't end the ring; a letter's key waits for its
    /// character.
    @Test
    func modifiersAndLettersWait() {
        #expect(R.key(virtualKey: 0x11, control: true, alt: false) == nil)
        #expect(R.key(virtualKey: 0x10, control: false, alt: false) == nil)
        #expect(R.key(virtualKey: 0x41, control: false, alt: false) == nil)
    }

    /// A printable character opens the command bar with it; control characters (Enter's \r, Esc) don't.
    @Test
    func typedCharactersSearch() {
        #expect(R.key(character: "g") == .text("g"))
        #expect(R.key(character: "é") == .text("é"))
        #expect(R.key(character: "\r") == nil)
        #expect(R.key(character: "\u{1B}") == nil)
        #expect(R.outcome(of: R.key(character: "g")!, at: nil, in: []) == .type("g"))
    }
}
