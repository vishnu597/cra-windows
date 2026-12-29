#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// A capture and its annotations. Keep the original pixels apart from the drawing, so
/// exporting cannot burn a hover outline into the image or end an edit.
public struct CaptureCanvas: Sendable {
    public typealias Point = Easel.Point
    public private(set) var drawing: Easel
    public private(set) var picked: UUID?
    public private(set) var history = EaselHistory()
    public private(set) var crop: CGRect?
    public private(set) var tool: Easel.Tool = .pointer
    public private(set) var cropping = false
    public private(set) var outlined = true
    public private(set) var shade: Easel.Shade = .red
    public let size: CGSize
    private var handle: Easel.Corner?

    public init(size: CGSize, drawing: Easel = Easel()) {
        self.size = size
        self.drawing = drawing
    }

    public mutating func use(_ tool: Easel.Tool, crop: Bool = false) {
        self.tool = tool
        handle = nil
        cropping = crop
        picked = nil
    }

    public var selected: Easel.Item? { drawing.items.first { $0.id == picked } }

    /// Text has a native glyph mask with its own aspect ratio.
    static func canResize(_ kind: Easel.Item.Kind) -> Bool {
        if case .text = kind { return false }
        return Easel.resizes(kind)
    }

    public mutating func select(at p: Point) {
        guard tool == .pointer, !cropping else { return }
        handle = nil
        if let item = selected, Self.canResize(item.kind), let corner = Easel.corner(of: item.frame, at: p, kind: item.kind) {
            handle = corner
            return
        }
        picked = drawing.item(at: p)?.id
        guard let item = selected else { return }
        shade = item.shade ?? Easel.defaultShade(item.kind) ?? .black
        if Easel.offersFill(to: [item.kind], editsImage: true) { outlined = item.outlined == true }
    }

    public mutating func tint(_ color: Easel.Shade) {
        shade = color
        guard let item = selected, Easel.takesShade(item.kind), item.shade != color else { return }
        edit("Color") { $0.shade = color }
    }

    public mutating func toggleOutline() {
        outlined.toggle()
        guard let item = selected, Easel.offersFill(to: [item.kind], editsImage: true) else { return }
        let value = outlined
        edit("Outline") { $0.outlined = value }
    }

    private mutating func edit(_ name: String, _ apply: (inout Easel.Item) -> Void) {
        guard let index = drawing.items.firstIndex(where: { $0.id == picked }) else { return }
        history.record(drawing, name)
        apply(&drawing.items[index])
    }

    /// Coordinates are always in the original picture. A preview can show a transient drag
    /// on a copy of this value. Only the release records a step in the actual history.
    public mutating func stroke(_ points: [Point]) {
        guard let a = points.first, let b = points.last else { return }
        if cropping {
            let rect = ContentCapture.selection(from: CGPoint(x: a.x, y: a.y), to: CGPoint(x: b.x, y: b.y),
                                                in: CGRect(origin: .zero, size: size))
            if ContentCapture.isCapturable(rect) {
                crop = ContentCapture.pixelRect(for: rect, pageSize: size, imageSize: size)
                use(.pointer)
            }
            return
        }
        if tool == .pointer {
            guard let item = selected else { return }
            let frame = item.frame
            if let handle {
                guard a != b else { return }
                let new = Easel.resized(frame, corner: handle, to: b, keepRatio: Easel.keepsRatio(item.kind))
                edit("Resize") { $0.frame = new }
                self.handle = nil
                return
            }
            let dx = min(max(-frame.x, b.x - a.x), max(0, Double(size.width) - frame.x - frame.width))
            let dy = min(max(-frame.y, b.y - a.y), max(0, Double(size.height) - frame.y - frame.height))
            guard dx != 0 || dy != 0 else { return }
            edit("Move") { $0 = item.moved(by: Point(dx, dy)) }
            return
        }
        let shape = tool == .freehand ? Easel.freehand(points) : Easel.Item.drawn(tool, from: a, to: b)
        guard var item = shape, item.frame.width + item.frame.height >= 2 else { return }
        if Easel.offersFill(to: [item.kind], editsImage: true) { item.outlined = outlined }
        item.shade = shade
        add(item)
    }

    public mutating func add(_ item: Easel.Item) {
        history.record(drawing, "Add")
        drawing.items.append(item)
        use(.pointer)
        picked = item.id
    }

    public mutating func rename(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != drawing.title else { return }
        history.record(drawing, "Rename")
        drawing.title = trimmed
    }

    public mutating func clearCrop() { crop = nil; use(.pointer) }

    public mutating func deleteSelection() {
        guard let picked else { return }
        history.record(drawing, "Delete")
        drawing.items.removeAll { $0.id == picked }
        self.picked = nil
    }

    public mutating func undo() {
        if let before = history.undo(drawing) { drawing = before; use(.pointer) }
    }

    public mutating func redo() {
        if let after = history.redo(drawing) { drawing = after; use(.pointer) }
    }
}

extension PageCapture {
    /// Dimensions from the PNG header. Reject impossible or unbounded files before
    /// allocating a full-size export. The platform decoder still validates the PNG.
    public static func imageSize(_ png: Data) -> CGSize? {
        guard png.count >= 24, png.prefix(16).elementsEqual([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82]) else { return nil }
        let bytes = Array(png.prefix(24))
        func value(_ start: Int) -> Int { bytes[start..<(start + 4)].reduce(0) { $0 * 256 + Int($1) } }
        let width = value(16), height = value(20)
        guard (1...65_536).contains(width), (1...65_536).contains(height), width * height <= 48_000_000 else { return nil }
        return CGSize(width: width, height: height)
    }

    /// A user-initiated Save to Library. Independent captures in the same second must
    /// never overwrite each other, even when two browser windows save concurrently.
    public static func save(_ png: Data, in folder: URL, at date: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stem = String(fileName(at: date).dropLast(4))
        for index in 1...1000 {
            let name = index == 1 ? stem : "\(stem) \(index)"
            let url = folder.appendingPathComponent(name + ".png")
            do {
                try png.write(to: url, options: .withoutOverwriting)
                return url
            } catch {
                guard FileManager.default.fileExists(atPath: url.path) else { throw error }
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}
