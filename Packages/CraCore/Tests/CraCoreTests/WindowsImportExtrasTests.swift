import CraCore
import Foundation
import Testing

/// What Windows' import brings besides the sidebar (sync #47): Arc for Windows' ⌘T picks (#1726) and the
/// pages visited in the other browser (#1761), through `WindowsImportSource` and the store, as the Windows
/// app calls them.
@MainActor
struct WindowsImportExtrasTests {
    private static var typedFixtures: URL {
        Bundle.module.resourceURL!.appendingPathComponent("Fixtures/TypedHistory", isDirectory: true)
    }

    private func folders(_ root: URL) -> WindowsImportSource.Folders {
        WindowsImportSource.Folders(local: root.appendingPathComponent("Local", isDirectory: true),
                                    roaming: root.appendingPathComponent("Roaming", isDirectory: true))
    }

    /// Arc for Windows keeps the same StorableCommandBarAdditionalRanking.json beside its sidebar: an import from
    /// its package folder brings the picks into Cra's commandbar.json, page and tab picks only, and a second
    /// import adds nothing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func arcForWindowsBringsItsCommandBarPicks() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cra-win-picks-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let folders = folders(root)
        let parent = folders.local.appendingPathComponent("Packages/TheBrowserCompany.Arc_ttt1ap7aakyb4/LocalCache/Local", isDirectory: true)
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        try fm.copyItem(at: ImportTests.arc, to: parent.appendingPathComponent("Arc", isDirectory: true))

        let plan = try WindowsImportSource.arc.plan(in: folders)
        #expect(Set(plan.commandBarPicks.map(\.url)).isSuperset(of: ["https://example.com/mail", "https://example.com/docs",
                                                                       "https://example.com/tracker"]),
                "both profiles' page and tab picks come from Arc for Windows' folder")

        let f = StoreFixture()
        defer { try? fm.removeItem(at: f.directory) }
        f.store.apply(plan, includeArchive: false, includeSettings: false, favicons: nil)
        let picked = Set(f.store.ranking.queriesToSelected.values)
        #expect(picked.isSuperset(of: ["https://example.com/mail", "https://example.com/calendar", "https://example.com/blog",
                                       "https://example.com/news", "https://example.com/docs", "https://example.com/tracker"]))
        #expect(!picked.contains("https://search.example.com/?q=weather"), "a search pick stays behind")
        let before = f.store.ranking
        f.store.apply(plan, includeArchive: false, includeSettings: false, favicons: nil)
        #expect(f.store.ranking == before, "importing again adds nothing")
        #expect(f.reopened().store.ranking == before, "the picks are saved")
    }

    /// A Chromium browser's (or Arc's) profile brings the pages visited there with the typed addresses: a page only
    /// clicked comes over without a typed count, a page both typed and visited keeps its typed count, and a second
    /// import changes nothing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1761"))
    func chromiumOnWindowsBringsTheVisitedPages() throws {
        let root = Self.typedFixtures
        let source = WindowsImportSource(id: "fixture", name: "Chromium", kind: .chromium, root: .local, path: ["Chromium"])
        let folders = WindowsImportSource.Folders(local: root, roaming: root)
        let schema = try #require(try JSONSerialization.jsonObject(
            with: Data(contentsOf: root.appendingPathComponent("Chromium/Default/History.rows.json"))) as? [String: Any])["schema"]
        let day: Int64 = 13_437_964_800_000_000
        var asked: [String] = []
        let batches = source.typedHistory(in: folders, sources: [ImportHistorySource(folder: "Default", profile: nil)]) { _, query in
            asked.append(query)
            switch query {
            case ImportedTypedHistory.columnsQuery: return schema as? [[String: Any]] ?? []
            case ImportedTypedHistory.query:
                return [["url": "https://www.youtube.com/", "title": "YouTube", "typed_count": Int64(12), "visit_count": Int64(40), "last_visit_time": day]]
            case ImportedVisitHistory.query:
                return [["url": "https://news.example/story/1761", "title": "The story", "typed_count": Int64(0), "visit_count": Int64(14), "last_visit_time": day],
                        ["url": "https://www.youtube.com/", "title": "YouTube", "typed_count": Int64(12), "visit_count": Int64(40), "last_visit_time": day],
                        ["url": "chrome://settings/", "title": "Settings", "typed_count": Int64(0), "visit_count": Int64(9), "last_visit_time": day]]
            default:
                Issue.record("unexpected query \(query)")
                return []
            }
        }
        #expect(asked.contains(ImportedVisitHistory.query))
        #expect(batches.count == 1 && batches[0].visited.map(\.url).contains("https://news.example/story/1761"))

        let f = StoreFixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        #expect(f.store.adoptTypedHistory(batches) == 2, "the typed homepage and the visited story; chrome: stays behind")
        let story = try #require(f.store.history["https://news.example/story/1761"])
        #expect(story.typedCount == nil && story.visitCount == 14 && story.title == "The story")
        #expect(f.store.history["https://www.youtube.com/"]?.typedCount == 12, "a page typed and visited keeps its typed count")
        #expect(f.store.history["chrome://settings/"] == nil)
        #expect(f.store.adoptTypedHistory(batches) == 0, "reimport is idempotent")
        #expect(f.reopened().store.history[story.url] == story)
    }

    /// Firefox and Zen on Windows bring their visited pages from the default profile's places.sqlite too.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1761"))
    func firefoxOnWindowsBringsTheVisitedPages() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cra-win-visits-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let folders = folders(root)
        let firefox = folders.roaming.appendingPathComponent("Mozilla/Firefox", isDirectory: true)
        let profile = firefox.appendingPathComponent("Profiles/abc.default-release", isDirectory: true)
        try fm.createDirectory(at: profile, withIntermediateDirectories: true)
        try Data("[Profile0]\nIsRelative=1\nPath=Profiles/abc.default-release\nDefault=1\n".utf8).write(to: firefox.appendingPathComponent("profiles.ini"))
        try Data().write(to: profile.appendingPathComponent("places.sqlite"))
        let source = try #require(WindowsImportSource.available(in: folders).first)
        #expect(source.kind == .firefox)

        let sources = [ImportHistorySource(folder: "Default", profile: nil)]
        let batches = source.typedHistory(in: folders, sources: sources) { _, query in
            guard query == ImportedVisitHistory.firefoxQuery else { return [] }
            return [["url": "https://news.example/story/1761", "title": "The story", "visit_count": Int64(7),
                     "last_visit_date": Int64(1_793_491_200_000_000), "typed_count": Int64(0)]]
        }
        #expect(batches.count == 1 && batches[0].rows.isEmpty, "nothing typed, the visits still come")
        let f = StoreFixture()
        defer { try? fm.removeItem(at: f.directory) }
        #expect(f.store.adoptTypedHistory(batches) == 1)
        let story = try #require(f.store.history["https://news.example/story/1761"])
        #expect(story.typedCount == nil && story.visitCount == 7)
        #expect(story.lastVisit == Date(timeIntervalSince1970: 1_793_491_200))
    }
}
