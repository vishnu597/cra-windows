import CraCore
import Testing

/// Windows draws Arc's hover fill under its sidebar buttons' glyphs so a press can shrink it (#1750).
struct WindowsSidebarPressTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1750"))
    func theButtonFillIsTheMacsHoverFill() {
        #expect(SidebarTones.buttonHover(dark: true) == .init(white: true, alpha: 0.07))
        #expect(SidebarTones.buttonHover(dark: false) == .init(white: false, alpha: 0.045))
    }

    /// The fill fades over the Mac's 0.15 s and shrinks on the same clock.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1750"))
    func hoverAndPressRunOnTheMacsClock() {
        #expect(SidebarHoverTiming.control == SidebarButtonPress.duration)
        let held = TimingCurve.easeOut.value(from: 1, to: SidebarButtonPress.scale(pressed: true), elapsed: SidebarButtonPress.duration,
                                             duration: SidebarButtonPress.duration)
        #expect(held == SidebarButtonPress.fillScale)
    }
}
