import Foundation

/// The keywords table of a profile's Web Data, for an app whose SQLite hands over rows as dictionaries (Windows).
extension ChromiumSearchEngine {
    public static let keywordsQuery = """
    SELECT id, short_name, keyword, url, suggest_url, favicon_url, prepopulate_id, safe_for_autoreplace, \
    is_active, starter_pack_id, sync_guid FROM keywords
    """

    /// A row of `keywordsQuery`: integers as Int64, text as String, NULLs left out. nil without a keyword or an address.
    public init?(keywordsRow row: [String: Any]) {
        func text(_ column: String) -> String { row[column] as? String ?? "" }
        func number(_ column: String) -> Int64 { row[column] as? Int64 ?? 0 }
        guard !text("keyword").isEmpty, !text("url").isEmpty else { return nil }
        self.init(id: number("id"), name: text("short_name"), keyword: text("keyword"), url: text("url"),
                  suggestURL: text("suggest_url"), faviconURL: text("favicon_url"), prepopulateID: Int(number("prepopulate_id")),
                  safeForAutoreplace: number("safe_for_autoreplace") != 0, isActive: Int(number("is_active")),
                  starterPackID: Int(number("starter_pack_id")), syncGUID: text("sync_guid"))
    }
}
