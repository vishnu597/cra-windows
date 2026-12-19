import Foundation

/// Cra's own pictures for the home page (HomeBackground, #1684) as shapes any platform draws: a linear gradient, then the
/// mark's four ribbons as a large C in the page's bottom right corner, cropped by its edges (the shapes of the Mac's HomeBackgroundArt,
/// brand/README.md). Coordinates are the page's, top-left origin, y down. The Mac's grain and Dusk's glow are left to the
/// platform: the mean (what HomeBackground.look reads the page by) is taken without them.
public enum HomeBackgroundShapes {
    /// The app icon's sand tile, its light corner to its deep one.
    public static let sandLight = RGB(0xf2 / 255.0, 0xe3 / 255.0, 0xc4 / 255.0)
    public static let sandDeep = RGB(0xe8 / 255.0, 0xd3 / 255.0, 0xaa / 255.0)

    /// The mark's ribbons in the order brand/cra-segments.svg draws them, each from and to its angle on the circle (degrees,
    /// clockwise from the opening's side, y down): yellow, green, coral, blue last and on top.
    public static let ribbons: [(color: RGB, from: Double, to: Double)] = [
        (RGB(0xf6 / 255.0, 0xc3 / 255.0, 0x4a / 255.0), 52, 120),
        (RGB(0x4f / 255.0, 0xbe / 255.0, 0x7e / 255.0), 114, 184),
        (RGB(0xf0 / 255.0, 0x57 / 255.0, 0x4f / 255.0), 178, 248),
        (RGB(0x3f / 255.0, 0x6d / 255.0, 0xf5 / 255.0), 242, 308),
    ]

    /// Dusk's sky, top to bottom.
    public static let dusk: [RGB] = [
        RGB(0x12 / 255.0, 0x15 / 255.0, 0x2c / 255.0),
        RGB(0x2a / 255.0, 0x22 / 255.0, 0x4a / 255.0),
        RGB(0x5e / 255.0, 0x36 / 255.0, 0x5c / 255.0),
    ]

    /// What a drawn kind is made of.
    public struct Layers: Equatable, Sendable {
        /// The ground: these colours evenly spaced from `from` to `to`, in fractions of the page (0...1 each way).
        public var gradient: [RGB]
        public var from: (x: Double, y: Double)
        public var to: (x: Double, y: Double)
        /// The C's ribbons in drawing order (empty for none), each at `ribbonAlpha`.
        public var ribbonColors: [RGB]
        public var ribbonAlpha: Double
        /// Dusk's ribbons glow (a soft halo in their colour).
        public var glow: Bool
        /// The grain over the ground, multiplied in (Sand, Space Colors) or screened (Dusk), at this opacity.
        public var grain: Double
        public var grainScreens: Bool

        public static func == (a: Layers, b: Layers) -> Bool {
            a.gradient == b.gradient && a.from == b.from && a.to == b.to && a.ribbonColors == b.ribbonColors
                && a.ribbonAlpha == b.ribbonAlpha && a.glow == b.glow && a.grain == b.grain && a.grainScreens == b.grainScreens
        }
    }

    /// `kind` as layers, with the space's colours (`palette`, as the theme lists them) for Space Colors; nil for a kind
    /// that isn't drawn.
    public static func layers(_ kind: HomeBackground.Kind, palette: [RGB]) -> Layers? {
        let diagonal = (from: (x: 0.0, y: 0.0), to: (x: 1.0, y: 1.0))
        switch kind {
        case .sand:
            return Layers(gradient: [sandLight, sandDeep], from: diagonal.from, to: diagonal.to, ribbonColors: [], ribbonAlpha: 0,
                          glow: false, grain: 0.12, grainScreens: false)
        case .ribbons:
            // Laid over each other, not multiplied: at this size the mark's darker overlaps read as blots.
            return Layers(gradient: [sandLight, sandDeep], from: diagonal.from, to: diagonal.to, ribbonColors: ribbons.map(\.color),
                          ribbonAlpha: 0.92, glow: false, grain: 0.12, grainScreens: false)
        case .dusk:
            return Layers(gradient: dusk, from: (0, 0), to: (0, 1), ribbonColors: ribbons.map(\.color), ribbonAlpha: 0.6,
                          glow: true, grain: 0.12, grainScreens: true)
        case .spaceColors:
            let colors = palette.isEmpty ? [RGB(0.5, 0.5, 0.5)] : palette
            let ground = colors.map { $0.mixed(with: .white, 0.82) }
            // One colour on all four: each a step deeper, so the ribbons still read as four.
            let four = (0..<4).map { i -> RGB in
                let c = colors[i % colors.count]
                return colors.count >= 4 ? c : c.mixed(with: .black, Double(i % 4) * 0.12)
            }
            return Layers(gradient: [ground.first ?? .white, ground.last ?? .white], from: diagonal.from, to: diagonal.to,
                          ribbonColors: four, ribbonAlpha: 0.92, glow: false, grain: 0.08, grainScreens: false)
        case .none, .wallpaper, .picture:
            return nil
        }
    }

    /// The C on a page `width` × `height`: its centre near the bottom right corner, its radius, and its ribbons' width.
    public struct C: Equatable, Sendable {
        public var centerX: Double
        public var centerY: Double
        public var radius: Double
        public var lineWidth: Double
    }

    public static func c(width: Double, height: Double) -> C {
        let r = min(height * 0.26, width * 0.2)
        return C(centerX: width - r * 0.15, centerY: height - r * 0.3, radius: r, lineWidth: r * 0.6)
    }

    /// Ribbon `i` of the C as a polyline (`steps` segments), its ends to be drawn round.
    public static func ribbonPoints(_ i: Int, c: C, steps: Int = 48) -> [(x: Double, y: Double)] {
        let ribbon = ribbons[i % ribbons.count]
        let n = max(1, steps)
        let span: Double = ribbon.to - ribbon.from
        var points: [(x: Double, y: Double)] = []
        points.reserveCapacity(n + 1)
        for s in 0...n {
            let degrees: Double = ribbon.from + span * Double(s) / Double(n)
            let a: Double = degrees * Double.pi / 180
            let x: Double = c.centerX + c.radius * cos(a)
            let y: Double = c.centerY + c.radius * sin(a)
            points.append((x: x, y: y))
        }
        return points
    }

    /// The gradient's colour at `t` (0...1) along it.
    public static func gradientColor(_ colors: [RGB], at t: Double) -> RGB {
        guard let first = colors.first else { return .white }
        guard colors.count > 1 else { return first }
        let x = min(1, max(0, t)) * Double(colors.count - 1)
        let i = min(colors.count - 2, Int(x))
        return colors[i].mixed(with: colors[i + 1], x - Double(i))
    }

    /// The colour of `layers` at a point of a page `width` × `height`, the grain and glow left out.
    public static func color(_ layers: Layers, x: Double, y: Double, width: Double, height: Double) -> RGB {
        let fx = layers.from.x * width, fy = layers.from.y * height
        let dx = layers.to.x * width - fx, dy = layers.to.y * height - fy
        let len = dx * dx + dy * dy
        let along: Double = (x - fx) * dx + (y - fy) * dy
        let t: Double = len > 0 ? along / len : 0
        var color = gradientColor(layers.gradient, at: t)
        guard !layers.ribbonColors.isEmpty else { return color }
        let c: C = Self.c(width: width, height: height)
        let half = c.lineWidth / 2
        for (i, ribbon) in ribbons.enumerated() {
            let px = x - c.centerX, py = y - c.centerY
            var angle: Double = atan2(py, px) * 180 / Double.pi
            if angle < 0 { angle += 360 }
            let distance: Double
            if angle >= ribbon.from && angle <= ribbon.to {
                let reach: Double = (px * px + py * py).squareRoot()
                distance = abs(reach - c.radius)
            } else {
                // The round ends.
                func end(_ a: Double) -> Double {
                    let radians: Double = a * Double.pi / 180
                    let ex: Double = c.radius * cos(radians) - px
                    let ey: Double = c.radius * sin(radians) - py
                    return (ex * ex + ey * ey).squareRoot()
                }
                distance = min(end(ribbon.from), end(ribbon.to))
            }
            if distance <= half {
                color = color.mixed(with: layers.ribbonColors[i % layers.ribbonColors.count], layers.ribbonAlpha)
            }
        }
        return color
    }

    /// The mean colour of `kind` over a page of `width` × `height`'s shape, sampled on a grid 48 across: what
    /// HomeBackground.look reads it by. nil for a kind that isn't drawn.
    public static func mean(_ kind: HomeBackground.Kind, palette: [RGB], width: Double, height: Double) -> AskOnPageTone.RGB? {
        guard let layers = Self.layers(kind, palette: palette), width > 0, height > 0 else { return nil }
        let w = 48
        let rows: Double = (48 * height / width).rounded()
        let h = max(1, min(96, Int(rows)))
        var r = 0.0, g = 0.0, b = 0.0
        for j in 0..<h {
            for i in 0..<w {
                let c = color(layers, x: (Double(i) + 0.5) * width / Double(w), y: (Double(j) + 0.5) * height / Double(h),
                              width: width, height: height)
                r += c.r; g += c.g; b += c.b
            }
        }
        let n = Double(w * h)
        return (r / n, g / n, b / n)
    }

    /// The mean colour of a picture as premultiplied BGRA bytes (a decoded image), over white where it's see-through, as
    /// the Mac draws it on white to measure it. Every `step`th pixel each way.
    public static func mean(bgra: [UInt8], width: Int, height: Int, step: Int = 1) -> AskOnPageTone.RGB? {
        guard width > 0, height > 0, bgra.count >= width * height * 4 else { return nil }
        let s = max(1, step)
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0
        var y = 0
        while y < height {
            var x = 0
            while x < width {
                let k = (y * width + x) * 4
                let clear = 255 - Double(bgra[k + 3])
                b += Double(bgra[k]) + clear
                g += Double(bgra[k + 1]) + clear
                r += Double(bgra[k + 2]) + clear
                n += 1
                x += s
            }
            y += s
        }
        return (r / (n * 255), g / (n * 255), b / (n * 255))
    }
}
