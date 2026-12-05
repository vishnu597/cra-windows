import CraCore
import Foundation
import Testing

@MainActor
struct BookmarksFileImportTests {
    private static var fixtures: URL { ImportTests.fixtures.appendingPathComponent("BookmarksFile", isDirectory: true) }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/928"))
    func exportedBookmarksKeepTheirOrderFoldersAndSkippedAddresses() throws {
        let selection = try BookmarksFileImport.readSelection(Self.fixtures.appendingPathComponent("bookmarks_11_28_26.html"))
        let plan = try #require(selection)
        #expect(plan.source == "Bookmarks File" && plan.spaces.count == 1)
        let space = try #require(plan.spaces.first)
        #expect(space.title == "Bookmarks" && space.emoji == "🔖")
        #expect(space.pinned.map(\.pageTitle) == ["News & Views", "Work", "Read later", "Mobile bookmarks"])
        #expect(space.pinned.compactMap(\.url) == ["https://example.com/news", "https://example.com/later"])
        #expect(space.pinned[1].isFolder && space.pinned[1].children.compactMap(\.url) == ["https://example.com/tracker"])
        #expect(space.pinned[3].isFolder && space.pinned[3].children.compactMap(\.url) == ["https://example.com/phone"])
        #expect(space.skipped.map(\.url) == ["blob:https://example.com/5f1c"])
        #expect(space.favorites.isEmpty && space.today.isEmpty && plan.archive.isEmpty)

        let f = StoreFixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let settings = f.store.settings
        let result = f.store.apply(plan, includeArchive: false, includeSettings: false, favicons: nil)
        #expect(result.spaces == 1 && result.tabs == 4 && result.folders == 2)
        #expect(result.report[.tabs].skipped.map(\.url) == space.skipped.map(\.url))
        let imported = try #require(result.spaceIDs.first.flatMap { f.store.spaces[$0] })
        #expect(f.store.children(of: imported.pinnedContainerID).map(\.title) == ["News & Views", "Work", "Read later", "Mobile bookmarks"])
        #expect(f.store.children(of: imported.todayContainerID).isEmpty)
        #expect(f.store.history.isEmpty && f.store.settings == settings)
        f.store.saveAll()
        let reopened = StoreFixture(directory: f.directory, clock: f.clock)
        #expect(reopened.store.children(of: imported.pinnedContainerID).map(\.title) == ["News & Views", "Work", "Read later", "Mobile bookmarks"])
        #expect(reopened.store.tabs(under: imported.pinnedContainerID).compactMap { $0.tab?.url } ==
                ["https://example.com/news", "https://example.com/tracker", "https://example.com/later", "https://example.com/phone"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/928"))
    func acceptsHTMLAndHTMWithLatin1FallbackAndRejectsMissingOrEmptyFiles() throws {
        let plan = try BookmarksFileImport.read(Self.fixtures.appendingPathComponent("latin1.HTM"))
        #expect(plan.spaces.first?.pinned.first?.pageTitle == "Café & thé")
        #expect(plan.spaces.first?.pinned.first?.url == "https://example.com/cafe?q=a&b=2")
        #expect(throws: BookmarksFileImportError.unsupported) {
            try BookmarksFileImport.read(Self.fixtures.appendingPathComponent("bookmarks.txt"))
        }
        #expect(throws: BookmarksFileImportError.invalid) {
            try BookmarksFileImport.read(Self.fixtures.appendingPathComponent("missing.html"))
        }
        #expect(throws: BookmarksFileImportError.empty) {
            try BookmarksFileImport.read(Self.fixtures.appendingPathComponent("empty.html"))
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/928"))
    func cancelledSelectionHasNoPlanOrSidebarChanges() throws {
        let f = StoreFixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let spaces = f.store.orderedSpaces.map(\.id)
        #expect(try BookmarksFileImport.readSelection(nil) == nil)
        if let plan = try BookmarksFileImport.readSelection(nil) {
            f.store.apply(plan, includeArchive: false, includeSettings: false, favicons: nil)
        }
        #expect(f.store.orderedSpaces.map(\.id) == spaces)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/928"))
    func nestedFoldersEntitiesAndUnsupportedAddressesUseTheSharedParser() throws {
        let plan = try BookmarksFileImport.read(Self.fixtures.appendingPathComponent("nested.html"))
        let space = try #require(plan.spaces.first)
        #expect(space.pinned.map(\.pageTitle) == ["Tools"])
        let tools = try #require(space.pinned.first)
        #expect(tools.children.map(\.pageTitle) == ["Deep"])
        #expect(tools.children[0].children.map(\.pageTitle) == ["<Title> \"quoted\" 'once'", "Local"])
        #expect(tools.children[0].children.compactMap(\.url) == ["https://example.com/nested?a=1&b=2", "file:///synthetic/notes.html"])
        #expect(space.skipped.map(\.url) == ["cra://settings", "blob:https://example.com/unsupported"])
        #expect(throws: BookmarksFileImportError.empty) {
            try BookmarksFileImport.read(Self.fixtures.appendingPathComponent("malformed.html"))
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/928"))
    func manualImportAndOnboardingAlwaysOfferTheFileWithoutAProfile() {
        #expect(WindowsImportChoice.offered([]) == [.bookmarksFile])
        let browsers = Array(WindowsImportSource.all.prefix(2))
        #expect(WindowsImportChoice.offered(browsers) == browsers.map(WindowsImportChoice.browser) + [.bookmarksFile])
        #expect(WindowsImportChoice.bookmarksFile.name == "Bookmarks File")
        #expect(WindowsImportChoice.bookmarksFile.detail(profiles: []) == "Bookmarks exported as an HTML file")
        #expect(WindowsImportChoice.browser(browsers[0]).name == browsers[0].name)
        #expect(WindowsImportChoice.browser(browsers[0]).detail(profiles: []) == browsers[0].detail(profiles: []))
    }
}
