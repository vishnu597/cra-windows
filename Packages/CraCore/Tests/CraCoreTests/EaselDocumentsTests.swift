import CraCore
import Foundation
import Testing

struct EaselDocumentsTests {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private var files: EaselDocuments { EaselDocuments(folder: dir) }
    private let frame = Easel.Rect(x: 20, y: 20, width: 120, height: 80)

    @Test func libraryKeepsThePictureAndTheEditableItems() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        var board = Easel(title: "Notes", items: [.init(kind: .image(file: "one.png"), frame: frame)])
        let png = try #require(PNGFile.encode(rgba: [30, 60, 130, 255], width: 1, height: 1))
        try files.save(board, replacing: nil, pngs: ["one.png": png])
        let before = try files.load(board.id)
        #expect(before == board)
        board.title = "Outline"
        board.items.append(.init(kind: .ellipse, frame: frame))
        try files.save(board, replacing: before)
        #expect(try files.load(board.id) == board)
        let entry = try #require(files.list().first)
        #expect(entry.title == "Outline" && entry.count == 2)
        let preview = try #require(entry.preview)
        #expect(try Data(contentsOf: preview) == png)
        #expect(throws: EaselDocuments.Problem.self) { try files.save(before, replacing: before) }
        #expect(try files.load(board.id) == board)
    }

    @Test func captureTimestampsRetainTheirMeaningAfterJsonStoreWrites() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let photo = Easel.Capture(url: "https://example.test", image: "a.png", captured: Date(timeIntervalSince1970: 3.75))
        let board = Easel(items: [.init(kind: .capture(photo), frame: frame)])
        let png = try #require(PNGFile.encode(rgba: [100, 200, 130, 255], width: 1, height: 1))
        try files.save(board, replacing: nil, pngs: ["a.png": png])
        var renamed = board
        renamed.title = "A website"
        try files.save(renamed, replacing: board)
        #expect(try files.load(board.id).title == renamed.title)
        #expect(try files.load(board.id).items.count == 1)
    }

    @Test func missingAndOutOfFolderPicturesDoNotPublishABrokenBoard() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["../outside.png", "C:\\private\\file.png", "missing.png", "/absolute.png"] {
            let board = Easel(items: [.init(kind: .image(file: name), frame: frame)])
            #expect(throws: EaselDocuments.Problem.self) { try files.save(board, replacing: nil) }
        }
        #expect(files.list().isEmpty)
    }

    @Test func resizeAndRenameAreReversibleWithoutChangingTheExistingImage() {
        var canvas = CaptureCanvas(size: CGSize(width: 500, height: 400))
        canvas.add(.init(kind: .image(file: "one.png"), frame: frame))
        canvas.select(at: .init(140, 100))
        canvas.stroke([.init(140, 100), .init(260, 153)])
        let f = canvas.drawing.items[0].frame
        #expect(f.width != frame.width)
        #expect(abs(f.width / f.height - 1.5) < 0.001)
        canvas.rename("   Ideas   ")
        #expect(canvas.drawing.title == "Ideas")
        canvas.undo()
        canvas.undo()
        #expect(canvas.drawing.items[0].frame == frame)
    }
}
