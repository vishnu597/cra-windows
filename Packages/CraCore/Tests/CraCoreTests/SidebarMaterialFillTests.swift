import CraCore
import Foundation
import Testing

/// A one-colour or editor-made space on Windows: Arc's colour over its material, flat, active or not.
struct SidebarMaterialFillTests {
    func solid(_ hex: String, intensity: Double = 0.5, appearance: String = "dark") -> SpaceTheme {
        var t = SpaceTheme(colors: [hex], intensity: intensity, noise: 0, appearance: appearance)
        t.solid = true
        return t
    }

    func bytes(_ hex: String) -> [Int] {
        let c = HexColor.components(hex)!
        return [c.r, c.g, c.b].map { Int(($0 * 255).rounded()) }
    }

    @Test func greyMatchesArcsMaterialOverAPlainBackdrop() {
        // Dark active: 66 + 0.518 · backdrop; inactive flat 212; Reduce Transparency flat 160.
        #expect(abs(SidebarMaterialFill.grey(.solidActive, backdrop: 0) * 255 - 66.3) < 0.1)
        #expect(abs(SidebarMaterialFill.grey(.solidActive, backdrop: 1) * 255 - 198.4) < 0.1)
        #expect(abs(SidebarMaterialFill.grey(.solidInactive, backdrop: 0.5) * 255 - 211.65) < 0.1)
        #expect(abs(SidebarMaterialFill.grey(.solidReduced, backdrop: 1) * 255 - 160.65) < 0.1)
    }

    @Test func activeSolidSpaceIsItsColourOverTheDarkMaterial() {
        // On the dark mode a one-colour space takes Arc's darker material (#876): 32 through 0.4045, then 0.137 white,
        // 46.1. α = 0.19 + 0.55 · 0.5 = 0.465: black reads 25.
        #expect(bytes(SidebarMaterialFill.hex(theme: solid("#000000"), active: true, systemDark: true, reduceTransparency: false)) == [25, 25, 25])
        // White at full intensity (α 0.74): 0.74 · 255 + 0.26 · 46.1 = 201.
        #expect(bytes(SidebarMaterialFill.hex(theme: solid("#FFFFFF", intensity: 1), active: true, systemDark: true, reduceTransparency: false)) == [201, 201, 201])
    }

    @Test func inactiveWindowGoesToTheFlatGrey() {
        let red = solid("#FF0000")
        let active = bytes(SidebarMaterialFill.hex(theme: red, active: true, systemDark: true, reduceTransparency: false))
        let inactive = bytes(SidebarMaterialFill.hex(theme: red, active: false, systemDark: true, reduceTransparency: false))
        // On the dark mode a one-colour space goes darker, to Arc's flat 25.5 (#876): 0.465 · 255 + 0.535 · 25.5 = 132;
        // green and blue are the grey's share alone, 14.
        #expect(inactive == [132, 14, 14])
        #expect(active != inactive)
        // Light material inactive is flat 252.
        let light = solid("#000000", appearance: "light")
        #expect(bytes(SidebarMaterialFill.hex(theme: light, active: false, systemDark: false, reduceTransparency: false)) == [135, 135, 135])
    }

    @Test func reduceTransparencyIsTheSameActiveOrNot() {
        let t = solid("#3366CC")
        let a = SidebarMaterialFill.hex(theme: t, active: true, systemDark: true, reduceTransparency: true)
        let b = SidebarMaterialFill.hex(theme: t, active: false, systemDark: true, reduceTransparency: true)
        #expect(a == b)
    }

    @Test func themesNotDrawnOverTheMaterialKeepTheirColour() {
        let preset = SpaceTheme.presets[0]
        #expect(SidebarMaterialFill.hex(theme: preset, active: false, systemDark: true, reduceTransparency: false) == "#1C242B")
    }

    @Test func autoFollowsWindowsForTheMaterial() {
        let auto = solid("#808080", appearance: "auto")
        let dark = SidebarMaterialFill.hex(theme: auto, active: true, systemDark: true, reduceTransparency: false)
        let light = SidebarMaterialFill.hex(theme: auto, active: true, systemDark: false, reduceTransparency: false)
        #expect(bytes(light)[0] > bytes(dark)[0])
    }

    /// Windows draws the floating sidebar with the docked sidebar's palette, so a one-colour space or a dark gradient
    /// on the dark mode lies on the docked sidebar's ground, as Arc's floating sidebar does (#1304): the grey Windows
    /// draws is the one the Mac's floating panel now lays under those themes.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1304"), arguments: [true, false])
    func theFloatingSidebarLiesOnTheDockedGround(_ active: Bool) throws {
        let ground = SidebarMaterialFill.windowGround(dark: true)
        let one = solid("#1A1A1A", intensity: 1)
        let floating = try #require(SidebarBackdrop.floatingGround(solid: true, glass: false, active: active, reduceTransparency: false,
                                                                     lightMaterial: false, darkGradient: false, oneColour: true,
                                                                     macOSDark: true))
        #expect(abs(SidebarMaterialFill.grey(theme: one, active: active, systemDark: true, reduceTransparency: false)
                    - SidebarMaterialFill.grey(floating, backdrop: ground)) < 1e-9)
    }
}
