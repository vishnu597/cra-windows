import Foundation
import Testing
@testable import CraCore

@Suite struct SiteControlCenterHeadersTests {
    /// Settings' header shows "More", which opens the site's settings; Extensions' shows "Manage".
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1815"))
    func theSettingsHeaderOffersMoreForTheSite() {
        #expect(SiteControlCenterHeaders.hoverText(.settings) == "More")
        #expect(SiteControlCenterHeaders.destination(.settings, pageURL: "https://example.com/a?b")
            == SiteSettingsPage.url(for: "https://example.com/a?b"))
        #expect(SiteControlCenterHeaders.destination(.settings, pageURL: "about:blank") == nil)
        #expect(SiteControlCenterHeaders.hoverText(.extensions) == "Manage")
        #expect(SiteControlCenterHeaders.destination(.extensions, pageURL: "https://example.com") == SiteControlCenter.manageExtensionsURL)
    }

    /// The word fades over Arc's 0.1 s instead of popping.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1815"))
    func theWordFadesOverATenthOfASecond() {
        #expect(SiteControlCenterHeaders.fadeDuration == 0.1)
    }
}
