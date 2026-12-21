import CraCore
import Foundation
import Testing

/// Opening a shared boost's link, and Share Boost… (the Mac's BoostInstall, Windows' WindowList.offerBoost).
struct BoostOfferTests {
    static func shorts(_ name: String = "Hide Shorts") -> Boost {
        var b = Boost(host: "youtube.com", name: name)
        b.zapped = ["ytd-reel-shelf-renderer"]
        return b
    }

    static func link(_ boost: Boost) throws -> String { try #require(SharedBoost(boost).installURL) }

    @Test func aLinkAsksBeforeItAddsItsBoost() throws {
        let offer = BoostOffer(link: try Self.link(Self.shorts()), boosts: [], enabled: true)
        #expect(offer.prompt.title == "Add the “Hide Shorts” Boost to youtube.com?")
        #expect(offer.prompt.message == "It changes how youtube.com looks. No code runs.")
        #expect(offer.prompt.actions.map(\.title) == ["Add Boost", "Cancel"])
        #expect(offer.boost?.zapped == ["ytd-reel-shelf-renderer"])
        #expect(offer.boost?.host == "youtube.com")
    }

    @Test func withBoostsOffTheQuestionSaysItTurnsThemOn() throws {
        let offer = BoostOffer(link: try Self.link(Self.shorts()), boosts: [], enabled: false)
        #expect(offer.prompt.message.hasSuffix("Boosts are turned off; adding this turns them on."))
    }

    @Test func theSameNameOnTheSameSiteIsReplaced() throws {
        let mine = Self.shorts()
        let offer = BoostOffer(link: try Self.link(Self.shorts()), boosts: [Self.shorts("Other"), mine], enabled: true)
        #expect(offer.boost?.id == mine.id)
        #expect(offer.prompt.actions.first?.title == "Replace Boost")
        #expect(offer.prompt.message.contains("You already have a Boost by this name for youtube.com"))
    }

    @Test func aBuiltInByThatNameStays() throws {
        let builtIn = try #require(BoostLibrary(saved: [], off: []).boosts.first { BuiltInBoosts.isBuiltIn($0.id) })
        var shared = SharedBoost(name: builtIn.name, host: builtIn.host)
        shared.css = "body { color: red }"
        let offer = BoostOffer(link: try #require(shared.installURL), boosts: [builtIn], enabled: true)
        #expect(offer.boost != nil && offer.boost?.id != builtIn.id)
        #expect(offer.prompt.actions.first?.title == "Add Boost")
    }

    @Test func aBrokenLinkOnlySaysSo() {
        let offer = BoostOffer(link: "cra-boost:abc", boosts: [], enabled: true)
        #expect(offer.boost == nil)
        #expect(offer.prompt.title == "This Boost Link Doesn’t Work")
    }

    /// The Mac's boost-install scenario's link: its CSS has a url().
    @Test func aLinkThatLoadsFromTheWebIsRefused() {
        let link = "cra-boost:LctJCoQwEAXQu_yVDcHQ2wI3XkMUqpNCxUyYAUG8e298-3ejgb4Kgb2AMLKFwhZzAUEu9slJb6KHgskZhD2kWqbGrsoy8Hz_2BzrGWuwVE_XbaWkTFpL213_fs2fB88f"
        let offer = BoostOffer(link: link, boosts: [], enabled: true)
        #expect(offer.boost == nil)
        #expect(offer.prompt.title.hasPrefix("Cra Can’t Add “"))
        #expect(offer.prompt.message.contains("url()"))
        #expect(offer.prompt.actions.count == 1)
    }

    @Test func onlyTheInstallSchemeIsABoostLink() {
        #expect(BoostOffer.isLink("CRA-Boost:abc"))
        #expect(!BoostOffer.isLink("https://crabrowser.app/boost#abc"))
        #expect(!BoostOffer.isLink("cra://open"))
    }

    @Test func sharingLeavesTheJavaScriptBehindAndSaysSo() throws {
        var b = Self.shorts()
        #expect(BoostOffer.share(b).toast == "Copied Boost URL")
        b.js = "alert(1)"
        let shared = BoostOffer.share(b)
        #expect(shared.toast == "Copied Boost URL, Without Its JavaScript")
        #expect(SharedBoost.from(link: try #require(shared.link))?.boost().js.isEmpty == true)
    }

    @Test func aBoostThatChangesNothingHasNoLink() {
        let shared = BoostOffer.share(Boost(host: "example.com", name: "My Boost"))
        #expect(shared.link == nil)
        #expect(shared.toast == "This Boost Doesn’t Change Anything Yet")
    }
}
