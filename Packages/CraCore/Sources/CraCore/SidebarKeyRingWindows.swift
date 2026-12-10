import Foundation

/// The Windows side of ⌃Space's ring (SidebarKeyRing, #1387): XAML hands the sidebar a virtual key on KeyDown and
/// the typed character separately (CharacterReceived), where AppKit gives one event with both.
public extension SidebarKeyRing {
    /// A key press while the ring is up, by its Windows virtual key. Ctrl or Alt makes it a shortcut that ends the
    /// ring and goes on. ← → and Tab are kept, as the Mac's field keeps them; nil for a key whose character comes
    /// separately (`key(character:)`), or that does nothing.
    static func key(virtualKey: Int32, control: Bool, alt: Bool) -> Key? {
        switch virtualKey {
        case 0x10, 0x11, 0x12, 0x5B, 0x5C: return nil  // a modifier on its own
        default: break
        }
        if control || alt { return .pass }
        switch virtualKey {
        case 0x28: return .down
        case 0x26: return .up
        case 0x0D: return .choose
        case 0x1B: return .end
        case 0x25, 0x27, 0x09, 0x08, 0x2E: return .keep  // ← → Tab Backspace Delete
        default: return nil
        }
    }

    /// A typed character while the ring is up: printable ones open the command bar with it.
    static func key(character: Character) -> Key? {
        guard character.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return .text(String(character))
    }
}
