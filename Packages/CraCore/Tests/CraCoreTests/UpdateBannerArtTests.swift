import CraCore
import Foundation
import Testing

struct UpdateBannerArtTests {
    private func inside(_ p: CGPoint, _ polygon: [CGPoint]) -> Bool {
        var hit = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { hit.toggle() }
            j = i
        }
        return hit
    }

    @Test func theCardTakesTheSpacesColour() {
        let purple = UpdateBannerTones(themeHex: "#9E6EC4", dark: false)
        #expect(purple.fill.start == 0.94 && purple.fill.end == 0.58 && purple.hoverFill.start == 0.96 && purple.hoverFill.end == 0.66)
        // The heart is a paler purple at 60 %: the hue kept, less saturated than the space.
        let (h, s, _) = SpaceTheme.hsb(purple.heart.color.r, purple.heart.color.g, purple.heart.color.b)
        let space = SpaceTheme.hsb(0x9E / 255.0, 0x6E / 255.0, 0xC4 / 255.0)
        #expect(abs(h - space.h) < 0.001 && s < space.s && purple.heart.alpha == 0.6)
        #expect(purple.title?.alpha == 1 && purple.secondary?.alpha == 0.7 && purple.tertiary?.alpha == 0.36)
        // A green space gives a green heart.
        let green = UpdateBannerTones(themeHex: "#3FA34D", dark: false)
        #expect(abs(SpaceTheme.hsb(green.heart.color.r, green.heart.color.g, green.heart.color.b).h - SpaceTheme.hsb(0x3F / 255.0, 0xA3 / 255.0, 0x4D / 255.0).h) < 0.001)
    }

    @Test func aPaleSpacesIconsStayReadable() {
        func luminance(_ c: RGB) -> Double {
            func lin(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
        }
        let yellow = UpdateBannerTones(themeHex: "#F7E26B", dark: false)
        #expect(luminance(yellow.icon.color) <= 0.2101)
    }

    @Test func overADarkSpaceTheTextIsTheSidebars() {
        let dark = UpdateBannerTones(themeHex: "#9E6EC4", dark: true)
        #expect(dark.title == nil && dark.secondary == nil && dark.tertiary == nil)
        #expect(dark.fill.start == 0.12 && dark.fill.end == 0.07 && dark.heart.alpha == 0.45 && dark.tile == UpdateBannerTones.Tone(.white, 0.03))
        #expect(UpdateBannerTones(themeHex: nil, dark: true) == UpdateBannerTones(themeHex: "not a colour", dark: true))
    }

    @Test func theFillFallsTowardTheBottomRight() {
        let end = UpdateBannerTones.fillEnd(width: 224, height: 56)
        #expect(end.x > 0 && end.y > 0 && end.x > end.y)
    }

    @Test func theArrowIsKnockedOutOfTheHeart() {
        let heart = UpdateHeart.heart()
        let arrow = UpdateHeart.arrow(dy: 0)
        #expect(arrow.allSatisfy { inside($0, heart) })
        for p in [CGPoint(x: 123.5, y: 100), CGPoint(x: 123.5, y: 150), CGPoint(x: 95, y: 131), CGPoint(x: 152, y: 131)] {
            #expect(inside(p, arrow), "\(p) is on the arrow")
        }
        for p in [CGPoint(x: 100, y: 100), CGPoint(x: 123.5, y: 175), CGPoint(x: 147, y: 100)] {
            #expect(!inside(p, arrow) && inside(p, heart), "\(p) is the heart's")
        }
        #expect(zip(UpdateHeart.arrow(dy: 10), arrow).allSatisfy { abs($0.y - $1.y - 10) < 1e-9 && $0.x == $1.x })
        // The ripple's inner edge is a 75 % heart about the middle.
        let inner = UpdateHeart.heart(scaledBy: 0.75)
        #expect(inner.allSatisfy { inside($0, heart) })
    }

    @Test func theHeartMovesOnArcsTiming() {
        func at(_ frame: Double) -> Double { frame / 120 * UpdateHeart.cycle }
        #expect(UpdateHeart.arrowOffset(at: 0) == 0)
        #expect(abs(UpdateHeart.arrowOffset(at: at(15)) + 10) < 1e-6)
        #expect(abs(UpdateHeart.arrowOffset(at: at(45)) - 17.5) < 1e-6)
        #expect(abs(UpdateHeart.arrowOffset(at: at(80))) < 1e-6 && UpdateHeart.arrowOffset(at: 5) == 0)
        let start = UpdateHeart.ripple(at: 0), held = UpdateHeart.ripple(at: at(20))
        #expect(start.scale == 1 && start.opacity == 0.8 && held.scale == 1 && held.opacity == 0.8)
        let mid = UpdateHeart.ripple(at: at(66))
        #expect(mid.scale > 1 && mid.scale < 1.29 && mid.opacity > 0 && mid.opacity < 0.8)
        let end = UpdateHeart.ripple(at: at(110))
        #expect(abs(end.scale - 1.29) < 1e-9 && abs(end.opacity) < 1e-9)
    }
}

struct UpdatedCardArtTests {
    @Test func theSparklesTwinkleInTurn() {
        let big = UpdateSparkles.stars[0], small = UpdateSparkles.stars[1]
        let rest = UpdateSparkles.twinkle(small, at: 0.2)
        #expect(rest.scale == 0.75 && rest.opacity == 0.55, "before its delay")
        let peak = UpdateSparkles.twinkle(big, at: 0.8)
        #expect(abs(peak.scale - 1) < 1e-6 && abs(peak.opacity - 1) < 1e-6)
        let again = UpdateSparkles.twinkle(big, at: 1.6 + 0.8)
        #expect(abs(again.scale - 1) < 1e-6, "it repeats every 1.6 s")
        let low = UpdateSparkles.twinkle(big, at: 1.6)
        #expect(abs(low.scale - 0.75) < 1e-6)
    }

    @Test func theBigSparkleSitsPastTheTitle() {
        let box = UpdateSparkles.box(titleWidth: 80, cardWidth: 224)
        let c = UpdateSparkles.centre(UpdateSparkles.stars[0], width: box.width, height: box.height)
        let bigStar: Double = box.x + Double(c.x)
        let pastTitle: Double = 12 + 80 + 6.4
        #expect(abs(bigStar - pastTitle) < 1e-9, "6.4 past the title's last glyph")
        #expect(UpdateSparkles.box(titleWidth: 400, cardWidth: 224).width == 224 - 36, "the ✕ keeps its room")
        let star = UpdateSparkles.outline(size: 8)
        #expect(star.count == 24 && star.allSatisfy { abs($0.x) <= 4 && abs($0.y) <= 4 })
        #expect(star.contains(CGPoint(x: 0, y: -4)) && star.contains(CGPoint(x: 4, y: 0)))
    }

    @Test func theCardPopsInOnASpring() {
        let start = UpdatedCardEntrance.state(at: 0)
        #expect(start.scale == 0.9 && abs(start.rotation + 2.8648) < 0.001 && start.opacity == 0)
        #expect(UpdatedCardEntrance.state(at: 0.1).opacity == 0.5 && UpdatedCardEntrance.state(at: 0.3).opacity == 1)
        // It overshoots a little, then settles.
        let overshoot = (1...60).map { UpdatedCardEntrance.progress(at: Double($0) / 60) }.max() ?? 0
        #expect(overshoot > 1 && overshoot < 1.2)
        let settled = UpdatedCardEntrance.state(at: UpdatedCardEntrance.settlingDuration)
        #expect(abs(settled.scale - 1) < 1e-12 && settled.rotation == 0)
        #expect(UpdatedCardEntrance.settlingDuration > 0.5 && UpdatedCardEntrance.settlingDuration < 1.2)
    }
}
