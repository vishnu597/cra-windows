import CraCore
import Foundation
import Testing

/// PC test, 20 Dec 2026: installing from the store archived its tab through the CRX download, not a page close.
@Test func webStoreInstallDownloadIsNotTheUsers() {
    let store = "https://chromewebstore.google.com/detail/ublock-origin-lite/ddkjiahejlhfcafbddmgiahcphecmpfh"
    #expect(WebStoreTabClose.isInstallDownload(pageURL: store, downloadURL: "https://clients2.google.com/service/update2/crx?response=redirect&x=id%3Dddkj",
                                               path: "C:\\Users\\a\\Downloads\\DDKJIAHEJLHFCAFBDDMGIAHCPHECMPFH_2026_1218_1630_0.crx"))
    #expect(WebStoreTabClose.isInstallDownload(pageURL: store, downloadURL: "https://clients2.googleusercontent.com/crx/blobs/x/EXT_1_0.crx", path: ""))
    #expect(!WebStoreTabClose.isInstallDownload(pageURL: store, downloadURL: "https://example.com/report.pdf", path: "C:\\report.pdf"))
    #expect(!WebStoreTabClose.isInstallDownload(pageURL: "https://example.com/", downloadURL: "https://example.com/a.crx", path: "C:\\a.crx"))
}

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
