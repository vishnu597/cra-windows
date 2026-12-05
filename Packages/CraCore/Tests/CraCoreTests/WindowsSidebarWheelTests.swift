import CraCore
import Foundation
import Testing

/// The WinUI sidebar classifies a wheel before feeding either the space switch or the "+" pull.
struct WindowsSidebarWheelTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1003"))
    func swipeOffLeavesEveryWindowsWheelToTheList() {
        for delta in [-240, -120, -30, 0, 30, 120, 240] {
            for horizontal in [false, true] {
                for shift in [false, true] {
                    #expect(WheelSpaceSwitch.sidebarLines(windowsDelta: delta, horizontal: horizontal,
                                                         shift: shift, swipeOff: true) == nil,
                            "disabled sidebar navigation leaves the wheel unhandled")
                }
            }
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1003"))
    func enabledSidebarKeepsPlainVerticalWheelsForScrolling() {
        for delta in [-240, -120, 0, 120, 240] {
            #expect(WheelSpaceSwitch.sidebarLines(windowsDelta: delta, horizontal: false,
                                                 shift: false, swipeOff: false) == nil)
        }
        #expect(WheelSpaceSwitch.sidebarLines(windowsDelta: 0, horizontal: true,
                                             shift: false, swipeOff: false) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1003"))
    func enabledWindowsWheelsKeepTheirDirectionAndFlickThreshold() throws {
        // Right tilt and Shift + wheel down go to the next space; their opposites go back.
        for (delta, horizontal, shift, expected) in [(120, true, false, 1), (-120, true, false, -1),
                                                    (-120, false, true, 1), (120, false, true, -1)] {
            let lines = try #require(WheelSpaceSwitch.sidebarLines(windowsDelta: delta, horizontal: horizontal,
                                                                   shift: shift, swipeOff: false))
            var wheel = WheelSpaceSwitch()
            #expect(wheel.step(dx: lines, inverted: false, at: 10) == 0, "one slow notch stays put")
            #expect(wheel.step(dx: lines, inverted: false, at: 10.1) == 0, "a pause forgets the notch")
            #expect(wheel.step(dx: lines, inverted: false, at: 10.12) == expected, "a quick flick switches")
        }
        #expect(WheelSpaceSwitch.sidebarLines(windowsDelta: 30, horizontal: true,
                                             shift: false, swipeOff: false) == -0.25,
                "small touchpad/side-wheel deltas keep their distance")
    }
}
