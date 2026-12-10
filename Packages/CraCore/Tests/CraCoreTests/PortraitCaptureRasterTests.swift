import CraCore
import Foundation
import Testing

/// Capture in Portrait Mode drawn by CraCore's own rasteriser (Windows, #1295): the same layout and colours as the
/// Mac's AppKit drawing, checked at a small scale.
struct PortraitCaptureRasterTests {
    /// A page all one colour.
    static func page(_ r: UInt8, _ g: UInt8, _ b: UInt8, width: Int = 160, height: Int = 100) -> PortraitCaptureRaster.Image {
        PortraitCaptureRaster.Image(width: width, height: height, rgba: Array([r, g, b, 255].repeated(width * height)))
    }

    static func pixel(_ image: PortraitCaptureRaster.Image, _ x: Int, _ y: Int) -> [Int] {
        let i = (y * image.width + x) * 4
        return image.rgba[i..<i + 3].map(Int.init)
    }

    @Test
    func thePageSitsFramedOnTheSitesGradient() {
        let site = PortraitCapture.RGB(bytes: 31, 111, 235)
        let scale = 0.2
        let image = PortraitCaptureRaster.render(page: Self.page(10, 200, 30), siteColor: site, choices: PortraitCapture.Choices(),
                                                 wallpaper: nil, watermark: nil, scale: scale)
        let layout = PortraitCapture.layout(page: CGSize(width: 160, height: 100), watermarkAspect: nil)
        #expect(image.width == Int((Double(layout.canvas.width) * scale).rounded()))
        #expect(image.height == Int((Double(layout.canvas.height) * scale).rounded()))
        // The top left corner is the gradient's leading end; the far right is nearer its trailing end.
        let g = PortraitCapture.gradient(for: site)
        let corner = Self.pixel(image, 0, 0)
        for (got, want) in zip(corner, g.leading.bytes) { #expect(abs(got - want) <= 3) }
        // The page's middle is the page.
        #expect(Self.pixel(image, image.width / 2, image.height / 2) == [10, 200, 30])
        // The glass ring, between the page and the margin, is the background lightened.
        let ringY = image.height / 2, ringX = Int((Double(layout.page.minX) - 8) * scale)
        let ring = Self.pixel(image, ringX, ringY), outside = Self.pixel(image, Int(Double(layout.frame.minX) * scale) - 3, ringY)
        #expect(ring.reduce(0, +) > outside.reduce(0, +))
    }

    @Test
    func theSliderAndTheWallpaperChangeTheBackground() {
        var choices = PortraitCapture.Choices(background: .color, colorPosition: 0.6)
        let colored = PortraitCaptureRaster.render(page: Self.page(0, 0, 0), siteColor: nil, choices: choices, wallpaper: nil, watermark: nil, scale: 0.04)
        let leading = PortraitCapture.gradient(for: PortraitCapture.sliderColor(at: 0.6)).leading.bytes
        for (got, want) in zip(Self.pixel(colored, 0, 0), leading) { #expect(abs(got - want) <= 3) }
        choices.background = .wallpaper
        let wall = PortraitCaptureRaster.render(page: Self.page(0, 0, 0), siteColor: nil, choices: choices,
                                                wallpaper: Self.page(200, 100, 50, width: 8, height: 8), watermark: nil, scale: 0.04)
        #expect(Self.pixel(wall, 0, 0) == [200, 100, 50])
        // No wallpaper to be had: the colour stands in.
        let none = PortraitCaptureRaster.render(page: Self.page(0, 0, 0), siteColor: nil, choices: choices, wallpaper: nil, watermark: nil, scale: 0.04)
        #expect(Self.pixel(none, 0, 0) == Self.pixel(colored, 0, 0))
    }

    @Test
    func theWatermarkGoesUnderThePageUnlessHidden() {
        let mark = PortraitCaptureRaster.Image(width: 80, height: 10, rgba: Array([255, 255, 255, 255].repeated(800)))
        let page = Self.page(0, 0, 0)
        let shown = PortraitCaptureRaster.render(page: page, siteColor: PortraitCapture.RGB(0.2, 0.2, 0.2), choices: PortraitCapture.Choices(),
                                                 wallpaper: nil, watermark: mark, scale: 0.05)
        let hidden = PortraitCaptureRaster.render(page: page, siteColor: PortraitCapture.RGB(0.2, 0.2, 0.2),
                                                  choices: PortraitCapture.Choices(hidesWatermark: true), wallpaper: nil, watermark: mark, scale: 0.05)
        let layout = PortraitCapture.layout(page: CGSize(width: 160, height: 100), watermarkAspect: 8)
        let spot = layout.watermark!
        let x = Int(Double(spot.midX) * 0.05), y = Int(Double(spot.midY) * 0.05)
        #expect(Self.pixel(shown, x, y).reduce(0, +) > Self.pixel(hidden, x, y).reduce(0, +) + 200)
    }

    @Test
    func thePreviewIsThePopoversBoxWithRoundCorners() {
        let image = PortraitCaptureRaster.preview(page: Self.page(10, 200, 30, width: 1400, height: 735), siteColor: PortraitCapture.RGB(0.1, 0.4, 0.9),
                                                  choices: PortraitCapture.Choices(), wallpaper: nil, pixelScale: 2)
        #expect(image.width == 480 && image.height == 256)
        // The corners are clear, the middle is the page and the edge's middle the background.
        #expect(image.rgba[3] == 0)
        #expect(Self.pixel(image, 240, 128) == [10, 200, 30])
        #expect(image.rgba[(128 * 480 + 2) * 4 + 3] == 255)
        #expect(Self.pixel(image, 2, 128) != [10, 200, 30])
    }

    @Test
    func theWatermarkIsTheMarkThenTheWordsInWhite() {
        let mark = PortraitCaptureRaster.Image(width: 4, height: 4, rgba: Array([0, 0, 0, 255].repeated(16)))
        let text = PortraitCaptureRaster.Image(width: 50, height: 20, rgba: Array([0, 0, 0, 128].repeated(1000)))
        let w = PortraitCaptureRaster.watermark(mark: mark, text: text, height: 32)
        #expect(w.width == 40 + 50 + 1 && w.height == 32)
        // The mark fills its square in white; the gap is clear; the words keep their coverage, in white.
        #expect(Array(w.rgba[0..<4]) == [255, 255, 255, 255])
        #expect(w.rgba[(16 * w.width + 36) * 4 + 3] == 0)
        let i = (16 * w.width + 60) * 4
        #expect(Array(w.rgba[i..<i + 4]) == [255, 255, 255, 128])
    }

    @Test
    func windowsOffersItInTheCommandBarWithoutAKey() {
        let action = KeyBindingDefaults.windows.first { $0.id == "capturePortrait" }
        #expect(action?.inCommandBar == true && action?.shortcuts.isEmpty == true)
    }

    @Test
    func aShrunkPageAveragesItsBlocks() {
        let rgba: [UInt8] = [0, 0, 0, 255, 200, 100, 40, 255, 0, 0, 0, 255, 200, 100, 40, 255]
        let small = PortraitCaptureRaster.Image(width: 2, height: 2, rgba: rgba).shrunk(by: 2)
        #expect(small.width == 1 && small.rgba == [100, 50, 20, 255])
    }
}

private extension Array {
    func repeated(_ times: Int) -> [Element] { Array((0..<times).map { _ in self }.joined()) }
}
