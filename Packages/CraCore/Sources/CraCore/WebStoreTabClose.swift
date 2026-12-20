import Foundation

/// A Chrome Web Store tab that Chromium closes on its own. On Windows, installing uBlock Origin Lite from the store
/// archived the store's tab (PC test, 18 Dec 2026): its page went the way a page's own window.close() goes, which
/// Cra takes as the tab closing. The store never closes itself, so a close there is Chromium's, during an install,
/// and the tab stays: its page is made again when it shows.
public enum WebStoreTabClose {
    /// Whether `url` is a page of the Chrome Web Store: chromewebstore.google.com, or the old chrome.google.com/webstore.
    public static func isStore(_ url: String) -> Bool {
        guard let u = URL(string: url), let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = u.host?.lowercased() else { return false }
        if host == "chromewebstore.google.com" { return true }
        return host == "chrome.google.com" && (u.path == "/webstore" || u.path.hasPrefix("/webstore/"))
    }

    /// Whether a page that closed without Cra asking (window.close(), or Chromium itself) closes its tab: anything
    /// but the Web Store.
    public static func closesTab(pageURL: String) -> Bool { !isStore(pageURL) }
}
