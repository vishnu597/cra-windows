#if canImport(CoreGraphics)
import CoreGraphics
#endif
import CraCore
import Foundation
import Testing

/// The mark as Windows draws it (lines along each arc, placed over the home page's bar, in the space's tones).
struct HomeMarkDrawingTests {
    @Test func eachSegmentRunsAlongItsOwnCircleFromEndToEnd() {
        for i in HomeMark.segments.indices {
            let seg = HomeMark.segments[i]
            let points = HomeMark.polyline(i, steps: 24)
            #expect(points.count == 25)
            #expect(abs(points[0].x - seg.from.x) < 0.01 && abs(points[0].y - seg.from.y) < 0.01)
            #expect(abs(points[24].x - seg.to.x) < 0.01 && abs(points[24].y - seg.to.y) < 0.01)
            let c = HomeMark.center(from: seg.from, to: seg.to)
            for p in points {
                let r = ((p.x - c.x) * (p.x - c.x) + (p.y - c.y) * (p.y - c.y)).squareRoot()
                #expect(abs(r - HomeMark.radius) < 0.01)
            }
            // The short way: each segment is about a quarter of the circle, never the long way round.
            var length: CGFloat = 0
            for (a, b) in zip(points, points.dropFirst()) { length += ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot() }
            #expect(length < .pi * HomeMark.radius)
            // Its highest point is where the Mac's arc has it.
            let top = points.map(\.y).min() ?? 0
            #expect(abs(top - HomeMark.stroke / 2 - HomeMark.top(of: i)) < 0.5)
        }
        #expect(HomeMark.polyline(4).isEmpty)
        #expect(HomeMark.polyline(0, steps: 0).isEmpty)
    }

    @Test func theMarkSitsOverTheBarItsFootAGapAboveIt() {
        let bar = CGRect(x: 100, y: 300, width: 652, height: RiseLayout.barHeight)
        let f = HomeMark.frame(bar: bar)
        let s = HomeMark.width / 64
        #expect(f.width == HomeMark.width)
        #expect(f.height == 56 * s)
        #expect(f.maxY == bar.minY - HomeMark.gapToBar)
        #expect(abs(f.midX - (bar.midX + 4 * s)) < 0.001)
        #expect(HomeMark.shows(barTop: 200))
        #expect(!HomeMark.shows(barTop: RiseLayout.markAboveBar - 11))
    }

    @Test func theSegmentsTakeTheSpacesColourLighterTowardTheTop() {
        let blue = HomeMark.colors(accent: RGB(0.25, 0.43, 0.96))
        #expect(blue.count == HomeMark.segments.count)
        let lum = blue.map { 0.2126 * $0.r + 0.7152 * $0.g + 0.0722 * $0.b }
        #expect(zip(lum, lum.dropFirst()).allSatisfy { $0 < $1 })
        #expect(blue[0].b > blue[0].r)
        // A black space keeps a grey mark: no hue to push.
        for c in HomeMark.colors(accent: RGB(0.1, 0.1, 0.1)) {
            #expect(abs(c.r - c.g) < 0.001 && abs(c.g - c.b) < 0.001)
        }
    }
}
