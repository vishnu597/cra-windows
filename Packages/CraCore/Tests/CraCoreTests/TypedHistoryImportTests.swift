import CraCore
import Foundation
import Testing

/// The import's read/adopt seam, shared by Windows and the Mac, on synthetic Chromium files.
@MainActor
struct TypedHistoryImportTests {
    private static var fixtures: URL {
        Bundle.module.resourceURL!.appendingPathComponent("Fixtures/TypedHistory", isDirectory: true)
    }

    /// SQLiteSnapshot's captured rows from the fixture's History. The Mac harness also reads the
    /// database itself; this reader lets the same source mapping and persistence run on every OS.
    private func sqlite(_ file: URL, _ query: String) -> [[String: Any]] {
        guard let data = try? Data(contentsOf: file.appendingPathExtension("rows.json")),
              let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let key = query == ImportedTypedHistory.columnsQuery ? "schema" : query == ImportedVisitHistory.query ? "visited" : "rows"
        return result[key] as? [[String: Any]] ?? []
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/809"))
    func selectedWindowsSourceReachesItsDestinationAndSurvivesReload() throws {
        let root = Self.fixtures
        let folders = WindowsImportSource.Folders(local: root, roaming: root)
        let source = WindowsImportSource(id: "fixture", name: "Chromium", kind: .chromium, root: .local, path: ["Chromium"])
        var plan = try source.plan(in: folders)
        // Arc assigns imported spaces to named profiles; Chromium assigns them to Default.
        plan.spaces[1].profile = ImportedProfile(folder: "Profile 1", name: "Client")
        let f = StoreFixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let result = f.store.apply(plan.selecting(spaces: [1], favorites: false), includeArchive: false, includeSettings: false, favicons: nil)
        let client = try #require(f.store.profiles.first { $0.name == "Client" }?.id)
        #expect(result.historySources == [ImportHistorySource(folder: "Profile 1", profile: client)])
        let batches = ImportedTypedHistory.read(userData: try #require(source.userData(in: folders)), sources: result.historySources, sqlite: sqlite)
        #expect(f.store.adoptTypedHistory(batches) == 2)
        let home = try #require(f.store.history["https://www.youtube.com/"])
        #expect(home.typedCount == 12 && home.visitCount == 40 && home.title == "YouTube")
        #expect(home.lastVisit == Date(timeIntervalSince1970: 1_793_491_200))
        #expect(home.profiles == [client.uuidString])
        #expect(CommandBarProfileScope.suggests(home, on: client) && !CommandBarProfileScope.suggests(home, on: nil))
        #expect(Set(f.store.history.keys) == ["https://www.youtube.com/", "https://www.youtube.com/watch?v=alpha809"],
                "hidden, untyped, non-web and unselected-profile rows never enter history")
        let pages = f.store.history.values.compactMap { e in e.typedCount.flatMap { TypedCompletion.Page(url: e.url, typedCount: $0) } }
        #expect(TypedCompletion.lead(for: "youtube", pages: pages)?.completion == "youtube.com")
        #expect(f.store.adoptTypedHistory(batches) == 0, "reimport is idempotent")

        // Read the disk before saveAll/reopened could hide a missing immediate adoption save.
        let saved = JSONStore<[HistoryEntry]>("history.json", in: f.directory).load(or: { [] })
        #expect(saved.first { $0.url == home.url } == home)
        let reopened = StoreFixture(directory: f.directory, clock: f.clock)
        #expect(reopened.store.history[home.url] == home)

        var current = home
        current.title = "My current title"
        current.typedCount = 30
        current.visitCount = 70
        current.lastVisit = home.lastVisit.addingTimeInterval(100)
        f.store.adoptHistory([current])
        #expect(f.store.adoptTypedHistory(batches) == 0)
        #expect(f.store.history[home.url] == current, "a later Cra title and larger counts survive reimport")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/809"))
    func flatOperaUsesTheDiscoveredDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-opera-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.copyItem(at: Self.fixtures.appendingPathComponent("Chromium/Profile 1"), to: root)
        let discovered = ChromiumImporter.profiles(userData: root)
        #expect(discovered.map(\.id) == ["Default"] && discovered.first?.dir == root)
        let batches = ImportedTypedHistory.read(userData: root, sources: [ImportHistorySource(folder: "Default", profile: nil)], sqlite: sqlite)
        let f = StoreFixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        #expect(f.store.adoptTypedHistory(batches) == 2)
        #expect(f.store.history["https://www.youtube.com/"]?.profiles == ["default"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/809"))
    func untrustedFoldersAndUndiscoveredProfilesReadNothing() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-history-guard-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let userData = root.appendingPathComponent("User Data", isDirectory: true)
        try FileManager.default.createDirectory(at: userData, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Self.fixtures.appendingPathComponent("Chromium/Profile 1"), to: root.appendingPathComponent("Outside"))
        let invalid = ["", ".", "..", "../Outside", "..\\Outside", "Profile 1/other", "Profile 1\\other", "C:\\outside", "Profile 1.", "Profile 1 "]
        let cache = Dictionary(uniqueKeysWithValues: invalid.map { ($0, ["name": "Untrusted"]) })
        try JSONSerialization.data(withJSONObject: ["profile": ["info_cache": cache]]).write(to: userData.appendingPathComponent("Local State"))
        #expect(ChromiumImporter.profiles(userData: userData).isEmpty)
        let sources = (invalid + ["Profile 404"]).map { ImportHistorySource(folder: $0, profile: nil) }
        let batches = ImportedTypedHistory.read(userData: userData, sources: sources) { _, _ in
            Issue.record("an untrusted or undiscovered profile must never open a History")
            return []
        }
        #expect(batches.isEmpty)
    }

    #if !os(Windows)
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/809"))
    func discoveredLinksCannotReadOutsideTheBrowser() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-history-links-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let userData = root.appendingPathComponent("User Data", isDirectory: true)
        let outside = root.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: userData, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Self.fixtures.appendingPathComponent("Chromium/Profile 1"), to: outside)
        let profile = userData.appendingPathComponent("Default", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: profile, withDestinationURL: outside)
        let source = [ImportHistorySource(folder: "Default", profile: nil)]
        #expect(ImportedTypedHistory.read(userData: userData, sources: source) { _, _ in
            Issue.record("a profile link must not read outside User Data")
            return []
        }.isEmpty)
        try FileManager.default.removeItem(at: profile)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: profile.appendingPathComponent("History"), withDestinationURL: outside.appendingPathComponent("History"))
        #expect(ImportedTypedHistory.read(userData: userData, sources: source) { _, _ in
            Issue.record("a History link must not read an arbitrary file")
            return []
        }.isEmpty)
    }
    #endif

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/809"))
    func missingSchemaAndMalformedRowsAreIgnored() {
        #expect(ImportedTypedHistory.rows { _ in [] }.isEmpty)
        #expect(ImportedTypedHistory.rows { query in
            if query == ImportedTypedHistory.columnsQuery { return [["name": "url"], ["name": "typed_count"]] }
            Issue.record("an incomplete urls schema must not be queried")
            return []
        }.isEmpty)
        let columns = ["url", "title", "typed_count", "visit_count", "last_visit_time", "hidden"].map { ["name": $0] }
        let decoded = ImportedTypedHistory.rows { query in
            query == ImportedTypedHistory.columnsQuery ? columns : [["url": "https://missing-count.example/"], ["typed_count": Int64(5)],
                ["url": "https://minimal.example/", "typed_count": Int64(2)]]
        }
        #expect(decoded == [ImportedTypedHistory.Row(url: "https://minimal.example/", title: "", typedCount: 2, visitCount: 0,
                                                     lastVisit: ImportedTypedHistory.chromiumDate(0))])
    }
}
