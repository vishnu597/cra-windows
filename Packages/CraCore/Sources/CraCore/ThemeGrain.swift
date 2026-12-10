import Foundation

/// The theme's grain as a window with no blend modes draws it (Windows' XAML). The Mac lays a grey tile over the
/// gradient with Core Animation, multiplied over light themes and screened over dark ones, at noise × the texture's
/// strength (ThemeNoise.swift's NoiseTexture and ThemeNoiseView). Over a colour c, a grey v at opacity a multiplied
/// gives c − a(1 − v)c: black at a(1 − v); screened it gives c + a·v(1 − c): white at a·v. So the same look is a plain
/// black or white layer with a per-pixel alpha, which this computes. The tiles are the Mac's: 96 points at 2 pixels a
/// point, sand, denim and tweed from the same seeded generator and recipe, grain seeded too (the Mac's is random each
/// launch). The Mac can read these in a later Mac-side change.
public enum ThemeGrain {
    /// A tile's side in points (DIPs), and in its pixels (2 a point).
    public static let points = 96
    public static let pixels = points * 2

    /// How strongly each texture is laid over the gradient at full grain, so a theme's grain amount reads about as
    /// strong whichever texture it has (the Mac's NoiseTexture.strength).
    public static func strength(_ texture: ThemeOverlay, isDark: Bool) -> Double {
        switch texture {
        case .grain, .tweed: return isDark ? 0.1 : 0.09
        case .sand: return isDark ? 0.12 : 0.11
        case .denim: return isDark ? 0.14 : 0.13
        }
    }

    /// The layer's opacity for a theme's grain amount (`noise`, 0...1); nil when it would change no pixel
    /// (ThemeOverlay.isVisible).
    public static func opacity(noise: Double, texture: ThemeOverlay, isDark: Bool) -> Double? {
        let a = max(0, min(1, noise)) * strength(texture, isDark: isDark)
        return ThemeOverlay.isVisible(opacity: a) ? a : nil
    }

    /// The alpha of the black (light theme) or white (dark theme) layer over a pixel of grey `grey` (0...1), at the
    /// layer's `opacity`: the multiply or screen blend's result over any colour.
    public static func alpha(grey: Double, opacity: Double, isDark: Bool) -> Double {
        isDark ? opacity * grey : opacity * (1 - grey)
    }

    /// How much bigger than in the sidebar the theme editor dial's 41 DIP centre draws a texture, so each reads there
    /// as Arc's knob pictures do: grain as it always was, sand's specks and denim's weave magnified (the Mac's
    /// NoiseTexture.knobScale).
    public static func knobScale(_ texture: ThemeOverlay) -> Double {
        switch texture {
        case .grain: return 0.5
        case .sand, .tweed: return 1
        case .denim: return 2
        }
    }

    /// A press `dx`, `dy` from the dial's centre is on its 41 DIP disc, where a click goes on to the next texture
    /// rather than turning the dial (#1293, the Mac's GrainDial.onCentre).
    public static func onDialCentre(dx: Double, dy: Double) -> Bool { (dx * dx + dy * dy).squareRoot() <= 20.5 }

    /// The dial's disc: `texture`'s greys at `knobScale` in a round of `side` pixels (antialiased), as premultiplied
    /// grey BGRA, `scale` pixels a DIP.
    public static func disc(_ texture: ThemeOverlay, side: Int, scale: Double) -> [UInt8] {
        let tile = tile(texture), r = Double(side) / 2, k = knobScale(texture) * max(0.25, scale)
        var out = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                let dx = Double(x) + 0.5 - r, dy = Double(y) + 0.5 - r
                let cover = min(max(r - (dx * dx + dy * dy).squareRoot() + 0.5, 0), 1)
                guard cover > 0 else { continue }
                // The tile is 2 pixels a point; drawn `knobScale` times its size.
                let tx = Int((Double(x) + 0.5) / k * 2) % pixels, ty = Int((Double(y) + 0.5) / k * 2) % pixels
                let g = UInt8((Double(tile[ty * pixels + tx]) * cover).rounded()), i = (y * side + x) * 4
                out[i] = g; out[i + 1] = g; out[i + 2] = g
                out[i + 3] = UInt8((cover * 255).rounded())
            }
        }
        return out
    }

    /// The texture's grey tile, `pixels` × `pixels`, row by row from the top left, 0...255.
    public static func tile(_ texture: ThemeOverlay) -> [UInt8] {
        switch texture {
        case .grain: return grain
        case .sand: return sand
        case .denim: return denim
        case .tweed: return tweed
        }
    }

    /// A seeded generator, so a texture is the same at every launch (the Mac's NoiseTexture.SplitMix).
    struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static func tile(_ grey: (Int, Int) -> Double) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: pixels * pixels)
        for y in 0..<pixels {
            for x in 0..<pixels { out[y * pixels + x] = UInt8(max(0, min(255, (grey(x, y) * 255).rounded()))) }
        }
        return out
    }

    /// One random grey a point (2 × 2 pixels): every theme's grain before #1293.
    static let grain: [UInt8] = {
        var rng = SplitMix(state: 1293_0)
        let greys = (0..<(points * points)).map { _ in UInt8.random(in: 0...255, using: &rng) }
        var out = [UInt8](repeating: 0, count: pixels * pixels)
        for y in 0..<pixels {
            for x in 0..<pixels { out[y * pixels + x] = greys[(y / 2) * points + x / 2] }
        }
        return out
    }()

    /// Fine specks, mostly pale with darker ones among them and a few clumped together: coarser and lighter than
    /// grain, and with more contrast.
    static let sand: [UInt8] = {
        let px = pixels
        var rng = SplitMix(state: 1293_1)
        func speck() -> Double {
            Double.random(in: 0...1, using: &rng) < 0.68 ? Double.random(in: 0.78...1, using: &rng) : Double.random(in: 0.25...0.6, using: &rng)
        }
        var field = [Double](repeating: 0, count: px * px)
        for y in stride(from: 0, to: px, by: 2) {
            for x in stride(from: 0, to: px, by: 2) {
                let v = speck()
                for d in [(0, 0), (1, 0), (0, 1), (1, 1)] { field[(y + d.1) * px + x + d.0] = v }
            }
        }
        for _ in 0..<(px * px / 40) {
            let cx = Int.random(in: 0..<px, using: &rng), cy = Int.random(in: 0..<px, using: &rng), v = speck()
            for dy in 0..<3 { for dx in 0..<3 { field[((cy + dy) % px) * px + (cx + dx) % px] = v } }
        }
        return tile { field[$1 * px + $0] }
    }()

    /// A 2/1 twill, light: threads rising to the right every 3 pt, a little unevenness along them and a fine grain
    /// over it. The period divides the tile, so it repeats without a seam.
    static let denim: [UInt8] = {
        let px = pixels, period = 6
        var rng = SplitMix(state: 1293_2)
        let threads = (0..<px).map { _ in Double.random(in: -0.02...0.02, using: &rng) }
        let fine = (0..<(px * px)).map { _ in Double.random(in: -0.05...0.05, using: &rng) }
        return tile { x, y in
            let d = ((x - y) % period + period) % period
            let twill = d < 4 ? 0.9 : 0.74
            return twill + threads[(x + y) % px] + fine[y * px + x]
        }
    }()

    /// Soft blotches a few points across: two coarse random grids, smoothed and added, with fine grain over them.
    static let tweed: [UInt8] = {
        let px = pixels
        var rng = SplitMix(state: 1293_3)
        func layer(_ cells: Int) -> (Int, Int) -> Double {
            let grid = (0..<(cells * cells)).map { _ in Double.random(in: -1...1, using: &rng) }
            let step = Double(px) / Double(cells)
            func g(_ i: Int, _ j: Int) -> Double { grid[(j % cells) * cells + i % cells] }
            return { x, y in
                let fx = Double(x) / step, fy = Double(y) / step
                let i = Int(fx), j = Int(fy)
                let tx = fx - Double(i), ty = fy - Double(j)
                let sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty)
                let top = g(i, j) + (g(i + 1, j) - g(i, j)) * sx
                let bottom = g(i, j + 1) + (g(i + 1, j + 1) - g(i, j + 1)) * sx
                return top + (bottom - top) * sy
            }
        }
        let broad = layer(12), small = layer(48)
        let fine = (0..<(px * px)).map { _ in Double.random(in: -0.05...0.05, using: &rng) }
        return tile { x, y in 0.76 + 0.07 * broad(x, y) + 0.06 * small(x, y) + fine[y * px + x] }
    }()

    /// The layer over `width` × `height` pixels at `scale` pixels a DIP, the tile repeating every 96 DIPs from the top
    /// left: premultiplied BGRA, black over a light theme, white over a dark one. Each pixel takes the tile's grey
    /// nearest its middle.
    public static func layer(_ texture: ThemeOverlay, width: Int, height: Int, scale: Double, opacity: Double,
                             isDark: Bool) -> [UInt8] {
        let tile = tile(texture), s = max(0.25, scale)
        // An alpha for each of the tile's greys, and the tile's column for each of the layer's.
        let alphas = (0...255).map { UInt8((alpha(grey: Double($0) / 255, opacity: opacity, isDark: isDark) * 255).rounded()) }
        let columns = (0..<max(0, width)).map { x in Int((Double(x) + 0.5) / s * 2) % pixels }
        var out = [UInt8](repeating: 0, count: max(0, width) * max(0, height) * 4)
        for y in 0..<max(0, height) {
            let row = (Int((Double(y) + 0.5) / s * 2) % pixels) * pixels
            for x in 0..<width {
                let a = alphas[Int(tile[row + columns[x]])], i = (y * width + x) * 4
                if isDark { out[i] = a; out[i + 1] = a; out[i + 2] = a }
                out[i + 3] = a
            }
        }
        return out
    }
}
