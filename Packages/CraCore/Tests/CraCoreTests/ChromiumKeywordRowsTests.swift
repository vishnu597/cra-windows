import CraCore
import Foundation
import Testing

/// Chromium's keywords table read as dictionaries, as Windows' SQLite hands them over.
struct ChromiumKeywordRowsTests {
    @Test func aRowBecomesItsEngine() {
        let row: [String: Any] = [
            "id": Int64(7), "short_name": "YouTube", "keyword": "yt", "url": "https://www.youtube.com/results?search_query={searchTerms}",
            "suggest_url": "", "favicon_url": "https://www.youtube.com/favicon.ico", "prepopulate_id": Int64(0),
            "safe_for_autoreplace": Int64(0), "is_active": Int64(1), "starter_pack_id": Int64(0), "sync_guid": "g",
        ]
        let engine = ChromiumSearchEngine(keywordsRow: row)
        #expect(engine == ChromiumSearchEngine(id: 7, name: "YouTube", keyword: "yt", url: "https://www.youtube.com/results?search_query={searchTerms}",
                                               faviconURL: "https://www.youtube.com/favicon.ico", syncGUID: "g"))
        #expect(engine?.takesTab == true)
    }

    @Test func aSiteChromiumAddedByItselfTakesNoTab() {
        let row: [String: Any] = ["id": Int64(8), "short_name": "example.com", "keyword": "example.com", "url": "https://example.com/?s={searchTerms}",
                                  "safe_for_autoreplace": Int64(1), "is_active": Int64(0)]
        #expect(ChromiumSearchEngine(keywordsRow: row)?.takesTab == false)
    }

    @Test func aRowWithoutAKeywordOrAddressIsNoEngine() {
        #expect(ChromiumSearchEngine(keywordsRow: ["keyword": "yt"]) == nil)
        #expect(ChromiumSearchEngine(keywordsRow: ["url": "https://example.com/{searchTerms}"]) == nil)
    }

    /// The columns asked for are the ones a row is read from.
    @Test func theQueryNamesEveryColumnRead() {
        for column in ["id", "short_name", "keyword", "url", "suggest_url", "favicon_url", "prepopulate_id", "safe_for_autoreplace",
                       "is_active", "starter_pack_id", "sync_guid"] {
            #expect(ChromiumSearchEngine.keywordsQuery.contains(column))
        }
        #expect(ChromiumSearchEngine.keywordsQuery.hasSuffix("FROM keywords"))
    }
}
