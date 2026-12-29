import CraCore
import Foundation
import Testing

struct WindowsSettingsFrameTests {
    let work = CGRect(x: -1750, y: -40, width: 1750, height: 916)
    let owner = CGRect(x: -1610, y: -12, width: 1540, height: 832)
    let normal = CGSize(width: 780, height: 558)

    @Test func noPreviousPositionOrDisconnectedDisplayCentersOverTheOwner() {
        let old = CGRect(x: 2350, y: 10, width: 900, height: 860)
        let first = SettingsWindowFrame.windows(owner: owner, work: work, opening: normal, scale: 1, last: nil, oldScale: 1)
        #expect(first.size == normal && first.midX == owner.midX && first.midY == owner.midY)
        let moved = SettingsWindowFrame.windows(owner: owner, work: work, opening: normal, scale: 1, last: old, oldScale: 1)
        #expect(moved.midX == owner.midX && work.contains(moved))
    }

    @Test func preservesVisibleOriginAndLimitsTallWindowsAcrossScalingChanges() {
        let last = CGRect(x: -1620, y: 15, width: 920, height: 686)
        let reopened = SettingsWindowFrame.windows(owner: owner, work: work, opening: normal, scale: 1, last: last, oldScale: 1)
        #expect(reopened == last)
        let scaled = SettingsWindowFrame.windows(owner: owner, work: work, opening: normal, scale: 1.5, last: last, oldScale: 1)
        #expect(scaled.width == 1380 && scaled.height == work.height)
        #expect(work.contains(scaled))
        let small = CGRect(x: 0, y: 0, width: 720, height: 500)
        let limited = SettingsWindowFrame.windows(owner: owner, work: small, opening: normal, scale: 2, last: last, oldScale: 1)
        #expect(limited == small)
    }
}
