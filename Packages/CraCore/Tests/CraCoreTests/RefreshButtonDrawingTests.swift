import CraCore
import Foundation
import Testing

/// The refresh button as Windows draws it (#1733): Arc's double-headed ↻ on screen, and the swap and spin by the clock.
struct RefreshButtonDrawingTests {
    @Test func theDoubleArrowSitsWhereTheMacDrawsIt() {
        let s = DoubleArrowGlyph.screen(size: 15)
        let k = 15 * 0.47 / DoubleArrowGlyph.outerRadius
        #expect(s.centre.x == 7.5)
        #expect(abs(s.centre.y - (7.5 + 15.0 / 16)) < 1e-9, "a sixteenth below the middle, as on the Mac (y down here)")
        #expect(abs(s.radius + s.lineWidth / 2 - 15 * 0.47) < 1e-9, "the outer edge at 0.47 of the size")
        #expect(abs(s.lineWidth - DoubleArrowGlyph.lineWidth * k) < 1e-9)
        // The circle opens at its right and ends at its top, where the line runs on into the back head.
        #expect(s.arcStart.x > s.centre.x && s.arcStart.y == s.centre.y)
        #expect(s.arcEnd.x == s.centre.x && s.arcEnd.y < s.centre.y)
        let arc = s.arcPoints(steps: 36)
        #expect(arc.count == 37)
        #expect(abs(arc[0].x - s.arcStart.x) < 1e-9 && abs(arc[0].y - s.arcStart.y) < 1e-9)
        #expect(abs(arc[36].x - s.arcEnd.x) < 1e-9 && abs(arc[36].y - s.arcEnd.y) < 1e-9)
        #expect(arc[9].y > s.centre.y, "a quarter of the way round it is at the bottom: clockwise on screen")
        #expect(s.strokes.count == 3)
        let backTip = s.strokes[0][0]
        #expect(abs(backTip.x - (s.centre.x + DoubleArrowGlyph.backTip.x * k)) < 1e-9)
        #expect(backTip.y < s.centre.y, "Arc's heads are above the middle, y up there and down here")
        // The front head's tip stands a head's width ahead of the back one's.
        #expect(abs(s.strokes[2][1].x - backTip.x - DoubleArrowGlyph.headGap * k) < 1e-9)
    }

    @Test func theSwapEasesOutOverItsDuration() {
        #expect(RefreshButton.swapProgress(at: 0) == 0)
        #expect(RefreshButton.swapProgress(at: RefreshButton.swapDuration) == 1)
        // The Mac's swap curve (`RefreshButton.swapCurve`, CSS ease-out): ahead of linear all the way through.
        #expect(RefreshButton.swapCurve == [0, 0, 0.58, 1])
        for step in 1..<10 {
            let x = Double(step) / 10
            let p = RefreshButton.swapProgress(at: RefreshButton.swapDuration * x)
            #expect(p > x)
            #expect(abs(p - LoadingIndicator.Ease.easeOut(x)) < 1e-9)
        }
        let start = RefreshButton.incoming(at: 0)
        #expect(start.scale == RefreshButton.swapScale && start.opacity == 0)
        let end = RefreshButton.incoming(at: 1)
        #expect(end.scale == 1 && end.opacity == 1)
    }

    @Test func theSpinTurnsOnceEachWay() {
        #expect(RefreshButton.spinDegrees(.clockwise, at: 0) == 0)
        #expect(RefreshButton.spinDegrees(.clockwise, at: RefreshButton.spinDuration) == 360)
        #expect(RefreshButton.spinDegrees(.anticlockwise, at: RefreshButton.spinDuration) == -360)
    }
}
