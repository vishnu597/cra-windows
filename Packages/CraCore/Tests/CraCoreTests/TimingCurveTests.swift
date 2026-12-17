import CraCore
import Testing

/// Windows steps the sidebar's motion itself on Core Animation's curves.
struct TimingCurveTests {
    @Test func theCurvesStartAndEndInPlaceAndEaseOutLeadsLinear() {
        for curve in [TimingCurve.easeOut, .default, .linear] {
            #expect(abs(curve.progress(at: 0)) < 1e-6 && abs(curve.progress(at: 1) - 1) < 1e-6)
        }
        #expect(abs(TimingCurve.linear.progress(at: 0.3) - 0.3) < 1e-6)
        #expect(TimingCurve.easeOut.progress(at: 0.3) > 0.4, "ease out covers most of the way early")
        let steps = (0...20).map { TimingCurve.easeOut.progress(at: Double($0) / 20) }
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 <= $1 })
        // The inverse SidebarHoverTiming already uses agrees.
        let c = SidebarHoverTiming.spaceDockCurve
        let t = SidebarHoverTiming.time(reaching: 0.9, curve: c)
        #expect(abs(TimingCurve.default.progress(at: t) - 0.9) < 1e-4)
    }

    @Test func aMoveReachesItsEndAndStaysThere() {
        #expect(TimingCurve.easeOut.value(from: 1, to: 0.93, elapsed: 0, duration: 0.15) == 1)
        #expect(TimingCurve.easeOut.value(from: 1, to: 0.93, elapsed: 0.15, duration: 0.15) == 0.93)
        #expect(TimingCurve.easeOut.value(from: 1, to: 0.93, elapsed: 1, duration: 0.15) == 0.93)
        #expect(TimingCurve.easeOut.value(from: 1, to: 0.93, elapsed: 0.1, duration: 0) == 0.93)
        let mid = TimingCurve.easeOut.value(from: 1, to: 0.93, elapsed: 0.075, duration: 0.15)
        #expect(mid < 1 && mid > 0.93)
    }
}
