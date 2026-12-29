import CraCore
import Foundation
import Testing

struct WindowsDownloadLandingTests {
    @Test func aLittleWindowOpensOnThePointerEvenOnAnotherMonitor() {
        let frame = CGRect(x: -1400, y: -50, width: 900, height: 630)
        let local = CGRect(origin: .zero, size: frame.size)
        for p in [CGPoint(x: -1200, y: 210), .init(x: 1800, y: -400), .init(x: -1800, y: 990)] {
            let a = LittleWindowGrowth.anchor(pointer: p, in: frame)
            for step in 0...32 {
                let r = LittleWindowGrowth.visibleRect(frame: frame, pointer: p, after: Double(step) / 120)
                #expect(local.insetBy(dx: -0.01, dy: -0.01).contains(r))
                #expect(r.insetBy(dx: -0.01, dy: -0.01).contains(CGPoint(x: a.x - frame.minX, y: a.y - frame.minY)))
            }
            #expect(LittleWindowGrowth.visibleRect(frame: frame, pointer: p, after: 0.25) == local)
        }
    }


    @Test func hiddenSidebarOffersAClickableTargetAtEitherBottomCorner() throws {
        let bounds = CGRect(x: 10, y: 72, width: 1200, height: 700)
        let left = try #require(DownloadLandingButton.topDown(page: bounds, right: false))
        let right = try #require(DownloadLandingButton.topDown(page: bounds, right: true))
        #expect(left.button.minX == 30 && right.button.maxX == 1190)
        #expect(left.button.maxY == 752 && right.button.maxY == 752)
        #expect(left.badge == CGPoint(x: 71, y: 710))
        #expect(right.badge == CGPoint(x: 1149, y: 710))
        #expect(DownloadLandingButton.topDown(page: .zero, right: true) == nil)
    }

    @Test func theLandingDoesNotDependOnTheFrameRate() {
        for (i, time) in DownloadLanding.times.enumerated() {
            let elapsed = time * DownloadLanding.duration
            #expect(abs(DownloadLanding.offset(after: elapsed, glyph: true) - Double(DownloadLanding.glyphOffsets[i])) < 0.0001)
            #expect(abs(DownloadLanding.offset(after: elapsed, glyph: false) - Double(DownloadLanding.offsets[i])) < 0.0001)
        }
        #expect(DownloadLanding.offset(after: 1, glyph: false) == 0)
        #expect(DownloadLandingButton.fraction(at: 0, landing: 0.5, reducedMotion: false) == 0)
        #expect(DownloadLandingButton.fraction(at: 0, landing: 0, reducedMotion: true) == 1)
        #expect(DownloadLandingButton.fraction(at: 1.9, landing: 0, reducedMotion: true) == 1)
        #expect(DownloadLandingButton.fraction(at: 2, landing: 0, reducedMotion: true) == 0)
        #expect(DownloadLandingButton.fraction(at: 2.5, landing: 0.5, reducedMotion: false) == 1)
        #expect(DownloadLandingButton.fraction(at: 2.8, landing: 0.5, reducedMotion: false) == 0)
    }
}
