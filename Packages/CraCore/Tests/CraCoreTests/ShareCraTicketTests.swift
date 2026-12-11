import CraCore
import Foundation
import Testing

struct ShareCraTicketTests {
    @Test func outlineIsZigzagTopAndBottomWithStraightSides() {
        let points = ShareCraTicket.outline(width: 18, height: 50, tooth: 9, depth: 4)
        #expect(points == [CGPoint(x: 0, y: 4), CGPoint(x: 4.5, y: 0), CGPoint(x: 9, y: 4), CGPoint(x: 13.5, y: 0), CGPoint(x: 18, y: 4),
                           CGPoint(x: 18, y: 46), CGPoint(x: 13.5, y: 50), CGPoint(x: 9, y: 46), CGPoint(x: 4.5, y: 50), CGPoint(x: 0, y: 46)])
    }

    @Test func theTicketsTeethFitItsWidth() {
        // 340 / 9 rounds to 38 teeth, each 340 / 38 wide, so the last ends on the right edge.
        let points = ShareCraTicket.outline(width: 340, height: 200)
        #expect(points.count == 2 + 4 * 38)
        #expect(abs(points[2 * 38].x - 340) < 1e-9 && points[2 * 38].y == 4)
        #expect(points.allSatisfy { $0.x >= 0 && $0.x <= 340 + 1e-9 && $0.y >= 0 && $0.y <= 200 })
        #expect(ShareCraTicket.outline(width: 340, height: 6).isEmpty, "too short for its teeth")
    }

    @Test func theBandsFootIsTornAsTheTickets() {
        let band = ShareCraTicket.band(width: 18, height: 50, top: 40, tooth: 9, depth: 4)
        #expect(band == [CGPoint(x: 0, y: 40), CGPoint(x: 18, y: 40), CGPoint(x: 18, y: 46), CGPoint(x: 13.5, y: 50), CGPoint(x: 9, y: 46),
                         CGPoint(x: 4.5, y: 50), CGPoint(x: 0, y: 46)])
    }

    @Test func copyLinkSaysCopied() {
        #expect(ShareCraTicket.buttonTitle(copied: false) == "COPY LINK")
        #expect(ShareCraTicket.buttonTitle(copied: true) == "COPIED!")
        #expect(ShareCraTicket.green == .init(r: 0x4f, g: 0xbe, b: 0x7e))
    }
}
