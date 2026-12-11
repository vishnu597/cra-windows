#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Share Cra with a Friend's ticket (Arc's "Share Arc with a friend" sheet, the Mac's ShareCraSheet): its colours, size
/// and torn edges, for a window that draws it itself (Windows).
public enum ShareCraTicket {
    /// sRGB bytes.
    public struct RGB: Equatable, Sendable {
        public let r: UInt8, g: UInt8, b: UInt8
        public init(r: UInt8, g: UInt8, b: UInt8) {
            self.r = r
            self.g = g
            self.b = b
        }
    }

    /// The sheet behind the ticket (#1c1c1f) and the ticket (#213031), as the Mac's.
    public static let sheet = RGB(r: 28, g: 28, b: 31)
    public static let ticket = RGB(r: 33, g: 48, b: 51)
    /// The member card's green (#4fbe7e): the ticket's outline and its COPY LINK button.
    public static let green = RGB(r: 0x4f, g: 0xbe, b: 0x7e)
    /// The sheet is 470 wide, the ticket 340.
    public static let sheetWidth = 470.0
    public static let width = 340.0
    /// How long COPY LINK reads COPIED! after a click.
    public static let copiedSeconds = 2.0
    public static func buttonTitle(copied: Bool) -> String { copied ? "COPIED!" : "COPY LINK" }

    /// The outline of a ticket `width` × `height`: straight sides and a zigzag across the top and the bottom, teeth about
    /// `tooth` wide and `depth` deep (the Mac's TicketEdges). Clockwise from the top left; the path closes back to it.
    public static func outline(width: Double, height: Double, tooth: Double = 9, depth: Double = 4) -> [CGPoint] {
        guard width > 0, height > 2 * depth else { return [] }
        let n = max(1, Int((width / tooth).rounded()))
        // Each place from the whole width, not a sum of tooth widths, so the teeth end on the edges exactly.
        func at(_ teeth: Double) -> Double { width * teeth / Double(n) }
        var points = [CGPoint(x: 0, y: depth)]
        for i in 0..<n {
            points.append(CGPoint(x: at(Double(i) + 0.5), y: 0))
            points.append(CGPoint(x: at(Double(i + 1)), y: depth))
        }
        points.append(CGPoint(x: width, y: height - depth))
        for i in 0..<n {
            points.append(CGPoint(x: at(Double(n - i) - 0.5), y: height))
            points.append(CGPoint(x: at(Double(n - i - 1)), y: height - depth))
        }
        return points
    }

    /// The COPY LINK band at the ticket's foot: from `top` down, its bottom torn as the ticket's (the Mac clips the band
    /// to the ticket's shape).
    public static func band(width: Double, height: Double, top: Double, tooth: Double = 9, depth: Double = 4) -> [CGPoint] {
        let edge = Self.outline(width: width, height: height, tooth: tooth, depth: depth)
        guard !edge.isEmpty, top < height - depth else { return [] }
        // The outline's right side ends at (width, height - depth); the bottom teeth follow it.
        let foot = edge.count / 2
        return [CGPoint(x: 0, y: top), CGPoint(x: width, y: top)] + edge[foot...]
    }
}
