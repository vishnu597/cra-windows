import Foundation

/// The home page's first-time light as pixels (the Mac's HomePowerUp, whose Metal shaders these follow): a wash of the
/// space's colours that climbs the page from the bottom, and a light that runs round the search bar from the bottom's middle to the top's.
/// For a shell with no shaders of its own (Windows' XAML), so each is drawn small and only where it shows: the wash a pixel every
/// `washPoints` points, scaled up; the bar's light a pixel a point, in a ring round the bar (what is under the bar is never
/// seen). Pictures are premultiplied BGRA, rows from the top.
public enum HomeLight {
    /// How long the light lasts.
    public static let seconds: Double = 3.75
    /// A pixel of the wash is this many points; its blur, the Mac's 24 points, is wider than that.
    public static let washPoints: Double = 12
    public static let washBlur: Double = 24
    /// The ring's picture reaches this far past the bar.
    public static let haloInset: Double = 50
    static let haloDelay: Double = 0.18
    static let haloFade = (start: 1.0, length: 0.2)
    static let washFade = (start: 1.0, length: 2.0)

    /// The colours the light takes: the space's made vivid (HomeMark.vivid), since a dark or muted colour drawn at a tenth over the
    /// page would dim it rather than light it.
    public static func colors(palette: [RGB]) -> [RGB] {
        (palette.isEmpty ? [RGB(1, 0.5176, 0.3098)] : palette).map { c in
            let v = HomeMark.vivid(red: c.r, green: c.g, blue: c.b)
            let rgb = SpaceTheme.rgb(h: v.hue, s: v.saturation, v: v.brightness)
            return RGB(rgb.0, rgb.1, rgb.2)
        }
    }

    // MARK: Colour

    /// The wash blends its colours in OKLab, so a two-colour space doesn't go muddy between.
    struct Lab: Equatable, Sendable {
        var l: Double, a: Double, b: Double
    }

    static func oklab(_ c: RGB) -> Lab {
        func linear(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        let r = linear(c.r), g = linear(c.g), b = linear(c.b)
        let l: Double = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m: Double = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s: Double = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let labL: Double = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let labA: Double = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let labB: Double = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        return Lab(l: labL, a: labA, b: labB)
    }

    static func rgb(_ c: Lab) -> RGB {
        func encode(_ x: Double) -> Double {
            let v = min(1, max(0, x))
            return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        let l0: Double = c.l + 0.3963377774 * c.a + 0.2158037573 * c.b
        let m0: Double = c.l - 0.1055613458 * c.a - 0.0638541728 * c.b
        let s0: Double = c.l - 0.0894841775 * c.a - 1.2914855480 * c.b
        let l = l0 * l0 * l0, m = m0 * m0 * m0, s = s0 * s0 * s0
        let r: Double = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g: Double = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let b: Double = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        return RGB(encode(r), encode(g), encode(b))
    }

    static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }

    static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = clamp((x - a) / (b - a))
        return t * t * (3 - 2 * t)
    }

    static func byte(_ x: Double) -> UInt8 { UInt8((clamp(x) * 255).rounded()) }

    // MARK: The wash

    /// The page's wash on a page `width` × `height` points.
    public struct Wash: Sendable {
        /// The picture's size in pixels; it is drawn over the whole page.
        public let width: Int
        public let height: Int
        private let colors: [Lab]
        /// A run of the colours along the climb, looked up instead of mixed for every pixel.
        private let ramp: [RGB]
        private let kernel: [Double]

        public init(width: Double, height: Double, colors: [RGB]) {
            self.width = max(1, Int((width / HomeLight.washPoints).rounded(.up)))
            self.height = max(1, Int((height / HomeLight.washPoints).rounded(.up)))
            let labs = (colors.isEmpty ? HomeLight.colors(palette: []) : colors).map(HomeLight.oklab)
            self.colors = labs
            var ramp: [RGB] = []
            for i in 0...Self.steps { ramp.append(HomeLight.rgb(Self.color(labs, Double(i) / Double(Self.steps)))) }
            self.ramp = ramp
            let sigma = HomeLight.washBlur / HomeLight.washPoints
            let radius = Int((sigma * 3).rounded(.up))
            var kernel: [Double] = [], total = 0.0
            for i in -radius...radius {
                let w: Double = exp(-0.5 * Double(i * i) / (sigma * sigma))
                kernel.append(w)
                total += w
            }
            self.kernel = kernel.map { $0 / total }
        }

        private static let steps = 128

        private static func color(_ colors: [Lab], _ v: Double) -> Lab {
            let last = colors.count - 1
            let f = Double(last) * v
            let i = min(Int(f), last)
            let a = colors[i], b = colors[min(i + 1, last)]
            let t = HomeLight.smoothstep(0, 1, f - Double(i))
            return Lab(l: a.l + (b.l - a.l) * t, a: a.a + (b.a - a.a) * t, b: a.b + (b.b - a.b) * t)
        }

        private func shade(_ v: Double) -> RGB { ramp[Int((HomeLight.clamp(v) * Double(Self.steps)).rounded())] }

        /// The wash `time` seconds in; nil once it has faded out.
        public func frame(at time: Double) -> [UInt8]? {
            let t = time * 0.75 + 0.45
            var strength = HomeLight.clamp(time * 10)
            let fade = HomeLight.washFade
            if t > fade.start { strength *= 1 - HomeLight.clamp((t - fade.start) / fade.length) }
            guard strength > 0 || time <= 0 else { return nil }
            var picture = [Float](repeating: 0, count: width * height * 4)
            for x in 0..<width {
                let u = (Double(x) + 0.5) / Double(width)
                // The middle columns climb a little behind the sides.
                let lag = u >= 0.4 && u < 0.6 ? 0.05 : (u >= 0.2 && u < 0.8 ? 0.025 : 0)
                let p = HomeLight.clamp(t - lag)
                let front = 1 - Self.inOutQuart(p) * 0.95
                let bow = (1 - pow(abs(u - 0.5) + 0.5, 5)) * -0.05
                let edge = max((1 - pow(2, -10 * (1 - p))) * 0.05, 1e-5)
                for y in 0..<height {
                    let v = HomeLight.clamp(((Double(y) + 0.5) / Double(height) - 0.2) * 1.25)
                    let soft = Self.edges(u, v)
                    guard soft > 0 else { continue }
                    let along = v * 0.4
                    var c: RGB, alpha: Double
                    if along > front {
                        // Past the front: the last colour, going over to a fainter trail.
                        let k = HomeLight.clamp((along - front) / edge)
                        c = shade(1).mixed(with: shade(max(bow + along, 0)), k)
                        alpha = (p * 0.5 + 0.5) * (1 - k) + p * 0.5 * k
                    } else {
                        c = shade(max(bow + along / front, 0))
                        alpha = p * 0.5 + 0.5
                    }
                    alpha *= 0.1 * soft * strength
                    let i = (y * width + x) * 4
                    picture[i] = Float(c.b * alpha)
                    picture[i + 1] = Float(c.g * alpha)
                    picture[i + 2] = Float(c.r * alpha)
                    picture[i + 3] = Float(alpha)
                }
            }
            let across = blurred(picture, count: width, lines: height, step: 4, line: width * 4)
            let done = blurred(across, count: height, lines: width, step: width * 4, line: 4)
            return done.map { UInt8((min(1, max(0, $0)) * 255).rounded()) }
        }

        static func inOutQuart(_ t: Double) -> Double {
            t < 0.5 ? 8 * t * t * t * t : 1 - pow(-2 * t + 2, 4) * 0.5
        }

        /// Soft at the sides (leaning in toward the top), the top and the bottom.
        static func edges(_ u: Double, _ v: Double) -> Double {
            let k = (v - 0.5) * 0.25
            let left = HomeLight.smoothstep(0, 0.45, u + k), right = 1 - HomeLight.smoothstep(0.55, 1, u - k)
            let top = HomeLight.smoothstep(0, 0.2, v), bottom = 1 - HomeLight.smoothstep(0.85, 1, v)
            return left * right * top * bottom
        }

        /// One direction of the blur: `lines` rows of `count` pixels, clear past the ends.
        private func blurred(_ source: [Float], count: Int, lines: Int, step: Int, line: Int) -> [Float] {
            let radius = kernel.count / 2
            let weights = kernel.map(Float.init)
            var out = [Float](repeating: 0, count: source.count)
            source.withUnsafeBufferPointer { src in
                out.withUnsafeMutableBufferPointer { dst in
                    for l in 0..<lines {
                        for i in 0..<count {
                            var b: Float = 0, g: Float = 0, r: Float = 0, a: Float = 0
                            for k in max(-radius, -i)...min(radius, count - 1 - i) {
                                let w = weights[k + radius], s = l * line + (i + k) * step
                                b += src[s] * w
                                g += src[s + 1] * w
                                r += src[s + 2] * w
                                a += src[s + 3] * w
                            }
                            let d = l * line + i * step
                            dst[d] = b
                            dst[d + 1] = g
                            dst[d + 2] = r
                            dst[d + 3] = a
                        }
                    }
                }
            }
            return out
        }
    }

    // MARK: The bar's light

    /// The light round a bar `barWidth` × `barHeight` points: a line on its outline and a glow outside it, in a window
    /// that sweeps from the bottom's middle up both sides to the top's.
    public struct Halo: Sendable {
        /// The picture's size in pixels, one a point: the bar with `haloInset` round it.
        public let width: Int
        public let height: Int
        private let dark: Bool
        private let first: RGB
        private let second: RGB

        /// A pixel the light can reach: where it is, how far from the outline, and how far round from the bottom (0) to
        /// the top (1).
        private struct Spot: Sendable {
            var offset: Int
            var distance: Double
            var around: Double
            var cell: Int
            var fx: Double
            var fy: Double
        }
        private let spots: [Spot]
        /// The flicker is broad, so it is worked out every `cellPoints` points and blended between.
        private static let cellPoints = 8
        private let columns: Int
        private let rows: Int
        private let cellX: [Double]
        private let cellY: [Double]

        public init(barWidth: Double, barHeight: Double, radius: Double = Double(RiseLayout.barRadius) + 2, colors: [RGB], dark: Bool) {
            let inset = HomeLight.haloInset
            let w = max(1, Int((barWidth + inset * 2).rounded())), h = max(1, Int((barHeight + inset * 2).rounded()))
            width = w
            height = h
            self.dark = dark
            let lit = colors.isEmpty ? HomeLight.colors(palette: []) : colors
            first = lit[0]
            second = lit.count > 1 ? lit[1] : lit[0]
            // The Mac's shader measures in halves of the picture's shorter side.
            let resX = Double(w), resY = Double(h)
            let aspect = resX / resY
            let hx = 1 - inset * 2 / resX, hy = 1 - inset * 2 / resY
            let halfX = aspect > 1 ? hx * aspect : hx, halfY = aspect > 1 ? hy : hy / aspect
            let r = radius / max(1, min(resX - inset * 2, resY - inset * 2))
            let cell = Self.cellPoints
            columns = w / cell + 2
            rows = h / cell + 2
            func px(_ x: Double) -> Double { (x / resX - 0.5) * 2 * aspect }
            func py(_ y: Double) -> Double { (y / resY - 0.5) * 2 }
            cellX = (0..<(w / cell + 2)).map { px(Double($0 * cell)) }
            cellY = (0..<(h / cell + 2)).map { py(Double($0 * cell)) }
            var spots: [Spot] = []
            for y in 0..<h {
                let p = py(Double(y) + 0.5)
                for x in 0..<w {
                    // Under the bar, a few points in from its edge: never seen.
                    let inX = min(Double(x) - inset, resX - inset - Double(x) - 1), inY = min(Double(y) - inset, resY - inset - Double(y) - 1)
                    if min(inX, inY) > 6 { continue }
                    let q = px(Double(x) + 0.5)
                    let dx = max(abs(q) - halfX + r, 0), dy = max(abs(p) - halfY + r, 0)
                    let distance = abs((dx * dx + dy * dy).squareRoot() - r)
                    guard distance < Self.reach else { continue }
                    var angle = atan2(p / halfY, q / halfX)
                    if angle < 0 { angle += 2 * .pi }
                    var around = (1.25 - angle / (2 * .pi)).truncatingRemainder(dividingBy: 1)
                    if around > 0.5 { around = 1 - around }
                    let column = x / cell, row = y / cell
                    spots.append(Spot(offset: (y * w + x) * 4, distance: distance, around: around * 2, cell: row * (w / cell + 2) + column,
                                      fx: (Double(x % cell) + 0.5) / Double(cell), fy: (Double(y % cell) + 0.5) / Double(cell)))
                }
            }
            self.spots = spots
        }

        /// The glow never reaches past this (the shader's own reach, 0.1 to 0.2, with the flicker's most).
        private static let reach = 0.26

        /// The light `time` seconds in; nil once it has faded out.
        public func frame(at time: Double) -> [UInt8]? {
            let t = 0.8 * time - HomeLight.haloDelay
            var strength = 1.0
            let fade = HomeLight.haloFade
            if t > fade.start { strength = 1 - HomeLight.clamp((t - fade.start) / fade.length) }
            guard strength > 0 else { return nil }
            var out = [UInt8](repeating: 0, count: width * height * 4)
            let sweep = (1 - pow(2, -10 * t)) * 1.25
            let shrink = (1 - t) * 0.95
            let flicker = self.flicker(at: time)
            let lineShare = dark ? 0.4 : 1, glowShare = dark ? 0.1 : 0.12
            for s in spots {
                let arc = HomeLight.smoothstep(0, 1, HomeLight.clamp((0.22 - abs(s.around - sweep)) / 0.22))
                guard arc > 0 else { continue }
                let top = flicker[s.cell] + (flicker[s.cell + 1] - flicker[s.cell]) * s.fx
                let below = flicker[s.cell + columns] + (flicker[s.cell + columns + 1] - flicker[s.cell + columns]) * s.fx
                let n = top + (below - top) * s.fy
                let line = HomeLight.smoothstep(0, 1, HomeLight.clamp((0.025 - s.distance) * 40)) * arc * lineShare
                let reach = max(0.1 + 0.1 * n, 0.001)
                let g1 = shrink == 0 ? 0 : HomeLight.clamp((s.distance - shrink) / -shrink)
                let g2 = HomeLight.clamp((reach - s.distance) / reach)
                let g = g1 * g2
                let glow = g * g * glowShare * arc * (3 - 2 * g1) * (3 - 2 * g2)
                let alpha = HomeLight.clamp(glow + line) * strength
                guard alpha > 0 else { continue }
                let r = HomeLight.clamp(first.r + (second.r - first.r) * n + line)
                let gr = HomeLight.clamp(first.g + (second.g - first.g) * n + line)
                let b = HomeLight.clamp(first.b + (second.b - first.b) * n + line)
                out[s.offset] = HomeLight.byte(b * alpha)
                out[s.offset + 1] = HomeLight.byte(gr * alpha)
                out[s.offset + 2] = HomeLight.byte(r * alpha)
                out[s.offset + 3] = HomeLight.byte(alpha)
            }
            return out
        }

        private func flicker(at time: Double) -> [Double] {
            var out = [Double](repeating: 0, count: columns * rows)
            for row in 0..<rows {
                for column in 0..<columns {
                    out[row * columns + column] = HomeLight.simplex(cellX[column] * 0.5, cellY[row] * 0.5, time) + 0.5
                }
            }
            return out
        }
    }

    // MARK: Noise

    private static func fract(_ x: Double) -> Double { x - x.rounded(.down) }

    private static func hash(_ x: Double, _ y: Double, _ z: Double) -> (Double, Double, Double) {
        var a = fract(x * 0.1031), b = fract(y * 0.11369), c = fract(z * 0.13787)
        let d: Double = a * (b + 19.19) + b * (a + 19.19) + c * (c + 19.19)
        a += d
        b += d
        c += d
        return (-1 + 2 * fract((a + b) * c), -1 + 2 * fract((a + c) * b), -1 + 2 * fract((b + c) * a))
    }

    /// Simplex noise in three dimensions, about -1...1, for the light's flicker.
    static func simplex(_ x: Double, _ y: Double, _ z: Double) -> Double {
        let g = 1.0 / 6
        let skew = (x + y + z) / 3
        let sx = (x + skew).rounded(.down), sy = (y + skew).rounded(.down), sz = (z + skew).rounded(.down)
        let unskew = (sx + sy + sz) * g
        let dx = x - sx + unskew, dy = y - sy + unskew, dz = z - sz + unskew
        let ex: Double = dx >= dy ? 1 : 0, ey: Double = dy >= dz ? 1 : 0, ez: Double = dz >= dx ? 1 : 0
        let one = (ex * (1 - ez), ey * (1 - ex), ez * (1 - ey))
        let two = (1 - ez * (1 - ex), 1 - ex * (1 - ey), 1 - ey * (1 - ez))
        var sum = 0.0
        func corner(_ ox: Double, _ oy: Double, _ oz: Double, _ shift: Double) {
            let cx = dx - ox + shift, cy = dy - oy + shift, cz = dz - oz + shift
            let w = max(0.6 - (cx * cx + cy * cy + cz * cz), 0)
            guard w > 0 else { return }
            let h = hash(sx + ox, sy + oy, sz + oz)
            let dot: Double = cx * h.0 + cy * h.1 + cz * h.2
            sum += w * w * w * w * dot
        }
        corner(0, 0, 0, 0)
        corner(one.0, one.1, one.2, g)
        corner(two.0, two.1, two.2, 2 * g)
        corner(1, 1, 1, 0.5)
        return sum * 31.316
    }
}
