import CraCore
import Foundation
import Testing

/// #1401 on Windows' flat sidebar colours (SidebarSurface): which themes shift in an inactive window, and by how much.
struct OpaqueThemeInactiveSurfaceTests {
    private static func surface(_ theme: SpaceTheme) -> SidebarSurface {
        SidebarSurface(resolved: theme, lightMaterial: true)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1401"))
    func anOpaqueThemeShiftsOnlyWhileTheWindowIsInactive() {
        let light = SpaceTheme(colors: ["#DCDBF1", "#E5E0ED"], intensity: 1, noise: 0, appearance: "light")
        let s = Self.surface(light)
        #expect(OpaqueThemeInactive.shift(s, vibrant: light.vibrant, windowActive: true) == 0)
        #expect(OpaqueThemeInactive.shift(s, vibrant: light.vibrant, windowActive: false, intensity: light.intensity)
                == OpaqueThemeInactive.lightShift(intensity: 1))
        #expect(OpaqueThemeInactive.shift(s, vibrant: light.vibrant, windowActive: false) == OpaqueThemeInactive.lightShift(intensity: 0.5))
        let dark = SpaceTheme(colors: ["#252537", "#2B2537"], intensity: 1, noise: 0, appearance: "dark")
        #expect(OpaqueThemeInactive.shift(Self.surface(dark), vibrant: false, windowActive: false) == OpaqueThemeInactive.darkShift)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1401"))
    func themesOverTheMaterialFollowTheMaterialInstead() {
        // One colour over Arc's material, and an imported Arc theme's see-through stops.
        let solid = SpaceTheme(colors: ["#5B8DEF"], intensity: 0.5, noise: 0, appearance: "light", solid: true)
        #expect(OpaqueThemeInactive.shift(Self.surface(solid), vibrant: solid.vibrant, windowActive: false) == 0)
        let arc = SpaceTheme(colors: ["#5B8DEF", "#A05BEF"], intensity: 0.25, noise: 0, appearance: "light", vibrant: true)
        #expect(OpaqueThemeInactive.shift(Self.surface(arc), vibrant: arc.vibrant, windowActive: false) == 0)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1401"))
    func theColoursMoveAlikeAndStayInRange() {
        // Arc's Blank Window top colour, 220 219 241 → 232 232 254 on macOS Light.
        let shifted = OpaqueThemeInactive.apply([RGB(220 / 255, 219 / 255, 241 / 255), RGB(1, 1, 1)], shift: OpaqueThemeInactive.lightShift(intensity: 0.5))
        let bytes = shifted.map { [$0.r, $0.g, $0.b].map { Int(($0 * 255).rounded()) } }
        #expect(bytes[0].enumerated().allSatisfy { abs($0.element - [232, 232, 254][$0.offset]) <= 1 })
        #expect(bytes[1] == [255, 255, 255])
        // No shift: the very same colours.
        let same = [RGB(0.2, 0.3, 0.4)]
        #expect(OpaqueThemeInactive.apply(same, shift: 0) == same)
    }
}
