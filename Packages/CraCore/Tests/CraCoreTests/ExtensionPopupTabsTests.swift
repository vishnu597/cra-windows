import Foundation
import Testing
@testable import CraCore

/// An extension popup opened by Windows (a browser of its own) takes the tab it opens over for its current window's
/// active tab (PC test of #244, 18 Dec 2026: uBlock Origin Lite said "not a website" on example.com).
struct ExtensionPopupTabsTests {
    @Test func theScriptCarriesThePageAsALiteral() {
        let script = ExtensionPopupTabs.script(pageURL: "https://example.com/a\"b\u{2028}")
        #expect(script.contains(#"const pageURL = "https:\/\/example.com\/a\"b\u2028";"#)
                || script.contains(#"const pageURL = "https://example.com/a\"b\u2028";"#))
        #expect(!script.contains("\u{2028}"))
        #expect(script.hasPrefix("(() => {"))
        #expect(script.hasSuffix("})();\n"))
    }

    @Test func itOnlyActsInAnExtensionsPage() {
        let script = ExtensionPopupTabs.script(pageURL: "")
        #expect(script.contains("location.protocol !== 'chrome-extension:'"))
    }

    /// What it points at the page's window: queries for the current or last focused window, the current and last
    /// focused windows, and a capture of the visible tab.
    @Test func itRedirectsTheCurrentWindowsCalls() {
        let script = ExtensionPopupTabs.script(pageURL: "https://example.com/")
        for piece in ["currentWindow === true", "lastFocusedWindow === true", "windowId === CURRENT", "'captureVisibleTab'",
                      "'getCurrent', 'getLastFocused'", "lastAccessed"] {
            #expect(script.contains(piece), "\(piece)")
        }
    }
}
