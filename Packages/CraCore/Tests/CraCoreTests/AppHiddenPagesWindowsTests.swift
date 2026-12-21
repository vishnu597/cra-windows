import CraCore
import Testing

/// A minimized window's pages stop drawing on Windows, as ⌘H stops them on the Mac (#1912).
struct AppHiddenPagesWindowsTests {
    private static let size: UInt32 = 0x0005, showWindow: UInt32 = 0x0018

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1912"))
    func aMinimizedWindowHidesItsPagesUntilItIsBack() {
        #expect(AppHiddenPages.windowMinimized(message: Self.size, wParam: 1, lParam: 0) == true)
        // Restored, to its size or maximized.
        #expect(AppHiddenPages.windowMinimized(message: Self.size, wParam: 0, lParam: 0x0320_0500) == false)
        #expect(AppHiddenPages.windowMinimized(message: Self.size, wParam: 2, lParam: 0x0320_0500) == false)
        // Another window was maximized over it: nothing about this one.
        #expect(AppHiddenPages.windowMinimized(message: Self.size, wParam: 4, lParam: 0) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1912"))
    func aPeekGoesAndComesWithTheWindowUnderIt() {
        #expect(AppHiddenPages.windowMinimized(message: Self.showWindow, wParam: 0, lParam: 1) == true)
        #expect(AppHiddenPages.windowMinimized(message: Self.showWindow, wParam: 1, lParam: 3) == false)
        // Shown by Cra itself before Windows brings it back.
        #expect(AppHiddenPages.windowMinimized(message: Self.showWindow, wParam: 1, lParam: 0) == false)
        // Hidden by Cra: the page is on its way out anyway.
        #expect(AppHiddenPages.windowMinimized(message: Self.showWindow, wParam: 0, lParam: 0) == nil)
    }

    @Test func otherMessagesSayNothing() {
        #expect(AppHiddenPages.windowMinimized(message: 0x0006, wParam: 1, lParam: 1) == nil)
        #expect(AppHiddenPages.windowMinimized(message: 0x0232, wParam: 0, lParam: 0) == nil)
    }
}
