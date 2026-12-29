import Foundation

/// The same drawing for the editor preview and for a full-size PNG. The caller supplies
/// platform-rendered glyph masks and pictures, keyed by their Easel item. Coordinates in
/// the document are independent of the resolution of the bitmap underneath it.
public enum CaptureRaster {
    public typealias Image = PortraitCaptureRaster.Image
    private typealias Point = Easel.Point
    private typealias Color = (r: Double, g: Double, b: Double)
    private static let accent: Color = (36, 143, 255)

    public static func render(_ base: Image, canvas: CaptureCanvas, images: [UUID: Image] = [:],
                              preview: Bool = false, hovered: UUID? = nil) -> Image? {
        guard valid(base), canvas.size.width > 0, canvas.size.height > 0 else { return nil }
        let sx = Double(base.width) / Double(canvas.size.width), sy = Double(base.height) / Double(canvas.size.height)
        guard sx.isFinite, sy.isFinite else { return nil }
        var painter = Painter(image: base)
        for item in canvas.drawing.items {
            let f = item.frame
            let frame = Easel.Rect(x: f.x * sx, y: f.y * sy, width: f.width * sx, height: f.height * sy)
            guard [frame.x, frame.y, frame.width, frame.height].allSatisfy({ $0.isFinite && abs($0) < 10_000_000 }),
                  f.width >= 0, f.height >= 0 else { continue }
            let shade = item.shade ?? Easel.defaultShade(item.kind) ?? .black
            let hex = Easel.hex(shade, palette: canvas.drawing.palette, dark: false)
            let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
            let ink: Color = (Double(value >> 16), Double((value >> 8) & 255), Double(value & 255))
            let stroke = max(1, Easel.shapeStroke * min(sx, sy))
            let mark = preview && item.id == hovered && item.id != canvas.picked
            let rim = stroke + 2 * Easel.shapeHoverEdge
            func scaled(_ point: Point) -> Point { Point(point.x * sx, point.y * sy) }
            switch item.kind {
            case .rectangle, .ellipse:
                let round = item.kind == .ellipse
                if mark { painter.box(frame, round: round, ink: accent, stroke: rim, fill: false) }
                painter.box(frame, round: round, ink: ink, stroke: stroke, fill: item.outlined != true)
            case .arrow(let a, let b):
                let start = scaled(a), end = scaled(b)
                let angle = atan2(end.y - start.y, end.x - start.x)
                let length = min(6 * stroke, hypot(end.x - start.x, end.y - start.y) * 0.4)
                for delta in [0.0, -0.48, 0.48] {
                    let tail = delta == 0 ? start : Point(end.x - length * cos(angle + delta), end.y - length * sin(angle + delta))
                    if mark { painter.line(tail, end, ink: accent, stroke: rim) }
                    painter.line(tail, end, ink: ink, stroke: stroke)
                }
            case .freehand(let points):
                for width in (mark ? [rim, stroke] : [stroke]) {
                    for (a, b) in zip(points, points.dropFirst()) {
                        painter.line(scaled(a), scaled(b), ink: width == rim ? accent : ink, stroke: width)
                    }
                }
            case .image, .capture, .text, .link:
                if let image = images[item.id], valid(image) {
                    painter.stamp(image, in: frame, tint: Easel.takesShade(item.kind) ? ink : nil)
                }
            }
            if preview && item.id == canvas.picked {
                let border = Easel.Rect(x: frame.x - 3, y: frame.y - 3, width: frame.width + 6, height: frame.height + 6)
                painter.box(border, round: false, ink: accent, stroke: 1.5, fill: false)
                if CaptureCanvas.canResize(item.kind) {
                    for x in [frame.x, frame.x + frame.width] {
                        for y in [frame.y, frame.y + frame.height] {
                            painter.box(.init(x: x - 3, y: y - 3, width: 6, height: 6),
                                        round: true, ink: accent, stroke: 1, fill: true)
                        }
                    }
                }
            }
        }
        guard let crop = canvas.crop else { return painter.image }
        let x = max(0, Int(floor(Double(crop.minX) * sx))), y = max(0, Int(floor(Double(crop.minY) * sy)))
        let right = min(base.width, Int(ceil(Double(crop.maxX) * sx)))
        let bottom = min(base.height, Int(ceil(Double(crop.maxY) * sy)))
        guard right > x, bottom > y else { return nil }
        if preview {
            painter.box(.init(x: Double(x), y: Double(y), width: Double(right - x), height: Double(bottom - y)),
                        round: false, ink: accent, stroke: 2, fill: false)
            return painter.image
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity((bottom - y) * (right - x) * 4)
        for row in y..<bottom {
            let start = (row * base.width + x) * 4
            bytes.append(contentsOf: painter.image.rgba[start..<(start + (right - x) * 4)])
        }
        return Image(width: right - x, height: bottom - y, rgba: bytes)
    }

    private static func valid(_ image: Image) -> Bool {
        (1...65_536).contains(image.width) && (1...65_536).contains(image.height)
            && image.rgba.count == image.width * image.height * 4
    }

    private struct Painter {
        var image: Image

        mutating func put(_ x: Int, _ y: Int, _ color: Color, _ coverage: Double) {
            guard coverage > 0 else { return }
            let i = (y * image.width + x) * 4
            let a = min(1, coverage)
            let background = (1 - a) * Double(image.rgba[i + 3]) / 255
            let out = a + background
            func channel(_ c: Double, _ old: UInt8) -> UInt8 {
                UInt8(clamping: Int(((c * a + Double(old) * background) / out).rounded()))
            }
            image.rgba[i] = channel(color.r, image.rgba[i])
            image.rgba[i + 1] = channel(color.g, image.rgba[i + 1])
            image.rgba[i + 2] = channel(color.b, image.rgba[i + 2])
            image.rgba[i + 3] = UInt8(clamping: Int((out * 255).rounded()))
        }

        func span(_ start: Double, _ length: Double, _ inset: Double, _ limit: Int) -> Range<Int> {
            let lower = Int(max(0, min(Double(limit), floor(start - inset))))
            let upper = Int(max(0, min(Double(limit), ceil(start + length + inset))))
            return lower..<max(lower, upper)
        }

        mutating func box(_ f: Easel.Rect, round: Bool, ink: Color, stroke: Double, fill: Bool) {
            let rx = max(0.5, f.width / 2), ry = max(0.5, f.height / 2)
            let pad = stroke / 2 + 0.5
            let xs = span(f.x, f.width, pad, image.width)
            for y in span(f.y, f.height, pad, image.height) {
                let dy = abs(Double(y) + 0.5 - f.y - ry)
                for x in xs {
                    let dx = abs(Double(x) + 0.5 - f.x - rx)
                    let distance: Double
                    if round {
                        let u = dx / rx, v = dy / ry
                        let r = hypot(u, v)
                        distance = r > 0 ? (r - 1) * r / hypot(u / rx, v / ry) : -min(rx, ry)
                    } else {
                        distance = max(dx - rx, dy - ry)
                    }
                    let alpha = max(fill && distance <= 0 ? Easel.shapeFillOpacity : 0, pad - abs(distance))
                    put(x, y, ink, alpha)
                }
            }
        }

        mutating func line(_ a: Point, _ b: Point, ink: Color, stroke: Double) {
            guard [a.x, a.y, b.x, b.y].allSatisfy({ $0.isFinite && abs($0) < 10_000_000 }) else { return }
            let vx = b.x - a.x, vy = b.y - a.y, pad = stroke / 2 + 0.5
            let squared = max(0.0001, vx * vx + vy * vy)
            // Visit only a strip around the segment, including for a long diagonal.
            let slope = vy == 0 ? 0 : vx / vy
            for y in span(min(a.y, b.y), abs(vy), pad, image.height) {
                let dy = Double(y) + 0.5 - a.y
                let xs = abs(vy) > pad
                    ? span(a.x + dy * slope, 0, pad * (1 + abs(slope)), image.width)
                    : span(min(a.x, b.x), abs(vx), pad, image.width)
                for x in xs {
                    let dx = Double(x) + 0.5 - a.x
                    let t = max(0, min(1, (dx * vx + dy * vy) / squared))
                    put(x, y, ink, pad - hypot(dx - vx * t, dy - vy * t))
                }
            }
        }

        mutating func stamp(_ source: Image, in f: Easel.Rect, tint: Color?) {
            guard f.width >= 0.01, f.height >= 0.01 else { return }
            let xs = span(f.x, f.width, 0, image.width)
            for y in span(f.y, f.height, 0, image.height) {
                let v = ((Double(y) + 0.5 - f.y) / f.height) * Double(source.height)
                for x in xs {
                    let u = ((Double(x) + 0.5 - f.x) / f.width) * Double(source.width)
                    let (r, g, b, a) = source.sample(u, v)
                    put(x, y, tint ?? (r * 255, g * 255, b * 255), a)
                }
            }
        }
    }
}
