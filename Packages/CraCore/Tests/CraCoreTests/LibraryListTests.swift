import CraCore
import Foundation
import Testing

/// The Library's lists (LibraryView on the Mac, Windows' Library column): search, newest first,
/// a header per day.
struct LibraryListTests {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    static let locale = Locale(identifier: "en_US")
    /// 7 Nov 2026, 15:00 UTC.
    static let now = Date(timeIntervalSince1970: 1_794_063_600)
    static let hour: TimeInterval = 3600

    static func archived(_ url: String, title: String, hoursAgo: Double) -> ArchivedItem {
        ArchivedItem(archivedAt: now.addingTimeInterval(-hoursAgo * hour), reason: .manual, sourceSpaceID: nil, wasPinned: false,
                     item: .tab(url, title: title, parent: nil))
    }

    static let archive = [
        archived("https://example.com/", title: "Example Domain", hoursAgo: 1),
        archived("https://www.iana.org/help/example-domains", title: "Example Domains", hoursAgo: 2),
        archived("https://permission.site/", title: "permission.site", hoursAgo: 20),
        archived("https://github.com/", title: "GitHub", hoursAgo: 60),
    ]

    @Test func boostsAreListedBySiteAndSearchedByNameOrSite() {
        let boosts = [Boost(host: "youtube.com", name: "Hide Shorts"), Boost(host: "github.com", name: "My Boost"),
                      Boost(host: "example.com", name: "Big Text")]
        #expect(LibraryList.boosts(boosts, matching: "").map(\.host) == ["example.com", "github.com", "youtube.com"])
        #expect(LibraryList.boosts(boosts, matching: " SHORTS ").map(\.host) == ["youtube.com"])
        #expect(LibraryList.boosts(boosts, matching: "github").map(\.name) == ["My Boost"])
        #expect(LibraryList.boosts(boosts, matching: "nothing").isEmpty)
    }

    @Test func archivedTabsGroupByDayNewestFirst() {
        let sections = LibraryList.archive(Self.archive, matching: "", now: Self.now, calendar: Self.calendar, locale: Self.locale)
        #expect(sections.map(\.title) == ["Today", "Yesterday", "Nov 5, 2026"])
        #expect(sections.map { $0.items.map(\.item.displayTitle) } == [["Example Domain", "Example Domains"], ["permission.site"], ["GitHub"]])
    }

    @Test func searchMatchesTitleOrAddressIgnoringCase() {
        let byTitle = LibraryList.archive(Self.archive, matching: "  GITHUB ", now: Self.now, calendar: Self.calendar, locale: Self.locale)
        #expect(byTitle.flatMap(\.items).map(\.item.displayTitle) == ["GitHub"])
        let byURL = LibraryList.archive(Self.archive, matching: "iana.org", now: Self.now, calendar: Self.calendar, locale: Self.locale)
        #expect(byURL.flatMap(\.items).map(\.item.displayTitle) == ["Example Domains"])
        #expect(LibraryList.archive(Self.archive, matching: "nothing", now: Self.now).isEmpty)
    }

    @Test func downloadsListFilesStillOnDiskNewestFirstByName() {
        let entries = [
            DownloadHistory.Entry(path: "C:\\Users\\me\\Downloads\\report.pdf", date: Self.now.addingTimeInterval(-30 * Self.hour)),
            DownloadHistory.Entry(path: "/Users/me/Downloads/gone.zip", date: Self.now.addingTimeInterval(-3 * Self.hour)),
            DownloadHistory.Entry(path: "/Users/me/Downloads/Photo.PNG", date: Self.now.addingTimeInterval(-1 * Self.hour)),
        ]
        let exists: (String) -> Bool = { !$0.hasSuffix("gone.zip") }
        let all = LibraryList.downloads(entries, matching: "", exists: exists, now: Self.now, calendar: Self.calendar, locale: Self.locale)
        #expect(all.map(\.title) == ["Today", "Yesterday"])
        #expect(all.flatMap(\.items).map { LibraryList.fileName($0.path) } == ["Photo.PNG", "report.pdf"])
        let photo = LibraryList.downloads(entries, matching: "photo", exists: exists, now: Self.now, calendar: Self.calendar)
        #expect(photo.flatMap(\.items).map(\.path) == ["/Users/me/Downloads/Photo.PNG"])
        // The search is on the file name, not the folders.
        #expect(LibraryList.downloads(entries, matching: "users", exists: exists, now: Self.now).isEmpty)
    }

    @Test func emptyPagesSayWhyTheyAreEmpty() {
        #expect(LibraryList.empty(.archive, hasAny: false)
            == LibraryList.Empty(symbol: "archivebox", title: "Nothing here yet!", detail: "Tabs you close end up here."))
        #expect(LibraryList.empty(.downloads, hasAny: false).detail == "Come back after you’ve found some cool stuff to save.")
        #expect(LibraryList.empty(.boosts, hasAny: false).title == "Nothing Boosted Yet!")
        #expect(LibraryList.empty(.downloads, hasAny: true) == LibraryList.Empty(symbol: "arrow.down.circle", title: "No matches", detail: nil))
        #expect(LibraryList.empty(.easels, hasAny: false)
            == LibraryList.Empty(symbol: "pencil.and.scribble", title: "Out of ideas!", detail: "Choose File ▸ New Easel to create a new Easel."))
        #expect(LibraryList.empty(.media, hasAny: false).detail == "Screenshots, pictures and videos in the folders you show appear here.")
    }

    @Test func easelsGroupByLastEditAndSearchTheirTitles() {
        let easels: [(id: UUID, title: String, edited: Date)] = [
            (UUID(), "Trip plan", Self.now.addingTimeInterval(-2 * Self.hour)),
            (UUID(), "Sketch", Self.now.addingTimeInterval(-26 * Self.hour)),
        ]
        let all = LibraryList.easels(easels, title: { $0.title }, edited: { $0.edited }, matching: "",
                                     now: Self.now, calendar: Self.calendar, locale: Self.locale)
        #expect(all.map(\.title) == ["Today", "Yesterday"])
        let trip = LibraryList.easels(easels, title: { $0.title }, edited: { $0.edited }, matching: " TRIP",
                                      now: Self.now, calendar: Self.calendar, locale: Self.locale)
        #expect(trip.flatMap(\.items).map { $0.title } == ["Trip plan"])
    }

    @Test func pagesKeepArcsRailOrderAndNames() {
        #expect(LibraryPage.allCases.map(\.title) == ["Media", "Downloads", "Easels", "Spaces", "Boosts", "Archived Tabs"])
        #expect(LibraryPage.allCases.map(\.searchPrompt)
            == ["Search Media…", "Search Downloads…", "Search Easels…", "Search Archive…", "Search Boosts…", "Search Archive…"])
        #expect(LibraryPage.downloads.selectedSymbol == "arrow.down.circle.fill")
        #expect(LibraryPage.media.selectedSymbol == "photo.fill.on.rectangle.fill")
        #expect(LibraryPage.easels.selectedSymbol == "pencil.and.scribble")
    }
}
