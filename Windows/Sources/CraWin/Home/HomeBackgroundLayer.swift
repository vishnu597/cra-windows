import CraCEFWin
import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinUI

/// The person's pictures in the data folder (CraCore HomeBackground.folder; the Mac's HomeBackgroundFiles): copied in by
/// Choose a Picture…, deleted once no space keeps them.
enum HomeBackgroundFiles {
    static var folder: URL { WinPaths.supportDir.appendingPathComponent(HomeBackground.folder, isDirectory: true) }

    /// A stored picture's file; nil for a name Cra didn't make.
    static func path(_ name: String?) -> String? {
        guard let name, HomeBackground.isStoredName(name) else { return nil }
        return folder.appendingPathComponent(name).path
    }

    /// `source` copied in as a JPEG at most HomeBackground.longestSide on its longest side (WIC through the bridge): its
    /// name, or nil for a file that isn't a picture.
    static func copy(_ source: URL) -> String? {
        guard let data = try? Data(contentsOf: source),
              let pixels = Pixels.photo(data, fitting: Int(HomeBackground.longestSide)) else { return nil }
        var length = 0
        let jpeg = pixels.bgra.withUnsafeBufferPointer { p -> UnsafeMutablePointer<UInt8>? in
            guard let base = p.baseAddress else { return nil }
            return cra_jpeg_encode(base, Int32(pixels.width), Int32(pixels.height), 0.9, &length)
        }
        guard let jpeg, length > 0 else { return nil }
        defer { cra_data_free(jpeg) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = HomeBackground.newFileName()
        let url = folder.appendingPathComponent(name)
        do {
            try Data(bytes: jpeg, count: length).write(to: url, options: .atomic)
        } catch {
            return nil
        }
        return name
    }

    /// The folder's pictures no space keeps, deleted (CraCore HomeBackground.unusedFiles): after Choose a Picture… and at
    /// launch.
    static func removeUnused(spaces: [Space]) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in HomeBackground.unusedFiles(names, spaces: spaces) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// The desktop picture's file, as Windows keeps it (Control Panel\Desktop\WallPaper); nil for a solid colour.
    static var wallpaper: String? {
        guard let path = WinRegistry.string("Control Panel\\Desktop", "WallPaper"), !path.isEmpty,
              FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }
}

/// What's behind the home page when its space has a background (#1684; the Mac's HomeBackgroundView): Cra's drawn
/// picture (CraCore HomeBackgroundShapes: the gradient and the C), the desktop wallpaper or the person's own, filling the
/// page, and over it the veil CraCore HomeBackground.look asks for so the page's text reads. Under the page's own parts,
/// and never in the way of a click.
@MainActor
final class HomeBackgroundLayer {
    /// What it draws: the kind, the stored file or the wallpaper's, and the space's colours (Space Colors).
    struct Source: Equatable {
        var kind: HomeBackground.Kind
        var file: String?
        var palette: [RGB]
    }

    let root = Grid()
    private(set) var source: Source?
    /// How the page reads on what's drawn; nil while nothing is (none, or a picture still loading or unreadable).
    private(set) var look: HomeBackground.Look?
    /// Told when `look` changes, so the page draws light or dark on it.
    var onLook: () -> Void = {}
    private let art = Canvas()
    private let picture = WinUI.Image()
    private let veil = Border()
    /// The sand grain over the ground (under the ribbons where it is multiplied in, over them on Dusk).
    private let grain = WinUI.Image()
    private var grainKey: GrainKey?
    private struct GrainKey: Equatable, Sendable {
        var opacity: Double
        var screens: Bool
        var scale: Double
        var width: Int
        var height: Int
    }
    /// Pixels a DIP on the window's monitor.
    private var scale = 1.0
    private let clip = RectangleGeometry()
    private var size = (width: 0.0, height: 0.0)
    private var generation = 0

    init() {
        root.isHitTestVisible = false
        root.horizontalAlignment = .stretch
        root.verticalAlignment = .stretch
        picture.stretch = .uniformToFill
        picture.horizontalAlignment = .center
        picture.verticalAlignment = .center
        art.horizontalAlignment = .left
        art.verticalAlignment = .top
        grain.stretch = .fill
        grain.horizontalAlignment = .left
        grain.verticalAlignment = .top
        grain.visibility = .collapsed
        root.children.append(picture)
        root.children.append(grain)
        root.children.append(art)
        root.children.append(veil)
        try? Canvas.setZIndex(art, 1)
        try? Canvas.setZIndex(veil, 3)
        root.clip = clip
        root.visibility = .collapsed
    }

    /// Show `source` (nil: nothing, the page as before) on a page `width` × `height` DIPs, `scale` pixels each.
    func show(_ source: Source?, width: Double, height: Double, scale: Double) {
        let resized = width != size.width || height != size.height || scale != self.scale
        self.scale = scale
        size = (width, height)
        clip.rect = WindowsFoundation.Rect(x: 0, y: 0, width: Float(max(0, width)), height: Float(max(0, height)))
        guard source != self.source else {
            if resized, source?.kind.isDrawn == true { drawArt() }
            return
        }
        self.source = source
        generation &+= 1
        picture.source = nil
        art.children.clear()
        showGrain(nil)
        root.background = nil
        guard let source else {
            root.visibility = .collapsed
            set(look: nil)
            return
        }
        root.visibility = .visible
        if source.kind.isDrawn {
            drawArt()
            let mean = HomeBackgroundShapes.mean(source.kind, palette: source.palette, width: max(1, width), height: max(1, height))
            set(look: mean.map(HomeBackground.look(mean:)))
            return
        }
        set(look: nil)
        guard let path = source.file, let dispatcher = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil else { return }
        // Read off the UI thread; the theme's look meanwhile.
        let asked = generation
        let maxSide = source.kind == .wallpaper ? 3840 : Int(HomeBackground.longestSide)
        let queue = UncheckedSendable(value: dispatcher)
        let arrived: @MainActor (Pixels?, AskOnPageTone.RGB?) -> Void = { [weak self] pixels, mean in
            guard let self, asked == self.generation else { return }
            self.picture.source = pixels?.bitmap()
            self.set(look: self.picture.source == nil ? nil : mean.map(HomeBackground.look(mean:)))
        }
        let done = UncheckedSendable(value: arrived)
        DispatchQueue.global(qos: .userInitiated).async {
            let pixels = (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { Pixels.photo($0, fitting: maxSide) }
            let mean = pixels.flatMap { p in
                HomeBackgroundShapes.mean(bgra: p.bgra, width: p.width, height: p.height, step: max(1, max(p.width, p.height) / 96))
            }
            let result = UncheckedSendable(value: (pixels, mean))
            _ = try? queue.value.tryEnqueue { onMain { done.value(result.value.0, result.value.1) } }
        }
    }

    private func set(look: HomeBackground.Look?) {
        guard look != self.look else { return }
        self.look = look
        if let look {
            veil.background = UI.brush(look.veilWhite ? .white : .black, alpha: UI.byte(look.veilAlpha))
        } else {
            veil.background = nil
        }
        onLook()
    }

    /// Cra's own picture at the page's size: the gradient corner to corner, then the C's ribbons (Dusk's with a soft halo
    /// for the Mac's glow), and the grain.
    private func drawArt() {
        guard let source, let layers = HomeBackgroundShapes.layers(source.kind, palette: source.palette) else { return }
        let w = size.width, h = size.height
        guard w > 0, h > 0 else { return }
        art.children.clear()
        art.width = w
        art.height = h
        let ground = LinearGradientBrush()
        ground.mappingMode = .absolute
        ground.startPoint = WindowsFoundation.Point(x: Float(layers.from.x * w), y: Float(layers.from.y * h))
        ground.endPoint = WindowsFoundation.Point(x: Float(layers.to.x * w), y: Float(layers.to.y * h))
        for (i, c) in layers.gradient.enumerated() {
            let stop = GradientStop()
            stop.color = UI.color(c)
            stop.offset = layers.gradient.count > 1 ? Double(i) / Double(layers.gradient.count - 1) : 0
            ground.gradientStops.append(stop)
        }
        root.background = ground
        showGrain(layers)
        guard !layers.ribbonColors.isEmpty else { return }
        let c = HomeBackgroundShapes.c(width: w, height: h)
        func ribbon(_ i: Int, color: RGB, alpha: Double, width: Double) {
            let path = WinUI.Path()
            path.strokeStartLineCap = .round
            path.strokeEndLineCap = .round
            path.strokeThickness = width
            path.stroke = UI.brush(color, alpha: UI.byte(alpha))
            path.data = HomeMarkGlyph.geometry(HomeBackgroundShapes.ribbonPoints(i, c: c).map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) })
            art.children.append(path)
        }
        for i in HomeBackgroundShapes.ribbons.indices {
            let color = layers.ribbonColors[i % layers.ribbonColors.count]
            if layers.glow {
                ribbon(i, color: color, alpha: 0.18, width: c.lineWidth * 1.9)
                ribbon(i, color: color, alpha: 0.22, width: c.lineWidth * 1.4)
            }
            ribbon(i, color: color, alpha: layers.ribbonAlpha, width: c.lineWidth)
        }
    }
    /// The sand texture over the page as the sidebar draws a theme's grain (CraCore ThemeGrain): black for the Mac's
    /// multiply, white for its screen. Grown only, in steps, so dragging the window's edge doesn't make it again each frame,
    /// and made off the UI thread.
    private func showGrain(_ layers: HomeBackgroundShapes.Layers?) {
        guard let layers, layers.grain > 0 else {
            grainKey = nil
            grain.source = nil
            grain.visibility = .collapsed
            return
        }
        try? Canvas.setZIndex(grain, layers.grainScreens ? 2 : 0)
        func step(_ v: Double) -> Int { (Int((v * scale).rounded(.up)) + 255) / 256 * 256 }
        var key = GrainKey(opacity: layers.grain, screens: layers.grainScreens, scale: scale, width: step(size.width), height: step(size.height))
        if let k = grainKey, k.opacity == key.opacity, k.screens == key.screens, k.scale == key.scale {
            if k.width >= key.width, k.height >= key.height { return }
            key.width = max(key.width, k.width)
            key.height = max(key.height, k.height)
        }
        grainKey = key
        guard let dispatcher = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil else { return }
        let wanted = key
        let queue = UncheckedSendable(value: dispatcher)
        let arrived: @MainActor (Pixels) -> Void = { [weak self] pixels in
            guard let self, self.grainKey == wanted else { return }
            self.grain.source = pixels.bitmap()
            self.grain.width = Double(wanted.width) / wanted.scale
            self.grain.height = Double(wanted.height) / wanted.scale
            self.grain.visibility = .visible
        }
        let done = UncheckedSendable(value: arrived)
        DispatchQueue.global(qos: .userInitiated).async {
            let bgra = ThemeGrain.layer(.sand, width: wanted.width, height: wanted.height, scale: wanted.scale, opacity: wanted.opacity,
                                        isDark: wanted.screens)
            let pixels = Pixels(width: wanted.width, height: wanted.height, bgra: bgra)
            _ = try? queue.value.tryEnqueue { onMain { done.value(pixels) } }
        }
    }
}
