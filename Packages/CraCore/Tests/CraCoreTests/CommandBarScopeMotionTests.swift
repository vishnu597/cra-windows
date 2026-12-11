import Testing
@testable import CraCore

struct CommandBarScopeMotionTests {
    /// Arc's bounce dips about 1 % at 0.1 s and is whole again at 0.2 s.
    @Test func bounceDipsAboutOnePercent() {
        #expect(CommandBarScopeMotion.scale(at: 0) == 1)
        let deepest = CommandBarScopeMotion.scale(at: 0.1)
        #expect(deepest > 0.985 && deepest < 0.99)
        #expect(abs(CommandBarScopeMotion.scale(at: 0.05) - CommandBarScopeMotion.scale(at: 0.15)) < 1e-9, "played back")
        #expect(CommandBarScopeMotion.scale(at: 0.05) > deepest)
        #expect(CommandBarScopeMotion.scale(at: 0.2) == 1)
        #expect(CommandBarScopeMotion.scale(at: 1) == 1)
    }

    @Test func springHeadsForItsTarget() {
        #expect(abs(CommandBarScopeMotion.springProgress(0)) < 1e-12)
        #expect(abs(CommandBarScopeMotion.springProgress(3) - 1) < 1e-3)
    }

    /// The colour holds for 0.17 s at 0.42, then fades along Arc's curve and is gone after a second.
    @Test func splashFollowsArcsCurve() {
        #expect(abs(CommandBarScopeMotion.splash(at: 0) - 0.42) < 1e-9)
        #expect(abs(CommandBarScopeMotion.splash(at: 0.17) - 0.42) < 1e-9)
        #expect(abs(CommandBarScopeMotion.splash(at: 0.33) - 0.42 * 0.52) < 1e-9)
        #expect(abs(CommandBarScopeMotion.splash(at: 0.30) - 0.42 * (0.67 + 0.52) / 2) < 1e-9, "between samples")
        #expect(CommandBarScopeMotion.splash(at: 1) == 0)
        #expect(CommandBarScopeMotion.splash(at: -0.1) == 0)
    }

    @Test func bouncesOnlyIntoOrOutOfAScope() {
        #expect(CommandBarScopeMotion.bounces(from: false, to: true))
        #expect(CommandBarScopeMotion.bounces(from: true, to: false))
        #expect(!CommandBarScopeMotion.bounces(from: true, to: true))
        #expect(!CommandBarScopeMotion.bounces(from: false, to: false))
    }
}
