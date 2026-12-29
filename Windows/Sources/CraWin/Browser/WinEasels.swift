import CraCore
import Foundation
import Observation
import WinAppSDK
import WinSDK
import WinUI

/// Library index shared by browser windows. The source files, pictures and previews
/// stay under Cra's data folder. Directory reads and image decoding happen off XAML.
@MainActor
@Observable
final class WinEasels {
    static let shared = WinEasels()
    let files = EaselDocuments(folder: WinPaths.supportDir.appendingPathComponent("Easels", isDirectory: true))
    private(set) var entries: [EaselDocuments.Entry] = []
    private(set) var revision = 0
    @ObservationIgnored private var covers: [UUID: WriteableBitmap] = [:]
    @ObservationIgnored private var generation = 0
    @ObservationIgnored weak var active: CaptureEditorWin?

    func cover(_ id: UUID) -> WriteableBitmap? { covers[id] }

    /// One confirmed shell operation for the document, its previous version and its pictures.
    /// Only a UUID from our Library can identify these paths.
    func recycle(_ entry: EaselDocuments.Entry) -> Bool {
        guard active?.boardID != entry.id, entries.contains(entry) else { return false }
        let stem = entry.id.uuidString
        let targets = [stem + ".json", stem + ".json.bak", stem].map { files.folder.appendingPathComponent($0) }
        let existing = targets.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard existing.first == targets.first else { return false }
        var paths: [UInt16] = []
        for url in existing {
            guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
                  let path = url.withUnsafeFileSystemRepresentation({ $0.map { String(cString: $0) } }) else { return false }
            paths.append(contentsOf: path.utf16)
            paths.append(0)
        }
        paths.append(0)
        return paths.withUnsafeBufferPointer { buffer in
            var operation = SHFILEOPSTRUCTW()
            operation.wFunc = UINT(3)
            operation.pFrom = buffer.baseAddress
            // Ask the shell to recycle. Leave its warning on if undo is unavailable.
            operation.fFlags = FILEOP_FLAGS(0x40)
            let result = SHFileOperationW(&operation)
            return result == 0 && existing.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    func reload() {
        guard let dispatcher = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil else { return }
        generation += 1
        let ticket = generation, source = files, queue = UncheckedSendable(value: dispatcher)
        let apply: @MainActor ([EaselDocuments.Entry], [UUID: Pixels]) -> Void = { [weak self] entries, tiles in
            guard let self, ticket == self.generation else { return }
            self.entries = entries
            self.covers = tiles.compactMapValues { $0.bitmap() }
            self.revision += 1
        }
        let done = UncheckedSendable(value: apply)
        DispatchQueue.global(qos: .utility).async {
            let entries = source.list()
            var tiles: [UUID: Pixels] = [:]
            for entry in entries.prefix(100) {
                if let cover = entry.preview, let png = try? Data(contentsOf: cover, options: .mappedIfSafe) {
                    tiles[entry.id] = Pixels.decode(png, side: 72)
                }
            }
            let images = tiles
            _ = try? queue.value.tryEnqueue { onMain { done.value(entries, images) } }
        }
    }
}

/// All pixels used by an open board. A picture is encoded once, before the first save
/// that needs it. Undo and redo only copy Easel values with file names and coordinates.
struct WinEaselPage: Sendable {
    typealias Image = CaptureRaster.Image
    static let size = CGSize(width: 1240, height: Easel.canvasHeight)
    let drawing: Easel
    let images: [UUID: Image]
    let background: Image

    static func load(_ id: UUID?, from files: EaselDocuments) throws -> WinEaselPage {
        let board = try id.map { try files.load($0) } ?? Easel()
        var images: [UUID: Image] = [:]
        for item in board.items {
            let pixels: Pixels?
            switch item.kind {
            case .image, .capture:
                guard let name = Easel.files(of: item).first else { throw EaselDocuments.Problem.unavailablePicture }
                let url = try files.picture(name, in: board.id)
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                pixels = Pixels.decode(data, fitting: 2048)
            case .text(let value, let size):
                pixels = Pixels.text(String(value.prefix(240)), size: max(8, min(128, size)), weight: 600)
            case .link:
                // Never quietly overwrite a kind this editor does not yet present.
                throw EaselDocuments.Problem.invalidDocument
            case .rectangle, .ellipse, .arrow, .freehand: continue
            }
            guard let pixels else { throw EaselDocuments.Problem.unavailablePicture }
            images[item.id] = Image(width: pixels.width, height: pixels.height,
                                    rgba: PNGFile.rgba(fromPremultipliedBGRA: pixels.bgra))
        }
        let width = Int(size.width), height = Int(size.height)
        let background = Image(width: width, height: height, rgba: [UInt8](repeating: 255, count: width * height * 4))
        return WinEaselPage(drawing: board, images: images, background: background)
    }

    static func save(_ board: Easel, previous: Easel?, images: [UUID: Image], to files: EaselDocuments) throws {
        var pngs: [String: Data] = [:]
        let existing = Set(previous?.items.flatMap(Easel.files) ?? [])
        for item in board.items {
            guard let name = Easel.files(of: item).first, !existing.contains(name) else { continue }
            let url = try files.picture(name, in: board.id)
            if FileManager.default.fileExists(atPath: url.path) { continue }
            guard let image = images[item.id], let png = PortraitCapturePopover.png(image) else {
                throw EaselDocuments.Problem.unavailablePicture
            }
            pngs[name] = png
        }
        try files.save(board, replacing: previous, pngs: pngs)
    }

    /// Send a flattened copy of this export only. Never put the unselected pixels or
    /// a private page's address in the document.
    static func send(_ png: Data, to id: UUID?, in files: EaselDocuments) throws -> UUID {
        let before = try id.map { try files.load($0) }
        var board = before ?? Easel()
        guard let pixels = PageCapture.imageSize(png) else { throw EaselDocuments.Problem.unavailablePicture }
        let scale = min(1, 880 / Double(pixels.width), 920 / Double(pixels.height))
        let width = Double(pixels.width) * scale, height = Double(pixels.height) * scale
        let below = board.items.map { $0.frame.y + $0.frame.height }.max() ?? 0
        let top = min(Double(size.height) - height - 20, below + 28)
        let frame = Easel.Rect(x: (Double(size.width) - width) / 2, y: top, width: width, height: height)
        let name = UUID().uuidString + ".png"
        let capture = Easel.Capture(url: "", image: name, captured: Date())
        let card = Easel.Item(kind: .capture(capture), frame: frame)
        board.items.append(card)
        board.thumbnail = card.id
        try files.save(board, replacing: before, pngs: [name: png])
        return board.id
    }
}
