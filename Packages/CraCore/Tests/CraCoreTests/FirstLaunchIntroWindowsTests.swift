#if canImport(CoreGraphics)
import CoreGraphics
#endif
import CraCore
import Foundation
import Testing

/// The first launch's intro on Windows' onboarding card (GitHub #1877).
struct FirstLaunchIntroWindowsTests {
    typealias Intro = FirstLaunchIntro
    private static let card = Intro.Place.windowsCard

    /// Whether a circle of `radius` round `p` is on the 600 × 470 card.
    private static func onCard(_ p: CGPoint, radius: Double) -> Bool {
        let x = Double(p.x), y = Double(p.y)
        guard x - radius >= 0, y - radius >= 0 else { return false }
        return x + radius <= 600 && y + radius <= 470
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1877"))
    func theMacsPlaceIsTheDefault() {
        for t in [1.0, 2.9, 4.2] { #expect(Intro.frame(at: t) == Intro.frame(at: t, in: .mac)) }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1877"))
    func theShowStaysOnTheCard() {
        for t in stride(from: 0.0, to: Intro.length, by: 0.05) {
            let f = Intro.frame(at: t, in: Self.card)
            for d in f.dots {
                let radius: Double = max(d.size / 2, d.ripple)
                #expect(Self.onCard(d.center, radius: radius))
            }
            for s in f.mark?.strokes ?? [] {
                let radius: Double = s.outline / 2
                for p in s.points { #expect(Self.onCard(p, radius: radius)) }
            }
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1877"))
    func thePictureTakesOverFromTheStrokesInPlaceAndLandsOnTheCover() throws {
        #expect(Intro.picture(at: Intro.Beat.curl.upperBound - 0.01, in: Self.card) == nil)
        #expect(try #require(Intro.picture(at: Intro.Beat.curl.upperBound, in: Self.card)).opacity == 0)
        // Where the strokes are: their circle round its middle, at its size, turned as they are.
        for t in [3.35, 3.6, 4.2] {
            let p = try #require(Intro.picture(at: t, in: Self.card))
            let mark = try #require(Intro.mark(at: t, in: Self.card))
            let radius: Double = Intro.markRadius * p.size / Intro.markViewBox
            for (arc, s) in zip(Intro.markArcs, mark.strokes) {
                let first = try #require(s.points.first)
                let a: Double = (arc.from + p.turn) * .pi / 180
                let x: Double = Double(p.center.x) + radius * cos(a)
                let y: Double = Double(p.center.y) + radius * sin(a)
                #expect(abs(Double(first.x) - x) < 0.01)
                #expect(abs(Double(first.y) - y) < 0.01)
            }
        }
        // All there once the turning stops, and on the cover's mark at the end.
        let whole = try #require(Intro.picture(at: Intro.Beat.spin.upperBound, in: Self.card))
        #expect(whole.opacity == 1 && whole.turn == 0)
        let landed = try #require(Intro.picture(at: Intro.Beat.settle.upperBound, in: Self.card))
        #expect(landed.size == Double(Self.card.coverMark.width))
        #expect(landed.center == CGPoint(x: 72, y: 86))
        #expect(Intro.picture(at: Intro.length, in: Self.card) == nil)
    }
}
