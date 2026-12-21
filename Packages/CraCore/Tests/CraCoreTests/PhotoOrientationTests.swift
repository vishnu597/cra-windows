@testable import CraCore
import Foundation
import Testing

/// Photos taken with the camera on its side, turned upright (the home page's own picture on Windows).
struct PhotoOrientationTests {
    /// A JPEG's first bytes with a JFIF block, then an EXIF block whose one tag is the orientation.
    private func jpeg(_ orientation: UInt8, little: Bool = true) -> Data {
        let tiff: [UInt8] = little
            ? [0x49, 0x49, 42, 0, 8, 0, 0, 0, 1, 0, 0x12, 0x01, 3, 0, 1, 0, 0, 0, orientation, 0, 0, 0, 0, 0, 0, 0]
            : [0x4D, 0x4D, 0, 42, 0, 0, 0, 8, 0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0, 0, 0, 0, 0]
        let exif: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0, 0] + tiff
        return Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 1, 2, 0xFF, 0xE1, 0, UInt8(exif.count + 2)] + exif + [0xFF, 0xDA, 0, 2])
    }

    @Test func readsTheTagEitherWayRound() {
        for o in 1...8 {
            #expect(PhotoOrientation.read(jpeg(UInt8(o))) == o)
            #expect(PhotoOrientation.read(jpeg(UInt8(o), little: false)) == o)
        }
    }

    @Test func anythingItCantReadIsUpright() {
        #expect(PhotoOrientation.read(Data()) == 1)
        #expect(PhotoOrientation.read(Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0])) == 1)
        #expect(PhotoOrientation.read(jpeg(9)) == 1)
        #expect(PhotoOrientation.read(Data([0xFF, 0xD8, 0xFF, 0xDA, 0, 2, 1, 1])) == 1)
        // Cut off anywhere, it still answers.
        let whole = jpeg(6)
        for n in 0..<whole.count { #expect([1, 6].contains(PhotoOrientation.read(whole.prefix(n)))) }
    }

    @Test func turnsThePixelsUpright() {
        // Stored 3 × 2, read by its pixels' numbers.
        let stored: [UInt8] = (0..<6).flatMap { (n: Int) -> [UInt8] in [UInt8(n), 0, 0, 255] }
        func turned(_ o: Int) -> (Int, Int, [UInt8]) {
            let r = PhotoOrientation.upright(stored, width: 3, height: 2, orientation: o)
            return (r.width, r.height, stride(from: 0, to: r.pixels.count, by: 4).map { r.pixels[$0] })
        }
        #expect(turned(1) == (3, 2, [0, 1, 2, 3, 4, 5]))
        #expect(turned(2) == (3, 2, [2, 1, 0, 5, 4, 3]))
        #expect(turned(3) == (3, 2, [5, 4, 3, 2, 1, 0]))
        #expect(turned(4) == (3, 2, [3, 4, 5, 0, 1, 2]))
        #expect(turned(5) == (2, 3, [0, 3, 1, 4, 2, 5]))
        // 6, the usual portrait photo: a quarter turn clockwise.
        #expect(turned(6) == (2, 3, [3, 0, 4, 1, 5, 2]))
        #expect(turned(7) == (2, 3, [5, 2, 4, 1, 3, 0]))
        // 8: a quarter turn anticlockwise.
        #expect(turned(8) == (2, 3, [2, 5, 1, 4, 0, 3]))
        #expect(turned(0) == (3, 2, [0, 1, 2, 3, 4, 5]))
    }
}
