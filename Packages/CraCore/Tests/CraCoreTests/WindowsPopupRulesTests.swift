import Foundation
import Testing
@testable import CraCore

/// Windows keeps only EasyList's `$popup` rules and asks them before a page's new tab opens (sync #48).
@Suite struct WindowsPopupRulesTests {
    private static let list = """
    ! EasyList's forms
    ||popads.example^$popup
    /redirect-ad/*$popup,domain=streams.example
    @@||popads.example/allowed^$popup
    ||ads.example^
    ##.ad-banner
    """

    @Test func onlyThePopupRulesAreKept() throws {
        let rules = try #require(WindowsPopupRules.rules(inList: Self.list, address: "https://easylist.example/list.txt"))
        #expect(rules == ["||popads.example^$popup", "/redirect-ad/*$popup,domain=streams.example", "@@||popads.example/allowed^$popup"])
    }

    @Test func aPageInTheListsPlaceKeepsTheOldCopy() {
        #expect(WindowsPopupRules.rules(inList: "<html><body>Sign in to this network</body></html>", address: "") == nil)
        #expect(WindowsPopupRules.rules(inList: "", address: "") == nil)
    }

    @Test func aKeptCopyStopsAdTabsAndNothingElse() throws {
        let rules = try #require(WindowsPopupRules.rules(inList: Self.list, address: ""))
        // A copy with Windows' line ends reads the same.
        let filters = WindowsPopupRules.filters(kept: rules.joined(separator: "\r\n") + "\r\n")
        let page = "https://streams.example/watch"
        #expect(WindowsPopupRules.stops(url: "https://www.popads.example/x", opener: page, filters: filters))
        #expect(WindowsPopupRules.stops(url: "https://cdn.example/redirect-ad/1", opener: page, filters: filters))
        #expect(!WindowsPopupRules.stops(url: "https://popads.example/allowed", opener: page, filters: filters))
        #expect(!WindowsPopupRules.stops(url: "https://accounts.example/signin", opener: page, filters: filters))
        // A plain blocking rule is for a page's requests, not its tabs.
        #expect(!WindowsPopupRules.stops(url: "https://ads.example/", opener: page, filters: filters))
    }

    @Test func extensionsAndCrasOwnPagesOpenWhatWasPicked() {
        let filters = WindowsPopupRules.filters(kept: "||popads.example^$popup")
        for opener in ["chrome-extension://abc/popup.html", "chrome://extensions", "cra://home"] {
            #expect(!WindowsPopupRules.stops(url: "https://popads.example/", opener: opener, filters: filters))
        }
        #expect(!WindowsPopupRules.stops(url: "https://popads.example/", opener: "https://a.example", filters: PopupFilters()))
    }
}
