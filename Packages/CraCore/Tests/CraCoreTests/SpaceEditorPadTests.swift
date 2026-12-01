import CraCore
import Foundation
import Testing

/// The theme editor's pad, as both editors draw it: a colour's place and a press's colour, and
/// the colours a stored theme puts on the pad.
struct SpaceEditorPadTests {
    /// Arc's page-1 yellow sits about 79 pt from the centre, by its P3 hue; grey sits at the centre.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/754"))
    func coloursSitByP3HueAndInverseSaturation() {
        let yellow = SpaceColorWheel.padOffset(of: "#F8D558")
        #expect(abs(hypot(yellow.dx, yellow.dy) - 79) < 4)
        let hue = atan2(yellow.dy, yellow.dx) * 180 / .pi
        #expect(abs(hue - SpaceColorWheel.padHSB("#F8D558").hue) < 0.001)
        let grey = SpaceColorWheel.padOffset(of: "#808080")
        #expect(grey.dx == 0 && grey.dy == 0)
        let black = SpaceColorWheel.padOffset(of: "#000000")
        #expect(black.dx == 0 && black.dy == 0)
    }

    /// The same Arc press samples used by the Mac reach Windows through `padPick`.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/754"))
    func aPressPicksFullColourNearTheCentreAndPaleAtTheRim() {
        #expect(SpaceColorWheel.padPick(dx: 0, dy: 0).saturation == 1)
        let below = SpaceColorWheel.padPick(dx: 0, dy: 80)
        #expect(abs(below.hue - 90) < 0.001 && abs(below.saturation - 0.543) < 0.03)
        #expect(SpaceColorWheel.padPick(dx: -400, dy: 0).saturation == 0.1)
        for hex in SpaceColorPresets.brand + SpaceColorPresets.pastel + SpaceColorPresets.drab {
            let offset = SpaceColorWheel.padOffset(of: hex)
            let back = SpaceColorWheel.padPick(dx: offset.dx, dy: offset.dy)
            let original = SpaceColorWheel.padHSB(hex)
            #expect(abs((back.hue - original.hue).remainder(dividingBy: 360)) < 0.001)
            #expect(abs(back.saturation - max(original.saturation, SpaceColorWheel.padPalest)) < 0.001)
        }
    }

    /// Both editors grab the circles they draw. Overlapping knobs take the last one, and an empty
    /// part of the pad moves the main knob without growing one on hover.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/754"))
    func pressesAndHoverUseTheDrawnKnobs() {
        let centre = CGPoint(x: 170, y: 170)
        let knobs = SpaceColorWheel.padKnobs(key: ["#808080", "#808080", "#808080", "#FFFFFF"], centre: centre)
        #expect(knobs.count == 3)
        #expect(knobs.map { $0.radius } == [22, 13.5, 13.5])
        #expect(SpaceColorWheel.knobUnder(at: centre, knobs: knobs) == 2)
        #expect(SpaceColorWheel.grabbedKnob(at: centre, knobs: knobs) == 2)
        let edge = CGPoint(x: centre.x + 20, y: centre.y)
        #expect(SpaceColorWheel.grabbedKnob(at: edge, knobs: knobs) == 0)
        let away = CGPoint(x: 10, y: 10)
        #expect(SpaceColorWheel.knobUnder(at: away, knobs: knobs) == nil)
        #expect(SpaceColorWheel.grabbedKnob(at: away, knobs: knobs) == 0)
        #expect(SpaceColorWheel.padKnobs(key: [], centre: centre).isEmpty)
    }

    /// The pad shows a theme's key; a flat fill (its colour twice, or `solid`) is one handle.
    @Test
    func aStoredThemesPadColours() {
        let keyed = SpaceTheme(colors: ["#111111", "#222222"], intensity: 0.5, noise: 0, appearance: "dark", key: ["#FF0000"])
        #expect(SpaceThemeVariants.padKey(of: keyed) == ["#FF0000"])
        let flat = SpaceTheme(colors: ["#3366FF", "#3366FF"], intensity: 0.5, noise: 0, appearance: "auto")
        #expect(SpaceThemeVariants.padKey(of: flat) == ["#3366FF"])
        let solid = SpaceTheme(colors: ["#3366FF", "#FFFFFF"], intensity: 0.5, noise: 0, appearance: "auto", solid: true)
        #expect(SpaceThemeVariants.padKey(of: solid) == ["#3366FF"])
        let gradient = SpaceTheme(colors: ["#3366FF", "#FF6633"], intensity: 0.5, noise: 0, appearance: "auto")
        #expect(SpaceThemeVariants.padKey(of: gradient) == ["#3366FF", "#FF6633"])
    }
}
