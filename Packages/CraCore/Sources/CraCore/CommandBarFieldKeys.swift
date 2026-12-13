import Foundation

/// Which key presses in the Windows command bar's field go on to the window's shortcuts (#1428). The bar is a
/// window of its own on Windows, so without this Ctrl+Tab, Ctrl+1 or Ctrl+Y typed with the bar open ran nothing
/// and left the bar up, where Arc moves the tab and closes it.
///
/// The field keeps its own keys: plain typing (no Ctrl or Alt), Return with Ctrl or Alt (open in the background,
/// open in Split View), and Ctrl+A, C, V, X and Z, which select, copy, paste, cut and undo its text. Any other
/// Ctrl or Alt chord is offered to the window; a chord with no shortcut comes back to the field.
public enum CommandBarFieldKeys {
    /// Ctrl+A, C, V, X and Z: the field's editing keys.
    public static let editingKeys: Set<Int32> = [0x41, 0x43, 0x56, 0x58, 0x5A]

    public static func passesToWindow(windowsVirtualKey vk: Int32, control: Bool, shift: Bool, alt: Bool) -> Bool {
        guard control || alt else { return false }
        if vk == 0x0D { return false }
        if control, !shift, !alt, editingKeys.contains(vk) { return false }
        return true
    }
}
