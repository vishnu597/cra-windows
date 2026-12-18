import Foundation
import Testing
@testable import CraCore

/// The glyph's geometry as points, which Windows strokes with its own shapes (no CGPath there).
@Suite struct SiteControlsGlyphPointsTests {
    /// The squircle's middle line sits 7.3 pt from the box's middle at the sides and is square; its outer edge, which the
    /// boosted glyph fills, 7.95 pt.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1742"))
    func theSquircleIsSquareRoundTheMiddle() {
        let line = SiteControlsGlyph.framePoints(side: 18)
        #expect(line.count == 144)
        #expect(abs(line.map(\.x).min()! - 1.7) < 0.01 && abs(line.map(\.x).max()! - 16.3) < 0.01)
        #expect(abs(line.map(\.y).min()! - 1.7) < 0.01 && abs(line.map(\.y).max()! - 16.3) < 0.01)
        let outer = SiteControlsGlyph.framePoints(side: 36, outer: true)
        #expect(abs(outer.map(\.x).min()! - 2.1) < 0.01 && abs(outer.map(\.x).max()! - 33.9) < 0.01)
    }

    /// A squircle, not a circle: halfway between two sides its line is much further out than a circle's would be.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1742"))
    func itsCornersReachFurtherThanACircle() {
        let corner = SiteControlsGlyph.framePoints(side: 18)[18] // 45°
        let reach = ((corner.x - 9) * (corner.x - 9) + (corner.y - 9) * (corner.y - 9)).squareRoot()
        #expect(reach > 7.3 * 1.15)
    }

    /// Two sliders 4.2 pt apart, the top knob right of the middle and the bottom one left, each track's pieces stopping
    /// short of its knob's ring.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1742"))
    func twoSlidersWithRingKnobs() {
        let sliders = SiteControlsGlyph.sliders(side: 18)
        #expect(sliders.count == 2)
        #expect(abs(sliders[0].knob.x - 10.25) < 0.001 && abs(sliders[0].knob.y - 6.9) < 0.001)
        #expect(abs(sliders[1].knob.x - 7.75) < 0.001 && abs(sliders[1].knob.y - 11.1) < 0.001)
        for slider in sliders {
            #expect(abs(slider.pieces[0].from.x - 5.5) < 0.001 && abs(slider.pieces[1].to.x - 12.5) < 0.001)
            #expect(slider.pieces[0].to.x < slider.knob.x - SiteControlsGlyph.knobRadius)
            #expect(slider.pieces[1].from.x > slider.knob.x + SiteControlsGlyph.knobRadius)
        }
    }

    /// The boosted glyph (#1769), which Windows draws as a bitmap: the squircle filled to its outer edge, the tracks
    /// and the knobs' rings cut out, the holes inside the rings filled.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1769"))
    func theBoostedGlyphCutsItsSlidersOutOfTheFill() {
        let m = SiteControlsGlyph.box / 2, row = m - SiteControlsGlyph.trackOffset, knob = m + SiteControlsGlyph.knobOffset
        #expect(SiteControlsGlyph.boostedInk(x: m, y: m))
        #expect(SiteControlsGlyph.boostedInk(x: 1.2, y: m), "the fill reaches the stroke's outer edge, 1.05 pt in")
        #expect(!SiteControlsGlyph.boostedInk(x: 0.8, y: m))
        #expect(!SiteControlsGlyph.boostedInk(x: 1.5, y: 1.5), "the corner rounds off")
        #expect(!SiteControlsGlyph.boostedInk(x: m - 3, y: row), "a track")
        #expect(!SiteControlsGlyph.boostedInk(x: knob + SiteControlsGlyph.knobRadius, y: row), "a ring")
        #expect(SiteControlsGlyph.boostedInk(x: knob, y: row), "inside a ring")
        #expect(SiteControlsGlyph.boostedInk(x: m - 5.2, y: row), "past a track's end")
    }

    /// Its coverage bitmap: a square of the side times the scale, full in the middle, empty in the corners, partly
    /// covered along the squircle's edge.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1769"))
    func theBoostedCoverageIsASquareBitmap() {
        let (width, coverage) = SiteControlsGlyph.boostedCoverage(side: 16, scale: 1.5)
        #expect(width == 24)
        #expect(coverage.count == 24 * 24)
        #expect(coverage[12 * 24 + 12] == 255)
        #expect(coverage[0] == 0 && coverage[23] == 0 && coverage[24 * 24 - 1] == 0)
        #expect(coverage.contains { $0 > 0 && $0 < 255 })
        let inked = coverage.filter { $0 > 127 }.count
        #expect(inked > 24 * 24 / 2 && inked < 24 * 24 * 9 / 10)
    }

    /// A spark's four points, round from the top, with sides that curve in towards the middle.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1769"))
    func aSparkHasFourPointsWithSidesCurvedIn() {
        let star = BoostSparks.starCurves(radius: 2)
        #expect(star.start == (x: 0, y: -2))
        #expect(star.curves.count == 4)
        #expect(star.curves.map(\.to.x) == [2, 0, -2, 0])
        #expect(star.curves.map(\.to.y) == [0, 2, 0, -2])
        for c in star.curves { #expect(abs(c.control.x) < 0.5 && abs(c.control.y) < 0.5) }
    }
}
