import Foundation

/// Standard's `$popup` rules (StandardPopupRules) as Windows keeps and asks them. The Mac's BlockLists keeps EasyList
/// whole beside the person's own lists; Windows' engine takes domains only, so it keeps just the pop-up rules, one per
/// line, and asks them itself before Chromium opens a page's new tab.
public enum WindowsPopupRules {
    /// The `$popup` rules in a fetched list's `text`, their exceptions and `$badfilter` lines; nil when it holds none
    /// (a sign-in page or an error in the list's place), so the copy kept before stays.
    public static func rules(inList text: String, address: String) -> [String]? {
        let rules = StandardPopupRules.rules(DesktopHidingRules.read(text, address: address, fetched: .distantPast))
        return rules.isEmpty ? nil : rules
    }

    /// The rules in a kept copy.
    public static func filters(kept text: String) -> PopupFilters {
        PopupFilters(lines: text.split(whereSeparator: \.isNewline).map(String.init))
    }

    /// Whether the page at `opener` may not open a tab at `url`. Only a website's page is asked about: an extension's
    /// popup and Cra's own pages open what the person picked in them.
    public static func stops(url: String, opener: String, filters: PopupFilters) -> Bool {
        let scheme = URL(string: opener)?.scheme?.lowercased()
        guard scheme != "chrome-extension", scheme != "chrome", scheme != "cra" else { return false }
        return filters.blocks(url: url, opener: opener)
    }
}
