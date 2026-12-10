import Foundation

/// The keys of a window's own full screen on Windows (#1398's WindowFullscreenEscape, which the Mac reaches through
/// AppKit's ⌃⌘F and the green button). Windows has neither, so F11 with no modifier puts the window in and takes it
/// out, as in Chrome and Edge for Windows; a held F11's repeats don't flip it back and forth. Esc is the key
/// WindowFullscreenEscape counts: only with none of Ctrl, Shift and Alt, as the Mac's ⎋ has none of ⇧⌃⌥⌘.
public enum WindowFullscreenKey {
    /// VK_F11.
    public static let toggleKey: Int32 = 0x7A
    /// VK_ESCAPE.
    public static let escapeKey: Int32 = 0x1B

    /// A press of Windows virtual key `key` puts the window into, or takes it out of, its full screen.
    public static func toggles(key: Int32, control: Bool, shift: Bool, alt: Bool, isRepeat: Bool) -> Bool {
        key == toggleKey && !control && !shift && !alt && !isRepeat
    }

    /// A press WindowFullscreenEscape weighs (its repeats too: it ignores them itself).
    public static func isEscape(key: Int32, control: Bool, shift: Bool, alt: Bool) -> Bool {
        key == escapeKey && !control && !shift && !alt
    }

    /// The "again" hint as one line of text, for a toast that has no key cap: "⎋ again to exit fullscreen".
    public static var againLine: String { "\(WindowFullscreenEscape.againKeys) \(WindowFullscreenEscape.againText)" }
}
