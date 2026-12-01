import CraCore
import Foundation
import Testing

struct ReloadControlTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/853"))
    func windowsSiteDataRequestsSerializeTheSharedPlanAndReloadMode() throws {
        let address = "https://Example.COM:8443/a?query=1"
        let request = try #require(SiteDataClearing.request(.siteData, url: address))
        #expect(request.method == "Storage.clearDataForOrigin")
        let params = try JSONSerialization.jsonObject(with: Data(request.params.utf8)) as? [String: String]
        #expect(params == ["origin": "https://example.com:8443", "storageTypes": "all"])
        #expect(request.reload == .ignoringCache)
        let cookies = try #require(SiteDataClearing.request(.cookies, url: address))
        #expect(cookies.reload == .normal)
        #expect(cookies.params == SiteDataClearing.request(url: address, cookies: true)?.params)
        #expect(SiteDataClearing.request(.siteData, url: "about:blank") == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func theWindowsReloadMenuRowsAreRegisteredCommands() {
        let commands = Dictionary(uniqueKeysWithValues: KeyBindingDefaults.windows.map { ($0.id, $0) })
        for id in ReloadMenuRows.shown(developerMode: true).joined() {
            #expect(commands[id] != nil, "the reload menu must not show an unimplemented command: \(id)")
        }
        #expect(commands["clearSiteData"]?.shortcuts == [])
        #expect(commands["clearSiteData"]?.name == "Clear Site Data and Refresh")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func anIdleButtonUsesTheSitesChoiceButALoadingButtonStops() {
        for ignoresCache in [false, true] {
            let idle = ReloadControl(isLoading: false, ignoresCache: ignoresCache)
            #expect(idle.buttonAction == .reload(ignoringCache: ignoresCache))
            #expect(idle.name == (ignoresCache ? "Refresh (Ignore Cache)" : "Refresh"))
            let loading = ReloadControl(isLoading: true, ignoresCache: ignoresCache)
            #expect(loading.buttonAction == .stop)
            #expect(loading.name == "Stop")
            #expect(ReloadControl.command(ignoringCache: false, remembered: ignoresCache) == .reload(ignoringCache: ignoresCache))
            #expect(ReloadControl.command(ignoringCache: true, remembered: ignoresCache) == .reload(ignoringCache: true))
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func aMenuStaysWithItsOriginalLivePage() {
        let menu = ReloadMenuContext(target: 1, url: "https://example.com/a", developerMode: true, remembersMode: true)
        // Another pane can take the focus while this menu is open. Its target stays page 1.
        #expect(menu.selection("hardReload", liveTarget: 1, currentURL: "https://example.com/a", isClosed: false)?.target == 1)
        #expect(menu.selection("hardReload", liveTarget: 2, currentURL: "https://example.com/a", isClosed: false) == nil)
        #expect(menu.selection("hardReload", liveTarget: 1, currentURL: "https://example.com/a", isClosed: true) == nil)
        #expect(menu.selection("clearSiteData", liveTarget: 1, currentURL: "https://other.example/", isClosed: false) == nil)
        #expect(menu.selection("hardReload", liveTarget: nil, currentURL: "https://example.com/a", isClosed: false) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func onlyTheDeveloperSelectorRemembersAMode() {
        let url = "https://example.com/a"
        let selector = ReloadMenuContext(target: 1, url: url, developerMode: true, remembersMode: true)
        for action in ReloadMenuRows.shown(developerMode: true).joined() {
            #expect(selector.selection(action, liveTarget: 1, currentURL: url, isClosed: false)?.action == action)
        }
        #expect(selector.selection("reload", liveTarget: 1, currentURL: url, isClosed: false)?.cacheChoice == false)
        #expect(selector.selection("hardReload", liveTarget: 1, currentURL: url, isClosed: false)?.cacheChoice == true)
        #expect(selector.selection("clearCookies", liveTarget: 1, currentURL: url, isClosed: false)?.cacheChoice == nil)
        let ordinary = ReloadMenuContext(target: 1, url: url, developerMode: false, remembersMode: false)
        for action in ReloadMenuRows.shown(developerMode: false).joined() {
            #expect(ordinary.selection(action, liveTarget: 1, currentURL: url, isClosed: false)?.action == action)
        }
        #expect(ordinary.selection("hardReload", liveTarget: 1, currentURL: url, isClosed: false)?.cacheChoice == nil)
        #expect(ordinary.selection("clearSiteData", liveTarget: 1, currentURL: url, isClosed: false) == nil)
        #expect(ordinary.selection("unrelatedCommand", liveTarget: 1, currentURL: url, isClosed: false) == nil)
        #expect(ReloadControl.checked("reload", ignoresCache: false) == true)
        #expect(ReloadControl.checked("reload", ignoresCache: true) == false)
        #expect(ReloadControl.checked("hardReload", ignoresCache: true) == true)
        #expect(ReloadControl.checked("hardReload", ignoresCache: false) == nil)
        #expect(ReloadControl.checked("clearCookies", ignoresCache: true) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func theSecondArrowheadKeepsItsPlaceAtBothScalesAndCanvasDirections() {
        let size = CGSize(width: 20, height: 20)
        let head = IgnoreCacheReloadGlyph.extraHead(size: size)
        #expect(head.count == 3)
        #expect(abs(head[1].x - 9.6) < 0.001 && abs(head[1].y - 14.6) < 0.001)
        #expect(head[0].x == head[2].x && head[0].y > head[1].y && head[2].y < head[1].y)
        let flipped = IgnoreCacheReloadGlyph.extraHead(size: size, flipped: true)
        let doubled = IgnoreCacheReloadGlyph.extraHead(size: CGSize(width: 40, height: 40))
        for i in head.indices {
            #expect(flipped[i].x == head[i].x && flipped[i].y == size.height - head[i].y)
            #expect(doubled[i].x == head[i].x * 2 && doubled[i].y == head[i].y * 2)
        }
        #expect(abs(IgnoreCacheReloadGlyph.strokeWidth(width: 20) - 1.7) < 0.001)
    }
}
