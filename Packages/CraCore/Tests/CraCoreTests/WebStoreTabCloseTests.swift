import CraCore
import Foundation
import Testing

/// A Web Store tab that closes during an install stays (PC test of #244, 18 Dec 2026).
struct WebStoreTabCloseTests {
    @Test func theStoreIsKnownByItsHost() {
        #expect(WebStoreTabClose.isStore("https://chromewebstore.google.com/detail/ddkjiahejlhfcafbddmgiahcphecmpfh"))
        #expect(WebStoreTabClose.isStore("https://ChromeWebStore.google.com/"))
        #expect(WebStoreTabClose.isStore("https://chrome.google.com/webstore/detail/x"))
        #expect(!WebStoreTabClose.isStore("https://chrome.google.com/webstorefront"))
        #expect(!WebStoreTabClose.isStore("https://example.com/chromewebstore.google.com"))
        #expect(!WebStoreTabClose.isStore("chrome-extension://abc/popup.html"))
        #expect(!WebStoreTabClose.isStore(""))
    }

    @Test func aStorePageClosingKeepsItsTab() {
        #expect(!WebStoreTabClose.closesTab(pageURL: "https://chromewebstore.google.com/detail/x"))
        #expect(WebStoreTabClose.closesTab(pageURL: "https://example.com/"))
        #expect(WebStoreTabClose.closesTab(pageURL: "https://accounts.google.com/o/oauth2/auth"))
    }
}
