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
}
