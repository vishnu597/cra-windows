import Foundation

public extension LinkPreview {
    /// The keys held on Windows (1 Shift, 2 Ctrl, 4 Alt, as the bridge reports them) as the Mac's flags for the click
    /// they make there, so the preview names what that click does: Ctrl-click opens a tab as ⌘-click does on the Mac
    /// (Ctrl+Shift in front, as ⇧⌘), Alt-click the split as ⌥, Shift-click the Peek as ⇧, and Ctrl+Alt-click a Little
    /// Window as ⌘⌥ (Arc for Windows' Little Arc; the same reading as the click itself, WindowLinkClick).
    static func modifiers(windowsKeys bits: Int) -> UInt {
        var keys: KeyChord.Modifiers = []
        if bits & 1 != 0 { keys.insert(.shift) }
        if bits & 2 != 0 { keys.insert(.command) }
        if bits & 4 != 0 { keys.insert(.option) }
        return keys.rawValue
    }
}
