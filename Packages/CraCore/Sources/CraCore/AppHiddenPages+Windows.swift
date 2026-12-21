import Foundation

/// The window messages that take a Windows window out of sight and bring it back. Windows has no ⌘H: a minimized
/// window is what hides its pages there.
public extension AppHiddenPages {
    /// What a message to a window says about it: true as it is minimized, or as the window it belongs to is (a Peek's
    /// card goes with its browser window); false as it is back; nil for a message about something else.
    static func windowMinimized(message: UInt32, wParam: UInt64, lParam: Int64) -> Bool? {
        switch message {
        case 0x0005:  // WM_SIZE: SIZE_MINIMIZED is 1; restored (0) and maximized (2) are on screen
            switch wParam {
            case 1: return true
            case 0, 2: return false
            default: return nil  // SIZE_MAXSHOW, SIZE_MAXHIDE: another window's
            }
        case 0x0018:  // WM_SHOWWINDOW: shown, or hidden because its owner is minimized (SW_PARENTCLOSING, 1)
            if wParam != 0 { return false }
            return lParam == 1 ? true : nil
        default: return nil
        }
    }
}
