import Foundation

/// A photo's EXIF orientation: which way up its camera was held. Image decoders that hand over the pixels as stored
/// (Windows' WIC) leave a portrait photo lying on its side; the Mac's ImageIO turns it itself.
public enum PhotoOrientation {
    /// The orientation (1...8, 1 upright) a JPEG's EXIF block gives; 1 for anything else, or a block that can't be read.
    public static func read(_ data: Data) -> Int {
        // The EXIF block comes before the picture: the first 256 KB hold it, whatever the photo's size.
        let b = [UInt8](data.prefix(256 * 1024))
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { return 1 }
        var i = 2
        while i + 4 <= b.count, b[i] == 0xFF {
            let marker = b[i + 1]
            if marker == 0xFF { i += 1; continue }  // padding before a marker
            // The picture itself: no EXIF after it.
            if marker == 0xDA || marker == 0xD9 { return 1 }
            let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
            guard length >= 2 else { return 1 }
            let start = i + 4, end = min(b.count, i + 2 + length)
            if marker == 0xE1, end - start > 14, Array(b[start..<start + 6]) == [0x45, 0x78, 0x69, 0x66, 0, 0] {
                return tiffOrientation(b[(start + 6)..<end]) ?? 1
            }
            i += 2 + length
        }
        return 1
    }

    /// The orientation tag of a TIFF block's first directory.
    private static func tiffOrientation(_ slice: ArraySlice<UInt8>) -> Int? {
        let t = Array(slice)
        let little: Bool
        switch (t[0], t[1]) {
        case (0x49, 0x49): little = true
        case (0x4D, 0x4D): little = false
        default: return nil
        }
        func u16(_ at: Int) -> Int? {
            guard at >= 0, at + 2 <= t.count else { return nil }
            return little ? Int(t[at]) | Int(t[at + 1]) << 8 : Int(t[at]) << 8 | Int(t[at + 1])
        }
        func u32(_ at: Int) -> Int? {
            guard let a = u16(at), let b = u16(at + 2) else { return nil }
            return little ? a | b << 16 : a << 16 | b
        }
        guard u16(2) == 42, let directory = u32(4), let count = u16(directory) else { return nil }
        for n in 0..<count {
            let entry = directory + 2 + n * 12
            guard let tag = u16(entry) else { return nil }
            if tag == 0x0112 {
                guard let v = u16(entry + 8), (1...8).contains(v) else { return nil }
                return v
            }
        }
        return nil
    }

    /// Four-byte pixels stored with `orientation`, turned upright; the same pixels for 1 or a value that isn't one.
    public static func upright(_ pixels: [UInt8], width: Int, height: Int, orientation: Int) -> (pixels: [UInt8], width: Int, height: Int) {
        guard (2...8).contains(orientation), width > 0, height > 0, pixels.count >= width * height * 4 else { return (pixels, width, height) }
        let turned = orientation >= 5
        let w = turned ? height : width, h = turned ? width : height
        // Where the upright picture's first pixel is stored, and how far apart its columns and rows are.
        let right = 4, down = width * 4
        let lastX = (width - 1) * right, lastY = (height - 1) * down
        let first: Int, column: Int, row: Int
        switch orientation {
        case 2: (first, column, row) = (lastX, -right, down)
        case 3: (first, column, row) = (lastX + lastY, -right, -down)
        case 4: (first, column, row) = (lastY, right, -down)
        case 5: (first, column, row) = (0, down, right)
        case 6: (first, column, row) = (lastY, -down, right)
        case 7: (first, column, row) = (lastX + lastY, -down, -right)
        default: (first, column, row) = (lastX, down, -right)
        }
        var out = [UInt8](repeating: 0, count: w * h * 4)
        pixels.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                var o = 0
                for y in 0..<h {
                    var s = first + y * row
                    for _ in 0..<w {
                        dst[o] = src[s]
                        dst[o + 1] = src[s + 1]
                        dst[o + 2] = src[s + 2]
                        dst[o + 3] = src[s + 3]
                        o += 4
                        s += column
                    }
                }
            }
        }
        return (out, w, h)
    }
}
