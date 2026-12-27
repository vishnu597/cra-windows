import CraCore
import Foundation
import Testing

/// Arc's "Block Cookie Banners": the consent managers' containers are hidden, nothing else.
struct CookieBannersTests {
    @Test(arguments: ["#onetrust-banner-sdk", "#CybotCookiebotDialog", "#didomi-host", ".qc-cmp2-container", "#usercentrics-root"])
    func hidesTheBigConsentManagers(selector: String) {
        #expect(CookieBanners.css.contains(selector))
    }

    @Test func givesClicksBackWithScrolling() {
        // A lock class can take the pointer too (Didomi's popup sets pointer-events: none on the body):
        // with the banner hidden, the page must still take clicks.
        let unlock = CookieBanners.css.components(separatedBy: "body.didomi-popup-open").dropFirst().first ?? ""
        let rule = unlock.prefix { $0 != "}" }
        #expect(rule.contains("overflow: auto !important"))
        #expect(rule.contains("pointer-events: auto !important"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2292"))
    func leavesABannerInsideAModalDialog() {
        // Cookiebot's Overlay layout puts its banner and underlay in a transparent dialog opened with
        // showModal(), and opens it again whenever it closes. Hidden, the banner left that empty dialog
        // over the page, so nothing took a click: the prompt has to stay.
        let hide = CookieBanners.css.prefix { $0 != "{" }
        #expect(hide.hasPrefix(":is(#onetrust-banner-sdk, "))
        #expect(hide.trimmingCharacters(in: .whitespaces).hasSuffix("):not(dialog:modal *)"))
        for s in CookieBanners.selectors { #expect(hide.contains(s)) }
    }

    @Test func hidesOnlyIdsClassesAndAttributes() {
        // No bare element selectors: they would hide parts of every page.
        for s in CookieBanners.selectors {
            #expect(s.hasPrefix("#") || s.hasPrefix(".") || s.hasPrefix("["), "\(s)")
        }
    }

    @Test func pageScriptAdoptsTheStylesheetUnchanged() throws {
        let script = CookieBanners.pageScript
        #expect(script.hasPrefix("(()=>{") && script.hasSuffix("})()"))
        #expect(script.contains("document.adoptedStyleSheets=[...document.adoptedStyleSheets,s]"))
        #expect(!script.contains("window."))
        // The stylesheet travels as a JSON string literal: read back, it is the CSS itself.
        let start = try #require(script.range(of: "s.replaceSync(")).upperBound
        let end = try #require(script.range(of: "[0]);", range: start..<script.endIndex)).lowerBound
        let decoded = try JSONSerialization.jsonObject(with: Data(script[start..<end].utf8)) as? [String]
        #expect(decoded == [CookieBanners.css])
    }
}
