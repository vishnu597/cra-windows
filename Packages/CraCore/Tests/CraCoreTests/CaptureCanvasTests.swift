import CraCore
import Foundation
import Testing

struct CaptureCanvasTests {
    let size = CGSize(width: 112, height: 80)

    @Test func selectingAndCroppingInOriginalPixelsKeepsTheDrawing() throws {
        var canvas = CaptureCanvas(size: size)
        canvas.use(.rectangle)
        canvas.stroke([.init(12, 12), .init(50, 37)])
        let item = try #require(canvas.selected)
        #expect(item.outlined == true)
        #expect(canvas.drawing.hoveredShape(at: .init(17, 19), picked: [item.id], tool: .pointer) == nil)
        canvas.toggleOutline()
        canvas.tint(.darkBlue)
        #expect(canvas.selected?.outlined == false)
        #expect(canvas.selected?.shade == .darkBlue)
        canvas.use(.pointer, crop: true)
        canvas.stroke([.init(140, 42.4), .init(6.2, -10)])
        #expect(canvas.crop == CGRect(x: 6, y: 0, width: 106, height: 43))
        #expect(canvas.picked == nil)
        canvas.clearCrop()
        #expect(canvas.crop == nil)
        #expect(canvas.drawing.hoveredShape(at: .init(17, 19), picked: [], tool: .pointer) == item.id)
        canvas.select(at: .init(29, 28))
        canvas.stroke([.init(29, 28), .init(-1, -3)])
        #expect(canvas.selected?.frame == Easel.Rect(x: 0, y: 0, width: 38, height: 25))
        canvas.deleteSelection()
        #expect(canvas.drawing.items.isEmpty)
        canvas.undo()
        canvas.undo()
        #expect(canvas.drawing.items.first?.frame == item.frame)
        canvas.redo()
        #expect(canvas.drawing.items.first?.frame.x == 0)
    }

    @Test func aShortDragAndAMissedClickDoNotLoseTheLastCrop() {
        var canvas = CaptureCanvas(size: size)
        canvas.use(.pointer, crop: true)
        canvas.stroke([.init(1, 2), .init(44, 54)])
        let crop = canvas.crop
        canvas.use(.pointer, crop: true)
        canvas.stroke([.init(16, 14), .init(17, 44)])
        #expect(canvas.crop == crop)
        #expect(canvas.cropping)
        #expect(!canvas.history.canUndo)
    }

    typealias Image = CaptureRaster.Image
    private var paper: Image { Image(width: 112, height: 80, rgba: [UInt8](repeating: 255, count: 112 * 80 * 4)) }

    @Test func hoverSelectionAndCropHandlesAreNeverInAnExport() throws {
        var canvas = CaptureCanvas(size: size)
        canvas.use(.rectangle)
        canvas.stroke([.init(10, 10), .init(80, 50)])
        let selected = try #require(canvas.picked)
        let file = try #require(CaptureRaster.render(paper, canvas: canvas))
        let preview = try #require(CaptureRaster.render(paper, canvas: canvas, preview: true))
        #expect(preview.rgba != file.rgba)
        #expect(file.rgba[(25 * 112 + 30) * 4 + 1] == 255)
        #expect(file.rgba[(25 * 112 + 10) * 4 + 1] < 255)
        canvas.use(.pointer)
        let hover = try #require(CaptureRaster.render(paper, canvas: canvas, preview: true, hovered: selected))
        #expect(hover.rgba != file.rgba)
        let plain = try #require(CaptureRaster.render(paper, canvas: canvas, hovered: selected))
        #expect(plain.rgba == file.rgba)
        canvas.use(.pointer, crop: true)
        canvas.stroke([.init(12, 15), .init(70, 40)])
        let cropped = try #require(CaptureRaster.render(paper, canvas: canvas))
        #expect(cropped.width == 58 && cropped.height == 25)
        #expect(cropped.rgba.allSatisfy { $0 == 255 })
    }

    @Test func aFilledEllipseAndEachLineToolPaintTheirOwnPixels() throws {
        var canvas = CaptureCanvas(size: size)
        canvas.use(.ellipse)
        canvas.toggleOutline()
        canvas.stroke([.init(10, 10), .init(55, 50)])
        let ellipse = try #require(CaptureRaster.render(paper, canvas: canvas))
        let middle = ellipse.rgba[(30 * 112 + 32) * 4 + 1]
        #expect(middle > 0 && middle < 255)
        #expect(ellipse.rgba[(12 * 112 + 12) * 4 + 1] == 255)
        for tool in [Easel.Tool.arrow, .freehand] {
            canvas.use(tool)
            canvas.stroke([.init(78, 60), .init(17, 60)])
            let line = try #require(CaptureRaster.render(paper, canvas: canvas))
            #expect(line.rgba[(60 * 112 + 40) * 4 + 1] < 255)
            canvas.undo()
        }
    }

    @Test func picturePixelsAndAlphaAreSampledAtTheirCenters() throws {
        var canvas = CaptureCanvas(size: size)
        let item = Easel.Item(kind: .image(file: "test.png"), frame: .init(x: 0, y: 0, width: 2, height: 1))
        canvas.add(item)
        let png = Image(width: 2, height: 1, rgba: [0, 0, 0, 255, 255, 0, 0, 128])
        let out = try #require(CaptureRaster.render(paper, canvas: canvas, images: [item.id: png]))
        #expect(Array(out.rgba.prefix(8)) == [0, 0, 0, 255, 255, 127, 127, 255])
        #expect(CaptureRaster.render(Image(width: 1, height: 1, rgba: []), canvas: canvas) == nil)
    }

    @Test func readsPngDimensionsBeforeAllocatingTheFullImage() throws {
        let data = try #require(PNGFile.encode(rgba: paper.rgba, width: paper.width, height: paper.height))
        #expect(PageCapture.imageSize(data) == size)
        #expect(PageCapture.imageSize(Data(data.prefix(23))) == nil)
        var large = data
        large.replaceSubrange(16...23, with: [0, 0, 100, 0, 0, 0, 100, 0])
        #expect(PageCapture.imageSize(large) == nil)
    }

    @Test func independentSavesInOneSecondDoNotOverwriteEachOther() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let time = Date(timeIntervalSince1970: 600_000)
        let first = try PageCapture.save(Data([1]), in: folder, at: time)
        let second = try PageCapture.save(Data([2]), in: folder, at: time)
        #expect(first.lastPathComponent == PageCapture.fileName(at: time))
        #expect(second.lastPathComponent.hasSuffix(" 2.png"))
        #expect(try Data(contentsOf: first) == Data([1]))
        #expect(try Data(contentsOf: second) == Data([2]))
    }
}
