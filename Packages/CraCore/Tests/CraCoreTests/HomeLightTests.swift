@testable import CraCore
import Foundation
import Testing

/// The home page's first-time light, drawn as pixels.
struct HomeLightTests {
    private let blue = RGB(0.25, 0.43, 0.96)

    private func alpha(_ p: [UInt8], _ x: Int, _ y: Int, width: Int) -> Int { Int(p[(y * width + x) * 4 + 3]) }

    private func isPremultiplied(_ p: [UInt8]) -> Bool {
        stride(from: 0, to: p.count, by: 4).allSatisfy { p[$0] <= p[$0 + 3] && p[$0 + 1] <= p[$0 + 3] && p[$0 + 2] <= p[$0 + 3] }
    }

    @Test func coloursGoThroughOKLabAndBack() {
        for c in [RGB.white, .black, blue, RGB(0.9, 0.2, 0.1)] {
            let back = HomeLight.rgb(HomeLight.oklab(c))
            #expect(abs(back.r - c.r) < 0.002 && abs(back.g - c.g) < 0.002 && abs(back.b - c.b) < 0.002)
        }
        // A dark space's light is still a light one; no colours take Cra's own.
        let dark = HomeLight.colors(palette: [RGB(0.05, 0.05, 0.2)])[0]
        #expect(max(dark.r, dark.g, dark.b) >= 0.67)
        #expect(HomeLight.colors(palette: []).count == 1)
    }

    @Test func theWashClimbsAsAFaintTintAndGoes() throws {
        let wash = HomeLight.Wash(width: 1200, height: 800, colors: [blue])
        #expect(wash.width == 100 && wash.height == 67)
        let start = try #require(wash.frame(at: 0))
        #expect(start.allSatisfy { $0 == 0 })
        let mid = try #require(wash.frame(at: 0.7))
        #expect(mid.count == 100 * 67 * 4)
        #expect(isPremultiplied(mid))
        // A tenth at most, strongest inside the page, clear at its corners.
        let most = (0..<(100 * 67)).map { Int(mid[$0 * 4 + 3]) }.max() ?? 0
        #expect(most > 8 && most <= 26)
        #expect(alpha(mid, 0, 0, width: 100) == 0 && alpha(mid, 99, 66, width: 100) == 0)
        // It takes the space's colour.
        let i = (40 * 100 + 50) * 4
        #expect(mid[i] > mid[i + 2])
        #expect(wash.frame(at: HomeLight.seconds) == nil)
    }

    @Test func theBarsLightRunsFromTheBottomToTheTop() throws {
        let halo = HomeLight.Halo(barWidth: 652, barHeight: 117, colors: [blue], dark: false)
        #expect(halo.width == 752 && halo.height == 217)
        let bottom = 217 - 50, top = 50
        func lit(_ p: [UInt8], _ y: Int) -> Int { (y - 3...y + 3).map { alpha(p, 376, $0, width: 752) }.max() ?? 0 }
        let early = try #require(halo.frame(at: 0.23))
        #expect(isPremultiplied(early))
        #expect(lit(early, bottom) > 60)
        #expect(lit(early, top) == 0)
        let late = try #require(halo.frame(at: 0.65))
        #expect(lit(late, top) > 60)
        #expect(lit(late, bottom) == 0)
        // Nothing is drawn under the middle of the bar, or out at the picture's edge.
        #expect(alpha(late, 376, 108, width: 752) == 0)
        #expect((0..<752).allSatisfy { alpha(late, $0, 0, width: 752) == 0 })
        #expect(halo.frame(at: 1.8) == nil)
        // On a dark page the line is fainter.
        let night = try #require(HomeLight.Halo(barWidth: 652, barHeight: 117, colors: [blue], dark: true).frame(at: 0.65))
        #expect(lit(night, top) < lit(late, top))
    }

    @Test func theFlickerStaysInRange() {
        for i in 0..<400 {
            let n = HomeLight.simplex(Double(i) * 0.17 - 30, Double(i % 7) * 0.3, Double(i) * 0.05)
            #expect(abs(n) < 1.5)
        }
    }
}
