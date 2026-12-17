import Foundation

public extension LinkPreview {
    /// The keys held on Windows (1 Shift, 2 Ctrl, 4 Alt, as the bridge reports them) as the Mac's flags for the click
    /// they make there, so the preview names what that click does: Ctrl-click opens a tab as ⌘-click does on the Mac
    /// (Ctrl+Shift in front, as ⇧⌘), Alt-click the split as ⌥, Shift-click the Peek as ⇧. Ctrl+Alt is AltGr to
    /// Windows and opens nothing of Cra's (LinkSplitClick), so it reads as ⌃: the address alone.
    static func modifiers(windowsKeys bits: Int) -> UInt {
        let ctrl = bits & 2 != 0, alt = bits & 4 != 0
        var keys: KeyChord.Modifiers = []
        if bits & 1 != 0 { keys.insert(.shift) }
        if ctrl && alt { keys.insert(.control) } else if ctrl { keys.insert(.command) } else if alt { keys.insert(.option) }
        return keys.rawValue
    }
}
