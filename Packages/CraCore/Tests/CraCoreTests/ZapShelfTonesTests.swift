import CraCore
import Testing

/// The Zap shelf's colours where the Mac's SwiftUI shelf doesn't draw them (Windows).
@Suite struct ZapShelfTonesTests {
    private let gold = Self.theme("#F8D558")

    private static func theme(_ hex: String) -> SpaceTheme {
        SpaceTheme(colors: [hex], intensity: 1, noise: 0, appearance: "auto")
    }

    @Test func aWhiteToolbarTakesTheThemesInk() {
        let t = ZapShelfTones(theme: gold, toolbarHex: nil)
        #expect(t.bar == .white && !t.dark)
        #expect(t.text.color == t.ink && t.text.alpha == 1)
        #expect(t.separator == .black)
        #expect(t.cream == gold.tintedLight)
    }

    @Test func aDarkToolbarTakesLightWordsTintedByTheCream() {
        let t = ZapShelfTones(theme: gold, toolbarHex: "#222222")
        #expect(t.dark && t.separator == .white)
        #expect(t.text.alpha == 0.9)
        #expect(t.text.color.r > 0.9 && t.text.color.b < t.text.color.r, "white with some of the cream")
    }

    @Test func theCellUnderThePointerIsDarkerAndTheInkReadsOnIt() {
        for hex in ["#F8D558", "#010220", "#3355CC"] {
            let t = ZapShelfTones(theme: Self.theme(hex), toolbarHex: "#FFFFFF")
            func sum(_ c: RGB) -> Double { c.r + c.g + c.b }
            #expect(sum(t.hoveredCell) < sum(t.cream))
            #expect(sum(t.ink) < sum(t.hoveredCell) - 1, "dark ink on a light cell")
        }
    }

    @Test func aBrokenToolbarColourIsWhite() {
        #expect(ZapShelfTones(theme: gold, toolbarHex: "none").bar == .white)
    }
}
