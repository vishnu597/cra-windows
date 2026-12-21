import CraCore
import Foundation
import Testing

/// Windows: two fingers swiped up over a toast arrive as wheel deltas (#1967).
struct ToastWheelSwipeTests {
    /// Feeds `deltas`, `gap` seconds apart, and counts the times the toast should go.
    private func dismissals(_ deltas: [Int], horizontal: Bool = false, inverted: Bool = true, gap: Double = 0.01) -> Int {
        var swipe = ToastWheelSwipe()
        var count = 0
        for (i, delta) in deltas.enumerated() {
            if swipe.move(delta: delta, horizontal: horizontal, inverted: inverted, at: 10 + Double(i) * gap) { count += 1 }
        }
        return count
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1967"))
    func fingersUpSendTheToastAwayOnce() {
        #expect(dismissals([-10, -15, -20, -30, -30]) == 1)
        #expect(dismissals([10, 15, 20, 30, 30], inverted: false) == 1, "with Down motion scrolls down")
    }

    @Test func restingFingersDownAndSidewaysLeaveIt() {
        #expect(dismissals([-5, -5, -5]) == 0)
        #expect(dismissals([30, 30, 30]) == 0)
        #expect(dismissals([-30, -30, -30], horizontal: true) == 0)
        #expect(dismissals([-25, -25, -25], gap: 0.5) == 0, "each after a lift starts over")
    }

    @Test func aMouseWheelLeavesIt() {
        #expect(dismissals([-120, -120, -240]) == 0)
        #expect(dismissals([120, 120], inverted: false) == 0)
    }

    @Test func theTouchpadsDirectionSetting() {
        #expect(ToastWheelSwipe.inverted(scrollDirection: nil))
        #expect(ToastWheelSwipe.inverted(scrollDirection: 0))
        #expect(!ToastWheelSwipe.inverted(scrollDirection: 0xFFFF_FFFF))
    }
}
