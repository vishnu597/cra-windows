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

    /// Whether a download reported by a Web Store page is the extension Chromium fetches to install it: a .crx file,
    /// or Google's update service. It isn't the user's download: it closed the store's tab as a tab that only
    /// downloaded (DownloadOnlyTabs) and showed in Cra's downloads (PC test, 20 Dec 2026, uBlock Origin Lite, whose
    /// file was DDKJIAHEJLHFCAFBDDMGIAHCPHECMPFH_2026_1218_1630_0.crx). Chrome keeps such a download out of its list.
    public static func isInstallDownload(pageURL: String, downloadURL: String, path: String) -> Bool {
        guard isStore(pageURL) else { return false }
        if path.lowercased().hasSuffix(".crx") { return true }
        let url = downloadURL.lowercased()
        return url.contains("/service/update2/crx") || URL(string: url)?.path.hasSuffix(".crx") == true
    }
}
