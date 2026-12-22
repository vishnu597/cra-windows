/// Keys a one-line text field on Windows would type rather than leave to Cra's shortcuts.
public enum WindowsFieldKeys {
    /// Ctrl+Tab, with or without Shift or Alt: Windows' text fields type a tab for it, over the selected text, before a
    /// shortcut handler round the field hears of it. A bar's address field hands it to Cra first, for the tab switcher.
    public static func goesToShortcutsFirst(virtualKey: Int32, control: Bool) -> Bool {
        control && virtualKey == 0x09
    }
}
