import Foundation

/// Windows' side of WindowLinkClick (#1771): the keys a page's last press had, as the Windows bridge reports them, and
/// the tab Chromium asks for after a Ctrl-click, a middle click or a Ctrl+Alt-click in a Peek or a Little Window.
extension WindowLinkClick {
    /// The bridge's bits for a page's last press: 1 Shift, 2 Ctrl, 4 Alt, 8 the middle button.
    public static let windowsMiddleButton = 8

    /// The keys a page's last press had, in the Mac's terms for these clicks: Ctrl is ⌘ (Ctrl-click is Chromium's tab
    /// behind on Windows, as ⌘-click is on the Mac), Alt is ⌥, Shift ⇧. Arc for Windows reads its clicks the same way
    /// (Ctrl+Alt-click opens Little Arc). LinkSplitClick.modifiers(windowsKeys:) keeps Ctrl as ⌃, so only Alt alone is
    /// its Option-click; here Ctrl+Alt is ⌥⌘. The middle button adds no key.
    public static func modifiers(windowsKeys bits: Int) -> UInt {
        var keys: KeyChord.Modifiers = []
        if bits & 1 != 0 { keys.insert(.shift) }
        if bits & 2 != 0 { keys.insert(.command) }
        if bits & 4 != 0 { keys.insert(.option) }
        return keys.rawValue
    }

    /// What a tab Chromium asks for on Windows does in a Peek or a Little Window: a Ctrl-click or a middle click
    /// (`inBackground`), a Ctrl+Shift-click (in front), or a Ctrl+Alt-click, which is Chromium's split view and comes as a
    /// tab in front where the page offers no split. Only a click seen in this page (`clickAge` -1: none, or too long
    /// ago) decides: Cra's own page menu ("Open Link in New Tab") asks with no click of the page's, and keeps opening a
    /// Little Window, as the Mac's page menu does. The click's keys first (`outcome`), then a click's tab behind or in
    /// front (`tabBehind`, `tabInFront`: a Little Window loads it). Nil: as before (a Peek's goes to a tab in its
    /// window, a Little Window's to another Little Window).
    public static func windowsNewTab(_ url: String, inBackground: Bool, clickModifiers: UInt, clickAge: TimeInterval,
                                     in place: Place, littleWindowSwitch: Bool) -> Outcome? {
        guard clickAge >= 0, clickAge <= LinkSplitClick.freshness else { return nil }
        if let outcome = outcome(of: url, clickModifiers: clickModifiers, clickAge: clickAge, in: place,
                                 littleWindowSwitch: littleWindowSwitch) {
            return outcome
        }
        return inBackground ? tabBehind(url, in: place) : tabInFront(url, in: place)
    }
}
