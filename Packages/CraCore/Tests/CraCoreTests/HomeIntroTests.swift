#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import CraCore
import Foundation
import Testing

/// The home page coming in, and its cards dragged into order.
struct HomeIntroTests {
    @Test func theMarkFansInFromItsTopSegmentAndRestsAsDrawn() {
        let start = (0..<4).map { HomeIntro.segment($0, at: 0) }
        #expect(start.allSatisfy { $0.opacity == 0 })
        // The top one starts furthest round, all of them clockwise of their place.
        #expect(start.map(\.angle) == start.map(\.angle).sorted())
        #expect(abs(start[0].angle - 1.4) < 1e-9)
        #expect(abs(start[3].angle - 2.75) < 1e-9)
        // The first has landed further than the last while they are on their way.
        #expect(HomeIntro.segment(0, at: 0.2).angle < HomeIntro.segment(3, at: 0.2).angle)
        let end = HomeIntro.duration(sites: 0, extras: 0)
        for i in 0..<4 {
            let p = HomeIntro.segment(i, at: end)
            #expect(abs(p.angle) < 0.01)
            #expect(p.opacity == 1)
        }
    }

    @Test func theCardsLandOneAfterAnotherAndTheExtrasFollow() {
        let t = RiseLayout.sitesDelay + 0.1
        #expect(HomeIntro.site(0, at: RiseLayout.sitesDelay).opacity == 0)
        #expect(HomeIntro.site(0, at: 0) == HomeIntro.Pose(opacity: 0, scale: 0.86, dy: 12))
        #expect(HomeIntro.site(0, at: t).opacity > HomeIntro.site(1, at: t).opacity)
        #expect(HomeIntro.site(7, at: RiseLayout.sitesDelay + 7 * HomeMotion.stagger).opacity == 0)
        // The bouncy spring goes a little past its place on the way.
        #expect((0..<60).contains { HomeIntro.site(0, at: t + Double($0) / 100).scale > 1.005 })
        #expect(HomeIntro.extra(0, sites: 8, at: 0) == HomeIntro.Pose(opacity: 0, dy: 8))
        #expect(HomeIntro.extra(0, sites: 0, at: 0.6).opacity > HomeIntro.extra(0, sites: 8, at: 0.6).opacity)
        let end = HomeIntro.duration(sites: 8, extras: 3)
        #expect(end < HomeLight.seconds)
        #expect(abs(HomeIntro.site(7, at: end).dy) < 0.05)
        #expect(abs(HomeIntro.extra(2, sites: 8, at: end).dy) < 0.05)
        #expect(HomeIntro.extra(2, sites: 8, at: end).opacity > 0.99)
    }

    private let slots = (0..<4).map { CGRect(x: 100 + $0 * 92, y: 400, width: 84, height: 86) }

    @Test func aPressThatHardlyMovesIsAClick() throws {
        var d = try #require(HomeSiteDrag(index: 1, slots: slots))
        let moved = d.move(dx: 3, dy: 2)
        #expect(!moved)
        #expect(!d.isDragging)
        #expect(d.offset == .zero)
        #expect(d.dropped(["a", "b", "c", "d"]) == nil)
        #expect(HomeSiteDrag(index: 4, slots: slots) == nil)
    }

    @Test func aDraggedCardOpensTheSlotItWouldLandIn() throws {
        var d = try #require(HomeSiteDrag(index: 0, slots: slots))
        let nudged = d.move(dx: 20, dy: 0)
        #expect(!nudged)
        #expect(d.isDragging)
        #expect(d.dropped(["a", "b", "c", "d"]) == nil)
        let made = d.move(dx: 190, dy: -30)
        #expect(made)
        #expect(d.landing == 2)
        #expect(d.offset == CGSize(width: 190, height: -30))
        #expect((0..<4).map { d.slot(of: $0) } == [2, 0, 1, 3])
        #expect(d.dropped(["a", "b", "c", "d"]) == ["b", "c", "a", "d"])
        // Back over its own slot nothing changes.
        let back = d.move(dx: 0, dy: 0)
        #expect(back)
        #expect(d.isDragging)
        #expect(d.dropped(["a", "b", "c", "d"]) == nil)
    }
}
