import CraCore
import Testing

/// The first launch card's buttons under the pointer, on Windows (GitHub #1877, found on a PC).
struct OnboardingTonesTests {
    private static func light(_ hex: String) throws -> Double {
        let c = try #require(HexColor.components(hex))
        let r: Double = 0.299 * c.r, g: Double = 0.587 * c.g, b: Double = 0.114 * c.b
        return r + g + b
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1877"))
    func theMainButtonGetsLighterUnderThePointer() throws {
        let rest = try Self.light(OnboardingTones.primary), hover = try Self.light(OnboardingTones.primaryHover)
        let ink = try Self.light(OnboardingTones.card)
        #expect(hover > rest)
        #expect(rest - ink > 0.6)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1877"))
    func theWindowUnderTheCardHasItsColour() throws {
        let card = try #require(HexColor.components(OnboardingTones.card))
        let ground = OnboardingTones.ground
        #expect(abs(ground.r - card.r) < 0.001)
        #expect(abs(ground.g - card.g) < 0.001)
        #expect(abs(ground.b - card.b) < 0.001)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1877"))
    func aPickedSiteLooksPickedUnderThePointer() throws {
        let on = OnboardingTones.tile(picked: true), off = OnboardingTones.tile(picked: false)
        #expect(on.ringed)
        #expect(!off.ringed)
        #expect(on.hoverFill == on.fill)
        let rest = try Self.light(off.fill), hover = try Self.light(off.hoverFill), picked = try Self.light(on.fill)
        #expect(rest < hover)
        #expect(hover < picked)
    }
}
