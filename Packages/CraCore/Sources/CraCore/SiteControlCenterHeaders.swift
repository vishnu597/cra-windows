import Foundation

/// The Site Control Center's section headers (Arc 1.177, giladgd's recordings, #1815): hovering a section shows a word
/// at its header's right end, which opens a page: "Manage" on Extensions (Chrome's extensions page), "More" on
/// Settings (Chromium's settings for the site, in a Peek: SiteSettingsPage). The word fades in and out over 0.1 s
/// (four to five frames at 42 fps); it popped in and out before.
public enum SiteControlCenterHeaders {
    public enum Section: Sendable, Equatable {
        case extensions
        case settings
    }

    public static let fadeDuration: TimeInterval = 0.1

    public static func title(_ section: Section) -> String {
        switch section {
        case .extensions: "Extensions"
        case .settings: "Settings"
        }
    }

    /// The word a hover shows at the header's right end.
    public static func hoverText(_ section: Section) -> String {
        switch section {
        case .extensions: "Manage"
        case .settings: "More"
        }
    }

    /// What clicking the word opens: the extensions page, or the site's settings (nil for a page without a host).
    public static func destination(_ section: Section, pageURL: String) -> String? {
        switch section {
        case .extensions: SiteControlCenter.manageExtensionsURL
        case .settings: SiteSettingsPage.url(for: pageURL)
        }
    }
}
