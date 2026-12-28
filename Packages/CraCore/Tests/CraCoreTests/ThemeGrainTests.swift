import CraCore
import Foundation
import Testing

/// The theme's grain on Windows (#1293's textures), as a black or white layer standing in for the Mac's multiply and
/// screen blends.
struct ThemeGrainTests {
    /// Over any colour the black or white layer gives what the Mac's blend at the same opacity gives.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1293"), arguments: [0.0, 0.2, 0.5, 0.9, 1.0])
    func theLayerMatchesTheMacsBlend(_ grey: Double) {
        let a = 0.09
        for c in [0.1, 0.5, 0.86] {
            // Light: multiplied, then laid at a.
            let multiplied = c * (1 - a) + c * grey * a
            let black = c * (1 - ThemeGrain.alpha(grey: grey, opacity: a, isDark: false))
            #expect(abs(multiplied - black) < 1e-9)
            // Dark: screened, then laid at a.
            let screened = c * (1 - a) + (1 - (1 - c) * (1 - grey)) * a
            let wa = ThemeGrain.alpha(grey: grey, opacity: a, isDark: true)
            let white = c * (1 - wa) + wa
            #expect(abs(screened - white) < 1e-9)
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1293"))
    func eachTextureHasItsStrengthAndNoGrainDrawsNothing() {
        #expect(ThemeGrain.opacity(noise: 1, texture: .grain, isDark: false) == 0.09)
        #expect(ThemeGrain.opacity(noise: 1, texture: .denim, isDark: true) == 0.14)
        #expect(ThemeGrain.opacity(noise: 0.5, texture: .sand, isDark: false) == 0.055)
        #expect(ThemeGrain.opacity(noise: 0, texture: .grain, isDark: false) == nil)
        // Under one 8-bit step: nothing to draw (#1068).
        #expect(ThemeGrain.opacity(noise: 0.03, texture: .grain, isDark: false) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1293"))
    func theTilesAreSeededDistinctAndFull() {
        for t in ThemeOverlay.allCases {
            #expect(ThemeGrain.tile(t).count == ThemeGrain.pixels * ThemeGrain.pixels)
            #expect(ThemeGrain.tile(t) == ThemeGrain.tile(t))
        }
        #expect(Set(ThemeOverlay.allCases.map { ThemeGrain.tile($0) }).count == ThemeOverlay.allCases.count)
        // Grain is one grey a point: each 2 × 2 block alike.
        let g = ThemeGrain.tile(.grain), px = ThemeGrain.pixels
        #expect(g[0] == g[1] && g[0] == g[px] && g[0] == g[px + 1])
        // Sand is lighter than grain on the whole; denim's weave is light.
        func mean(_ t: [UInt8]) -> Double { Double(t.reduce(0) { $0 + Int($1) }) / Double(t.count) }
        #expect(mean(ThemeGrain.tile(.sand)) > mean(g))
        #expect(mean(ThemeGrain.tile(.denim)) > 190)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1293"))
    func theLayerRepeatsEvery96DIPsAndIsPremultiplied() {
        let scale = 1.5, side = Int(Double(ThemeGrain.points) * scale)
        let light = ThemeGrain.layer(.sand, width: side * 2, height: 3, scale: scale, opacity: 0.11, isDark: false)
        #expect(light.count == side * 2 * 3 * 4)
        for x in 0..<side {
            #expect(light[x * 4 + 3] == light[(x + side) * 4 + 3])
            #expect(light[x * 4] == 0, "black over a light theme")
        }
        let dark = ThemeGrain.layer(.grain, width: 4, height: 1, scale: 1, opacity: 0.1, isDark: true)
        for x in 0..<4 { #expect(dark[x * 4] == dark[x * 4 + 3], "white, premultiplied") }
        #expect(light.allSatisfy { $0 <= 29 }, "never more than the opacity")
    }

    /// The editor's dial: a click on its centre goes on to the next texture, and the centre shows it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1293"))
    func theDialsCentreShowsAndChangesTheTexture() {
        #expect(ThemeGrain.onDialCentre(dx: 0, dy: 0))
        #expect(ThemeGrain.onDialCentre(dx: 20, dy: 0))
        #expect(!ThemeGrain.onDialCentre(dx: 21, dy: 0), "the ring of dots turns the dial")
        #expect(ThemeOverlay.grain.next == .sand && ThemeOverlay.sand.next == .denim && ThemeOverlay.denim.next == .tweed && ThemeOverlay.tweed.next == .grain)
        #expect(ThemeGrain.knobScale(.grain) == 0.5 && ThemeGrain.knobScale(.denim) == 2)
        let side = 82
        let grain = ThemeGrain.disc(.grain, side: side, scale: 2), denim = ThemeGrain.disc(.denim, side: side, scale: 2)
        #expect(grain.count == side * side * 4)
        #expect(grain != denim)
        // Round: the corners are clear, the middle opaque.
        #expect(grain[3] == 0)
        #expect(grain[((side / 2) * side + side / 2) * 4 + 3] == 255)
    }
}
