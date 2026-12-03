import CraCore
import Testing

/// Resting on the favicon of a pinned tab away from its page shows where a click takes it.
struct PinnedIconHoverTests {
    /// "Back to Pinned URL" stands in for the line under the title, "Separate From Pinned Tab"
    /// with ⌘ or Ctrl, and the row's own line comes back off the icon (#139).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/139"))
    func theIconSaysWhereItGoes() {
        #expect(PinnedIconHover.subtitle(overIcon: true, separating: false, resting: nil) == "Back to Pinned URL")
        #expect(PinnedIconHover.subtitle(overIcon: true, separating: true, resting: nil) == "Separate From Pinned Tab")
        #expect(PinnedIconHover.subtitle(overIcon: true, separating: false, resting: "localhost:3000") == "Back to Pinned URL")
        #expect(PinnedIconHover.subtitle(overIcon: false, separating: true, resting: "localhost:3000") == "localhost:3000")
        #expect(PinnedIconHover.subtitle(overIcon: false, separating: false, resting: nil) == nil)
    }

    /// The pinned page's icon shows on the icon; separating keeps the page's own.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/139"))
    func theIconShowsThePinnedPage() {
        let own = "news.example.com#tab-x"
        #expect(PinnedIconHover.iconKey(overIcon: true, separating: false, own: own, customIconKey: nil,
                                        savedURL: "https://Mail.Example.com/inbox") == "mail.example.com")
        #expect(PinnedIconHover.iconKey(overIcon: true, separating: false, own: own, customIconKey: "custom-emoji-1",
                                        savedURL: "https://mail.example.com") == "custom-emoji-1")
        #expect(PinnedIconHover.iconKey(overIcon: true, separating: true, own: own, customIconKey: nil,
                                        savedURL: "https://mail.example.com") == own)
        #expect(PinnedIconHover.iconKey(overIcon: false, separating: false, own: own, customIconKey: nil,
                                        savedURL: "https://mail.example.com") == own)
    }

    /// The title slides only when a line appears or goes (#189); a developer-mode row already has
    /// one, so only its words change.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/189"))
    func theTitleSlidesWhenALineComesOrGoes() {
        #expect(PinnedIconHover.slides(from: nil, to: "Back to Pinned URL"))
        #expect(PinnedIconHover.slides(from: "Back to Pinned URL", to: nil))
        #expect(!PinnedIconHover.slides(from: "localhost:3000", to: "Back to Pinned URL"))
        #expect(!PinnedIconHover.slides(from: "Back to Pinned URL", to: "Separate From Pinned Tab"))
        #expect(!PinnedIconHover.slides(from: nil, to: nil))
    }

    /// The slide takes 0.1 s and eases out: past halfway by a third of the time, done at the end.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/189"), .bug("https://github.com/VictorKildahl/cra/issues/944"))
    func theSlideEasesOut() {
        #expect(PinnedIconHover.duration == 0.1)
        #expect(PinnedIconHover.progress(elapsed: 0) == 0)
        #expect(PinnedIconHover.progress(elapsed: -1) == 0)
        #expect(PinnedIconHover.progress(elapsed: 0.1) == 1)
        #expect(PinnedIconHover.progress(elapsed: 1) == 1)
        let third = PinnedIconHover.progress(elapsed: 0.1 / 3)
        #expect(third > 0.45 && third < 0.6)
        var last = 0.0
        for step in 1...16 {
            let p = PinnedIconHover.progress(elapsed: Double(step) * 0.01)
            #expect(p >= last)
            last = p
        }
    }

    /// The slash shows away from home, not on the icon, and not on a hovered row that isn't open.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/139"))
    func theSlashHidesOnTheIcon() {
        #expect(PinnedIconHover.showsSlash(navigatedAway: true, overIcon: false, rowHovered: false, highlighted: false))
        #expect(PinnedIconHover.showsSlash(navigatedAway: true, overIcon: false, rowHovered: true, highlighted: true))
        #expect(!PinnedIconHover.showsSlash(navigatedAway: true, overIcon: true, rowHovered: true, highlighted: true))
        #expect(!PinnedIconHover.showsSlash(navigatedAway: true, overIcon: false, rowHovered: true, highlighted: false))
        #expect(!PinnedIconHover.showsSlash(navigatedAway: false, overIcon: false, rowHovered: false, highlighted: false))
    }
}
