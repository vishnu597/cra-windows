import Foundation
import Testing
@testable import CraCore

/// The Mac's BoostStore rules, kept where Windows' store reaches them too.
@Suite struct BoostLibraryTests {
    @Test func previewingADisabledBoostUsesSiteZoomAndNeverRunsItsCode() throws {
        let url = "https://example.com/article"
        var disabled = Boost(host: "example.com", name: "Preview")
        disabled.textScale = 1.5
        disabled.css = "main { color: teal }"
        disabled.js = "document.title = 'private'"
        disabled.enabled = false
        let library = library([disabled])
        #expect(library.pageStyle(for: url, zoomsSite: true) == nil)
        let style = try #require(library.pageStyle(for: url, previewing: disabled.id, zoomsSite: true))
        #expect(style.css.contains("teal"))
        #expect(!style.css.contains("zoom:"))
        #expect(style.js.isEmpty)
        #expect(library.siteSize(for: url, previewing: disabled.id) == 1.5)
        #expect(library.siteSize(for: url, previewing: nil) == nil)
        #expect(library.boost(disabled.id)?.enabled == false)
        var zooms = BoostZooms()
        let change = zooms.change(to: 1.5, host: "example.com", profile: "Work", level: 0)
        let given = try #require(change)
        let reset = zooms.change(to: nil, host: "example.com", profile: "Work", level: given + 0.5)
        #expect(reset == nil)
    }

    @Test func freshBoostMenuTracksChanges() throws {
        var library = library()
        let made = library.newBoost(for: "https://example.com")
        var boost = try #require(made)
        #expect(!library.menu(for: boost).rename && !library.menu(for: boost).delete)
        boost.brightness = 66
        #expect(library.menu(for: boost).reset && library.menu(for: boost).rename)
    }

    private func library(_ saved: [Boost] = []) -> BoostLibrary { BoostLibrary(saved: saved, off: []) }

    /// New Boost adds "My Boost", then "My Boost 2" as the one on, turning the site's other Boost off (#1857).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1857"))
    func newBoostIsTheSitesOneOn() throws {
        var lib = library()
        let made = lib.newBoost(for: "https://www.example.com/a")
        let first = try #require(made)
        #expect(first.name == "My Boost" && first.host == "example.com")
        var touched = first
        touched.css = "body { color: red }"
        _ = lib.update(touched)
        _ = lib.editorClosed(first.id)
        let madeAgain = lib.newBoost(for: "https://example.com")
        let second = try #require(madeAgain)
        #expect(second.name == "My Boost 2")
        #expect(lib.boost(second.id)?.enabled == true && lib.boost(first.id)?.enabled == false)
    }

    /// A New Boost closed untouched goes, and the Boost it turned off comes back on.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1857"))
    func anUntouchedNewBoostGoesAgain() throws {
        var mine = Boost(host: "example.com")
        mine.css = "p {}"
        var lib = library([mine])
        let made = lib.newBoost(for: "https://example.com")
        let fresh = try #require(made)
        #expect(lib.boost(mine.id)?.enabled == false)
        let closed = lib.editorClosed(fresh.id)
        #expect(closed == "example.com")
        #expect(lib.boost(fresh.id) == nil && lib.boost(mine.id)?.enabled == true)
    }

    /// Turning one on turns the site's others off; Cra's built-in keeps its switch and is never saved whole.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1857"))
    func oneOnAtATimeBuiltInsKept() {
        var a = Boost(host: "chromewebstore.google.com", name: "A")
        a.enabled = false
        var lib = library([a])
        let host = lib.setEnabled(a.id, true)
        #expect(host == "chromewebstore.google.com")
        #expect(lib.boost(BuiltInBoosts.webStore.id)?.enabled == true)
        #expect(lib.saved.map(\.id) == [a.id])
        _ = lib.setEnabled(BuiltInBoosts.webStore.id, false)
        #expect(lib.builtInsOff == [BuiltInBoosts.webStore.id])
        let deleted = lib.delete(BuiltInBoosts.webStore.id)
        #expect(deleted == nil)
    }

    /// A page gets the enabled boosts' stylesheets with their filters (no engine tint) and scripts; nothing off-site.
    @Test func pageStyleCarriesFiltersAndScripts() throws {
        var b = Boost(host: "example.com")
        b.hue = 0.5
        b.strength = 1
        b.js = "console.log(1)"
        let lib = library([b])
        let style = try #require(lib.pageStyle(for: "https://sub.example.com/x"))
        #expect(style.css == b.stylesheet(engineTints: false) && style.js == "console.log(1)")
        #expect(lib.pageStyle(for: "https://other.org")?.css == nil)
        #expect(!BoostLibrary.canBoost("chrome://settings") && BoostLibrary.canBoost("https://a.b"))
    }

    /// The page script adopts the sheet once per document and only probes for a Canvas background when the sheet
    /// filters (#846); an emptied boost clears what it set, a Canvas included (#1741).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1741"))
    func thePageScriptAdoptsAndClears() {
        let s = BoostPageScript.script(css: "html { filter: invert(1) }")
        #expect(s.contains("__craBoost") && s.contains("adoptedStyleSheets") && s.contains(BoostPageScript.canvasCSS))
        #expect(s.contains("w.__craBoostWant=/filter\\\\s*:/.test(css)") || s.contains("/filter\\s*:/"))
        let off = BoostPageScript.script(css: "")
        #expect(off.hasPrefix("(()=>{const [css,canvas]=[\"\","))
    }
}

@Suite struct SiteControlCenterBoostRowsTests {
    /// The site's Boosts add a section of switch rows, as the Mac lays them: 27 + 33 a row + 10 between, then 15.
    @Test func boostRowsAddTheirSection() {
        typealias M = SiteControlCenter.Metrics
        #expect(M.height(extensions: 3, boostRows: 0, settingRows: 3) == M.height(extensions: 3, settingRows: 3))
        #expect(M.height(extensions: 3, boostRows: 2, settingRows: 3) == M.height(extensions: 3, settingRows: 3) + 27 + 66 + 10 + 15)
    }
}
