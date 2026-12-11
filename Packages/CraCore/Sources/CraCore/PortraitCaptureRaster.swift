#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Capture in Portrait Mode drawn without a graphics library (#1295, Windows): the same picture the Mac's
/// PortraitCaptureRenderer draws with AppKit (the background, the glass ring with its rim, the page in its rounded
/// corners, the watermark), pixel by pixel into straight RGBA, for PNGFile to encode. `scale` shrinks the whole
/// canvas: 1 is Arc's 5088 px wide image, a small one is the popover's preview.
public enum PortraitCaptureRaster {
    /// Straight (not premultiplied) RGBA, top-down, `width * 4` bytes a row.
    public struct Image: Equatable, Sendable {
        public var width: Int
        public var height: Int
        public var rgba: [UInt8]

        public init(width: Int, height: Int, rgba: [UInt8]) {
            self.width = width
            self.height = height
            self.rgba = rgba
        }

        /// The pixel at (x, y), clamped to the edges, as 0…1 components.
        func pixel(_ x: Int, _ y: Int) -> (Double, Double, Double, Double) {
            let cx = min(max(x, 0), width - 1), cy = min(max(y, 0), height - 1)
            let i = (cy * width + cx) * 4
            return (Double(rgba[i]) / 255, Double(rgba[i + 1]) / 255, Double(rgba[i + 2]) / 255, Double(rgba[i + 3]) / 255)
        }

        /// Shrunk by a whole factor, each pixel the average of the block it covers, so that a sample of fewer than
        /// half its pixels (the preview's page) still sees all of them; as it is when `factor` < 2.
        public func shrunk(by factor: Int) -> Image {
            guard factor >= 2, width >= factor, height >= factor else { return self }
            let w = width / factor, h = height / factor
            var out = [UInt8](repeating: 0, count: w * h * 4)
            let n = factor * factor
            for y in 0..<h {
                for x in 0..<w {
                    var sum = (0, 0, 0, 0)
                    for dy in 0..<factor {
                        var i = ((y * factor + dy) * width + x * factor) * 4
                        for _ in 0..<factor {
                            sum.0 += Int(rgba[i]); sum.1 += Int(rgba[i + 1]); sum.2 += Int(rgba[i + 2]); sum.3 += Int(rgba[i + 3])
                            i += 4
                        }
                    }
                    let o = (y * w + x) * 4
                    out[o] = UInt8(sum.0 / n); out[o + 1] = UInt8(sum.1 / n); out[o + 2] = UInt8(sum.2 / n); out[o + 3] = UInt8(sum.3 / n)
                }
            }
            return Image(width: w, height: h, rgba: out)
        }

        /// Bilinear sample at a point in this image's pixels (centres at +0.5).
        func sample(_ x: Double, _ y: Double) -> (Double, Double, Double, Double) {
            let fx = x - 0.5, fy = y - 0.5
            let x0 = Int(fx.rounded(.down)), y0 = Int(fy.rounded(.down))
            let tx = fx - Double(x0), ty = fy - Double(y0)
            let a = pixel(x0, y0), b = pixel(x0 + 1, y0), c = pixel(x0, y0 + 1), d = pixel(x0 + 1, y0 + 1)
            func mix(_ p: Double, _ q: Double, _ r: Double, _ s: Double) -> Double {
                (p * (1 - tx) + q * tx) * (1 - ty) + (r * (1 - tx) + s * tx) * ty
            }
            return (mix(a.0, b.0, c.0, d.0), mix(a.1, b.1, c.1, d.1), mix(a.2, b.2, c.2, d.2), mix(a.3, b.3, c.3, d.3))
        }
    }

    /// How much of the pixel centred at (x, y) lies inside a rounded rect: 1 inside, 0 outside, the edge smoothed
    /// over a pixel.
    static func coverage(_ x: Double, _ y: Double, in rect: CGRect, radius: Double) -> Double {
        let minX = Double(rect.minX), minY = Double(rect.minY), maxX = Double(rect.maxX), maxY = Double(rect.maxY)
        let r = max(0, min(radius, (maxX - minX) / 2, (maxY - minY) / 2))
        let cx = min(max(x, minX + r), maxX - r), cy = min(max(y, minY + r), maxY - r)
        let dx = x - cx, dy = y - cy
        // Signed distance: outside the corner circles and the straight edges.
        let outside: Double
        if dx != 0 || dy != 0, (x < minX + r || x > maxX - r), (y < minY + r || y > maxY - r) {
            outside = (dx * dx + dy * dy).squareRoot() - r
        } else {
            outside = max(minX - x, x - maxX, minY - y, y - maxY)
        }
        return min(1, max(0, 0.5 - outside))
    }

    /// The copied image at Arc's size (5088 px wide; a smaller `scale` shrinks all of it): `page` framed as
    /// `PortraitCapture.layout` says, on the background `choices` pick (the site's colour, the slider's or
    /// `wallpaper`), with `watermark` (white on clear, see `watermark(mark:text:height:)`) under it unless the
    /// choices hide it. Seconds at full size: run it off the main thread.
    public static func render(page: Image, siteColor: PortraitCapture.RGB?, choices: PortraitCapture.Choices,
                              wallpaper: Image?, watermark: Image?, scale: Double = 1) -> Image {
        let aspect = watermark.map { CGFloat(Double($0.width) / Double(max($0.height, 1))) }
        let layout = PortraitCapture.layout(page: CGSize(width: CGFloat(Double(page.width)), height: CGFloat(Double(page.height))),
                                            watermarkAspect: choices.hidesWatermark ? nil : aspect)
        func scaled(_ r: CGRect) -> CGRect {
            CGRect(x: CGFloat(Double(r.minX) * scale), y: CGFloat(Double(r.minY) * scale),
                   width: CGFloat(Double(r.width) * scale), height: CGFloat(Double(r.height) * scale))
        }
        let width = max(1, Int((Double(layout.canvas.width) * scale).rounded()))
        let height = max(1, Int((Double(layout.canvas.height) * scale).rounded()))
        return compose(width: width, height: height, page: page, pageRect: scaled(layout.page),
                       frameWidth: Double(PortraitCapture.frameWidth) * scale, rim: max(Double(PortraitCapture.rimWidth) * scale, 0.5),
                       outerRadius: Double(PortraitCapture.frameRadius) * scale, pageRadius: Double(PortraitCapture.pageRadius) * scale,
                       siteColor: siteColor, choices: choices, wallpaper: wallpaper,
                       watermark: choices.hidesWatermark ? nil : watermark.flatMap { w in layout.watermark.map { (w, scaled($0)) } })
    }

    /// The popover's preview (`PortraitCapture.Popover.preview`, `pixelScale` pixels a point): the page at its
    /// preview size in a 2 pt ring, on the same background, without the watermark (its switch says it), the
    /// corners rounded to clear.
    public static func preview(page: Image, siteColor: PortraitCapture.RGB?, choices: PortraitCapture.Choices,
                               wallpaper: Image?, pixelScale: Double) -> Image {
        typealias L = PortraitCapture.Popover
        let width = max(1, Int((Double(L.preview.width) * pixelScale).rounded()))
        let height = max(1, Int((Double(L.preview.height) * pixelScale).rounded()))
        let local = L.pageRect(for: CGSize(width: CGFloat(Double(page.width)), height: CGFloat(Double(page.height))))
        let pageRect = CGRect(x: CGFloat(Double(local.minX - L.preview.minX) * pixelScale), y: CGFloat(Double(local.minY - L.preview.minY) * pixelScale),
                              width: CGFloat(Double(local.width) * pixelScale), height: CGFloat(Double(local.height) * pixelScale))
        let small = page.shrunk(by: Int(Double(page.width) / max(1, Double(pageRect.width))))
        var image = compose(width: width, height: height, page: small, pageRect: pageRect, frameWidth: Double(L.previewFrame) * pixelScale,
                            rim: 0.5 * pixelScale, outerRadius: 3.5 * pixelScale, pageRadius: 2 * pixelScale,
                            siteColor: siteColor, choices: choices, wallpaper: wallpaper, watermark: nil)
        let all = CGRect(x: 0, y: 0, width: CGFloat(Double(width)), height: CGFloat(Double(height)))
        let radius = Double(L.previewRadius) * pixelScale
        for y in 0..<height {
            for x in 0..<width {
                let c = coverage(Double(x) + 0.5, Double(y) + 0.5, in: all, radius: radius)
                if c < 1 { image.rgba[(y * width + x) * 4 + 3] = UInt8((c * 255).rounded()) }
            }
        }
        return image
    }

    /// "Captured with Cra" as the Mac draws it (ArcCaptureWatermark's shape): Cra's mark in a square as tall as
    /// the image, then the words 8/32 of that further on, centred on the line, all white at the coverage of
    /// `mark` and `text` (their alpha; any colour). `text` is the words drawn for this `height`.
    public static func watermark(mark: Image?, text: Image, height: Int) -> Image {
        let gap = Int((Double(height) * 40 / 32).rounded())
        let width = gap + text.width + 1
        var out = [UInt8](repeating: 0, count: width * height * 4)
        func put(_ x: Int, _ y: Int, _ a: Double) {
            guard x >= 0, x < width, y >= 0, y < height, a > 0 else { return }
            let i = (y * width + x) * 4
            let alpha = max(Double(out[i + 3]) / 255, min(1, a))
            (out[i], out[i + 1], out[i + 2], out[i + 3]) = (255, 255, 255, UInt8((alpha * 255).rounded()))
        }
        if let mark, mark.width > 0, mark.height > 0 {
            for y in 0..<height {
                for x in 0..<height {
                    let s = mark.sample((Double(x) + 0.5) * Double(mark.width) / Double(height), (Double(y) + 0.5) * Double(mark.height) / Double(height))
                    put(x, y, s.3)
                }
            }
        }
        let top = (height - text.height) / 2
        for y in 0..<text.height {
            for x in 0..<text.width {
                put(gap + x, top + y, Double(text.rgba[(y * text.width + x) * 4 + 3]) / 255)
            }
        }
        return Image(width: width, height: height, rgba: out)
    }

    /// Draws one picture: the background over `width` × `height`, the glass ring `frameWidth` round `pageRect`
    /// with its rim, the page in its rounded corners, and the watermark in its rect.
    static func compose(width: Int, height: Int, page: Image, pageRect: CGRect, frameWidth: Double, rim: Double,
                        outerRadius: Double, pageRadius: Double, siteColor: PortraitCapture.RGB?, choices: PortraitCapture.Choices,
                        wallpaper: Image?, watermark: (Image, CGRect)?) -> Image {
        let frame = pageRect.insetBy(dx: CGFloat(-frameWidth), dy: CGFloat(-frameWidth))
        let inner = frame.insetBy(dx: CGFloat(rim), dy: CGFloat(rim))
        let frameAlpha = Double(PortraitCapture.frameAlpha), rimAlpha = Double(PortraitCapture.rimAlpha)
        let markAlpha = Double(PortraitCapture.watermarkAlpha)

        // The background: the wallpaper filling the canvas, centred, or the colour's gradient 12° below the horizontal.
        let useWallpaper = choices.background == .wallpaper && (wallpaper?.width ?? 0) > 0 && (wallpaper?.height ?? 0) > 0
        let base = choices.background == .color ? PortraitCapture.sliderColor(at: choices.colorPosition)
            : siteColor ?? PortraitCapture.sliderColor(at: choices.colorPosition)
        let g = PortraitCapture.gradient(for: base)
        let angle = PortraitCapture.gradientAngle * .pi / 180
        let cosA = cos(angle), sinA = sin(angle)
        let length = Double(width) * cosA + Double(height) * sinA
        var wallScale = 1.0, wallX = 0.0, wallY = 0.0
        if useWallpaper, let w = wallpaper {
            wallScale = max(Double(width) / Double(w.width), Double(height) / Double(w.height))
            wallX = (Double(width) - Double(w.width) * wallScale) / 2
            wallY = (Double(height) - Double(w.height) * wallScale) / 2
        }
        let pageScaleX = Double(pageRect.width) / Double(max(page.width, 1)), pageScaleY = Double(pageRect.height) / Double(max(page.height, 1))
        let pageMinX = Double(pageRect.minX), pageMinY = Double(pageRect.minY)

        var out = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let py = Double(y) + 0.5
            for x in 0..<width {
                let px = Double(x) + 0.5
                var r: Double, gr: Double, b: Double
                if useWallpaper, let w = wallpaper {
                    let s = w.sample((px - wallX) / wallScale, (py - wallY) / wallScale)
                    (r, gr, b) = (s.0, s.1, s.2)
                } else {
                    let t = min(1, max(0, (px * cosA + py * sinA) / length))
                    r = g.leading.r + (g.trailing.r - g.leading.r) * t
                    gr = g.leading.g + (g.trailing.g - g.leading.g) * t
                    b = g.leading.b + (g.trailing.b - g.leading.b) * t
                }
                func over(_ sr: Double, _ sg: Double, _ sb: Double, _ a: Double) {
                    guard a > 0 else { return }
                    r = sr * a + r * (1 - a)
                    gr = sg * a + gr * (1 - a)
                    b = sb * a + b * (1 - a)
                }
                let inFrame = coverage(px, py, in: frame, radius: outerRadius)
                if inFrame > 0 {
                    // The frosted ring, then its brighter rim along the outer edge, then the page.
                    over(1, 1, 1, frameAlpha * inFrame)
                    let rimCover = inFrame - coverage(px, py, in: inner, radius: max(0, outerRadius - rim))
                    if rimCover > 0 { over(1, 1, 1, rimAlpha * rimCover) }
                    let inPage = coverage(px, py, in: pageRect, radius: pageRadius)
                    if inPage > 0 {
                        let s = page.sample((px - pageMinX) / pageScaleX, (py - pageMinY) / pageScaleY)
                        over(s.0, s.1, s.2, s.3 * inPage)
                    }
                }
                if let mark = watermark?.0, let rect = watermark?.1, px >= Double(rect.minX), px < Double(rect.maxX), py >= Double(rect.minY), py < Double(rect.maxY) {
                    let s = mark.sample((px - Double(rect.minX)) * Double(mark.width) / Double(rect.width),
                                        (py - Double(rect.minY)) * Double(mark.height) / Double(rect.height))
                    over(s.0, s.1, s.2, s.3 * markAlpha)
                }
                let i = (y * width + x) * 4
                out[i] = UInt8(min(255, max(0, (r * 255).rounded())))
                out[i + 1] = UInt8(min(255, max(0, (gr * 255).rounded())))
                out[i + 2] = UInt8(min(255, max(0, (b * 255).rounded())))
            }
        }
        return Image(width: width, height: height, rgba: out)
    }
}
