/// The manual import card and onboarding offer the same choices. An exported file remains
/// available even when no browser profile exists, and takes its own picker path (#928).
public enum WindowsImportChoice: Hashable {
    case browser(WindowsImportSource)
    case bookmarksFile

    public static func offered(_ browsers: [WindowsImportSource]) -> [WindowsImportChoice] {
        browsers.map(Self.browser) + [.bookmarksFile]
    }

    public var name: String {
        switch self {
        case .browser(let source): return source.name
        case .bookmarksFile: return "Bookmarks File"
        }
    }

    public func detail(profiles: [String]) -> String {
        switch self {
        case .browser(let source): return source.detail(profiles: profiles)
        case .bookmarksFile: return "Bookmarks exported as an HTML file"
        }
    }
}
