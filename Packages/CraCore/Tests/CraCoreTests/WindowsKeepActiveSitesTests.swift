import CraCore
import Foundation
import Testing

/// Windows' tab sleeping pass (BrowserWindow.sleepIdleTabs) marks each page from Settings ▸ Tabs ▸
/// Always Keep Sites Active (#458), and the sheet adds what is typed into it.
struct WindowsKeepActiveSitesTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/458"))
    func aTypedSiteKeepsItsPagesAwakeOnTheTimer() {
        var settings = AppSettings()
        let added = settings.addKeepActiveSite("https://mail.example.com/inbox")
        #expect(added?.host == "mail.example.com")
        let again = settings.addKeepActiveSite("mail.example.com")
        #expect(again == nil, "the same site isn't listed twice")
        let junk = settings.addKeepActiveSite("not an address")
        #expect(junk == nil)

        let urls = ["https://mail.example.com/u/0", "https://news.test/"]
        let pages = urls.map { TabSleepPolicy.Page(id: UUID(), hiddenAt: now.addingTimeInterval(-9 * 3600),
                                                   keptActive: settings.keepsActive(url: $0)) }
        #expect(pages.map(\.keptActive) == [true, false])
        #expect(TabSleepPolicy.timer(.fifteenMinutes).candidates(pages, visible: [], now: now) == [pages[1].id])
    }

    /// Windows' sheet edits Dark websites' sites kept light (#1452) too: a typed site joins that list once, and
    /// pages on it get the stylesheet that keeps them light while Dark websites is on.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1452"))
    func aTypedSiteIsKeptLight() throws {
        var settings = AppSettings()
        settings.darkenWebsites = true
        settings.lightWebsiteList = try #require(KeepActiveSite.adding("https://www.example.com/news", to: settings.lightWebsiteList))
        #expect(settings.lightWebsiteList.map(\.host) == ["www.example.com"])
        #expect(KeepActiveSite.adding("www.example.com", to: settings.lightWebsiteList) == nil, "the same site isn't listed twice")
        #expect(KeepActiveSite.adding("not an address", to: settings.lightWebsiteList) == nil)
        #expect(settings.keptLightCSS(url: "https://www.example.com/a") == KeptLightPage.css)
        #expect(settings.keptLightCSS(url: "https://other.test/") == "")
        #expect(settings.keepActiveSites.isEmpty, "the keep-active list is another")
    }
}
