import CraCEFWin
import CraCore
import Foundation
import UWP
import WinSDK
import WindowsFoundation
import WinUI

/// Arc's Capture in Portrait Mode popover (#1295, the Mac's PortraitCapturePopover): the Capture in Portrait Mode
/// button, a preview of the visible page framed on its background with the watermark switch in its corner, then the
/// site's colour, a colour slider and the desktop wallpaper. The button copies the full-size image (CraCore's
/// PortraitCaptureRaster, Arc's 5088 px wide) and closes it. Geometry from CraCore's `PortraitCapture.Popover`; the
/// choices are remembered between captures (portrait-capture.json). A window of its own so it floats over the page.
@MainActor
final class PortraitCapturePopover {
    typealias L = PortraitCapture.Popover

    struct Source {
        /// The visible page, as the engine painted it.
        var page: PortraitCaptureRaster.Image
        /// The tab's colour (its theme-color), for Use Website Color.
        var siteColor: PortraitCapture.RGB?
        /// Windows' desktop picture, when it has one Cra can read.
        var wallpaper: PortraitCaptureRaster.Image?
    }

    /// The choices, read once and written when they change (Arc keeps them in its defaults).
    static var choices: PortraitCapture.Choices = Stored.load() {
        didSet { Stored.save(choices) }
    }

    /// The button: the choices to draw the image with.
    var onCapture: (PortraitCapture.Choices) -> Void = { _ in }
    var onClose: () -> Void = {}

    private let source: Source
    /// The page and the wallpaper shrunk for the preview once, so a drag on the slider redraws quickly.
    private let previewPage: PortraitCaptureRaster.Image
    private let previewWallpaper: PortraitCaptureRaster.Image?
    private let scale: Double
    private var window: FloatingWindow?
    private let root = Canvas()
    private let button = Button()
    private let preview = WinUI.Image()
    private let watermarkSwitch = Button()
    private let watermarkIcon = WinUI.Image()
    private let websiteDot = Button()
    private let websiteRing = Border()
    private let websiteFill = Border()
    private let wallpaperDot = Button()
    private let wallpaperRing = Border()
    private let wallpaperFill = WinUI.Image()
    private let track = Border()
    private let knob = Border()
    private let sliderHit = Border()
    private var dragging = false
    private var closed = false

    init(owner: HostWindow, source: Source, scale: Double) {
        self.source = source
        self.scale = max(1, scale)
        let pageRect = L.pageRect(for: CGSize(width: CGFloat(Double(source.page.width)), height: CGFloat(Double(source.page.height))))
        previewPage = source.page.shrunk(by: Int(Double(source.page.width) / max(1, Double(pageRect.width) * max(1, scale))))
        previewWallpaper = source.wallpaper.map { $0.shrunk(by: Int(Double($0.width) / (Double(L.preview.width) * max(1, scale)))) }
        build()
        do {
            let window = try FloatingWindow(owner: owner, content: root)
            window.onDeactivate = { [weak self] in self?.close() }
            self.window = window
        } catch {
            print("Cra: the portrait capture popover could not be made: \(error)")
        }
        redraw()
    }

    var isShown: Bool { !closed && window?.isVisible == true }

    /// Shows it beside the page's left edge (`page`, screen pixels), as the Mac hangs it off that edge, centred on the
    /// page's height; inside the page when the screen has no room to its left.
    func show(beside page: RECT) {
        guard let window else { return }
        let w = Int32((Double(L.size.width) * scale).rounded()), h = Int32((Double(L.size.height) * scale).rounded())
        let gap = Int32((8 * scale).rounded())
        var area = RECT(left: page.left - w - gap, top: page.top, right: page.right, bottom: page.bottom)
        var info = MONITORINFO()
        info.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
        var middle = POINT(x: page.left, y: (page.top + page.bottom) / 2)
        if GetMonitorInfoW(MonitorFromPoint(middle, DWORD(MONITOR_DEFAULTTONEAREST)), &info) { area = info.rcWork }
        middle.y = min(max(middle.y - h / 2, area.top), max(area.top, area.bottom - h))
        let x = page.left - w - gap >= area.left ? page.left - w - gap : page.left + gap
        window.place(origin: PointInt32(x: x, y: middle.y), size: SizeInt32(width: w, height: h))
        window.show { [weak self] in _ = try? self?.button.focus(.programmatic) }
    }

    func close() {
        guard !closed else { return }
        closed = true
        window?.destroy()
        window = nil
        onClose()
    }

    // MARK: Building

    private func place(_ element: FrameworkElement, _ rect: CGRect) {
        element.width = Double(rect.width)
        element.height = Double(rect.height)
        try? Canvas.setLeft(element, Double(rect.minX))
        try? Canvas.setTop(element, Double(rect.minY))
        root.children.append(element)
    }

    private static func round(_ r: Double) -> CornerRadius { CornerRadius(topLeft: r, topRight: r, bottomRight: r, bottomLeft: r) }

    private func build() {
        let dark = WinAppearance.isDark
        root.width = Double(L.size.width)
        root.height = Double(L.size.height)
        root.requestedTheme = dark ? .dark : .light
        root.background = dark ? UI.brush(44, 44, 48) : UI.brush(246, 246, 247)

        // Arc's dark button: #272727 to #161616 top to bottom, a light top edge, 8 corners, a 13 title.
        let fill = LinearGradientBrush()
        fill.startPoint = WindowsFoundation.Point(x: 0, y: 0)
        fill.endPoint = WindowsFoundation.Point(x: 0, y: 1)
        for (offset, v) in [(0.0, UInt8(39)), (1.0, UInt8(22))] {
            let stop = GradientStop()
            stop.color = UWP.Color(a: 255, r: v, g: v, b: v)
            stop.offset = offset
            fill.gradientStops.append(stop)
        }
        button.content = UI.text(L10n.tr("Capture in Portrait Mode"), size: 13, color: UI.brush(255, 255, 255, alpha: 217), trimmed: false)
        button.background = fill
        button.borderBrush = UI.brush(255, 255, 255, alpha: 56)
        button.borderThickness = Thickness(left: 0, top: 1, right: 0, bottom: 0)
        button.cornerRadius = Self.round(8)
        button.horizontalContentAlignment = .center
        button.verticalContentAlignment = .center
        button.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        // Over the page, a release-mode click loses its release (UI.button).
        button.clickMode = .press
        _ = button.resources.insert("ButtonBackgroundPointerOver", fill)
        _ = button.resources.insert("ButtonForegroundPointerOver", UI.brush(255, 255, 255))
        _ = button.resources.insert("ButtonBackgroundPressed", UI.brush(17, 17, 17))
        button.click.addHandler { [weak self] _, _ in self?.capture() }
        place(button, L.button)

        preview.stretch = .fill
        preview.isHitTestVisible = false
        place(preview, L.preview)

        // The watermark switch: the mark in a pale rounded square, struck through when it is off.
        watermarkSwitch.background = UI.brush(255, 255, 255, alpha: 36)
        watermarkSwitch.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        watermarkSwitch.cornerRadius = Self.round(8)
        watermarkSwitch.padding = Thickness(left: 6, top: 6, right: 6, bottom: 6)
        watermarkSwitch.clickMode = .press
        watermarkIcon.stretch = .uniform
        watermarkSwitch.content = watermarkIcon
        watermarkSwitch.click.addHandler { [weak self] _, _ in self?.pick { $0.hidesWatermark.toggle() } }
        place(watermarkSwitch, L.watermarkSwitch)

        // The website dot, the slider and the wallpaper dot on one line; a chosen dot sits in a white ring.
        dot(websiteDot, ring: websiteRing, fill: websiteFill, x: L.websiteDotX, size: L.dot, label: "Use Website Color") { [weak self] in
            self?.pick { $0.background = .website }
        }
        dot(wallpaperDot, ring: wallpaperRing, fill: wallpaperFill, x: L.wallpaperDotX, size: L.wallpaperDot, label: "Use Desktop Wallpaper") { [weak self] in
            guard self?.source.wallpaper != nil else { return }
            self?.pick { $0.background = .wallpaper }
        }
        if let w = previewWallpaper {
            let side = Int((Double(L.wallpaperDot) * scale).rounded())
            let square = Pixels(raster: w.shrunk(by: min(w.width, w.height) / max(1, side))).squareCrop()
            wallpaperFill.source = square.rounded(radius: Double(square.width) / 2).bitmap()
        }

        let brush = LinearGradientBrush()
        brush.startPoint = WindowsFoundation.Point(x: 0, y: 0.5)
        brush.endPoint = WindowsFoundation.Point(x: 1, y: 0.5)
        let stops = PortraitCapture.sliderStops
        for (i, c) in stops.enumerated() {
            let stop = GradientStop()
            stop.color = Self.color(c)
            stop.offset = Double(i) / Double(stops.count - 1)
            brush.gradientStops.append(stop)
        }
        track.background = brush
        track.cornerRadius = Self.round(Double(L.slider.height) / 2)
        track.isHitTestVisible = false
        place(track, L.slider)
        knob.background = UI.brush(255, 255, 255)
        knob.borderBrush = UI.brush(0, 0, 0, alpha: 50)
        knob.borderThickness = Thickness(left: 0.5, top: 0.5, right: 0.5, bottom: 0.5)
        knob.cornerRadius = Self.round(Double(L.knob) / 2)
        knob.isHitTestVisible = false
        place(knob, CGRect(x: 0, y: L.slider.midY - L.knob / 2, width: L.knob, height: L.knob))
        sliderHit.background = UI.clear
        sliderHit.pointerPressed.addHandler { [weak self] _, args in
            guard let self, let args, let point = try? args.getCurrentPoint(self.root),
                  (try? self.sliderHit.capturePointer(args.pointer)) == true else { return }
            args.handled = true
            self.dragging = true
            self.pickColor(atX: Double(point.position.x))
        }
        sliderHit.pointerMoved.addHandler { [weak self] _, args in
            guard let self, self.dragging, let args, let point = try? args.getCurrentPoint(self.root) else { return }
            args.handled = true
            self.pickColor(atX: Double(point.position.x))
        }
        sliderHit.pointerReleased.addHandler { [weak self] _, args in
            args?.handled = true
            self?.dragging = false
        }
        sliderHit.pointerCaptureLost.addHandler { [weak self] _, _ in self?.dragging = false }
        place(sliderHit, L.slider.insetBy(dx: -2, dy: -6))

        root.keyDown.addHandler { [weak self] _, args in
            guard let args, Int32(truncatingIfNeeded: args.key.rawValue) == 0x1B else { return }  // Escape
            args.handled = true
            self?.close()
        }
    }

    private func dot(_ button: Button, ring: Border, fill: FrameworkElement, x: CGFloat, size: CGFloat, label: String,
                     _ action: @escaping @MainActor () -> Void) {
        let grid = Grid()
        grid.width = Double(L.ring)
        grid.height = Double(L.ring)
        ring.background = UI.brush(255, 255, 255)
        ring.cornerRadius = Self.round(Double(L.ring) / 2)
        fill.horizontalAlignment = .center
        fill.verticalAlignment = .center
        fill.width = Double(size)
        fill.height = Double(size)
        grid.children.append(ring)
        grid.children.append(fill)
        button.content = grid
        button.background = UI.clear
        button.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        button.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        button.cornerRadius = Self.round(Double(L.ring) / 2)
        button.clickMode = .press
        _ = button.resources.insert("ButtonBackgroundPointerOver", UI.clear)
        _ = button.resources.insert("ButtonBackgroundPressed", UI.clear)
        try? AutomationProperties.setName(button, label)
        button.click.addHandler { _, _ in action() }
        place(button, CGRect(x: x - L.ring / 2, y: L.choiceMidY - L.ring / 2, width: L.ring, height: L.ring))
    }

    // MARK: Choices

    private func pick(_ change: (inout PortraitCapture.Choices) -> Void) {
        var c = Self.choices
        change(&c)
        guard c != Self.choices else { return }
        Self.choices = c
        redraw()
    }

    private func pickColor(atX x: Double) {
        pick {
            $0.background = .color
            $0.colorPosition = L.sliderPosition(atX: CGFloat(x))
        }
    }

    private func redraw() {
        let c = Self.choices
        let image = PortraitCaptureRaster.preview(page: previewPage, siteColor: source.siteColor, choices: c,
                                                  wallpaper: previewWallpaper, pixelScale: scale)
        preview.source = Pixels(raster: image).bitmap()
        watermarkIcon.source = Self.switchIcon(on: !c.hidesWatermark, side: Int((Double(L.watermarkSwitch.width - 12) * scale).rounded()))
        try? AutomationProperties.setName(watermarkSwitch, c.hidesWatermark ? "Show Watermark" : "Hide Watermark")
        let site = source.siteColor ?? PortraitCapture.sliderColor(at: c.colorPosition)
        websiteFill.background = SolidColorBrush(Self.color(site))
        let websiteChosen = c.background == .website
        let wallpaperChosen = c.background == .wallpaper && source.wallpaper != nil
        websiteRing.opacity = websiteChosen ? 1 : 0
        wallpaperRing.opacity = wallpaperChosen ? 1 : 0
        let shrink = { (chosen: Bool, size: CGFloat) in Double(chosen ? min(size, L.ring - 7) : size) }
        websiteFill.cornerRadius = Self.round(shrink(websiteChosen, L.dot) / 2)
        websiteFill.width = shrink(websiteChosen, L.dot)
        websiteFill.height = shrink(websiteChosen, L.dot)
        wallpaperFill.width = shrink(wallpaperChosen, L.wallpaperDot)
        wallpaperFill.height = shrink(wallpaperChosen, L.wallpaperDot)
        if source.wallpaper == nil {
            wallpaperFill.opacity = 0
            wallpaperDot.background = UI.brush(128, 128, 128, alpha: 77)
            wallpaperDot.isEnabled = false
        }
        try? Canvas.setLeft(knob, Double(L.knobCenterX(for: c.colorPosition) - L.knob / 2))
    }

    private func capture() {
        let choices = Self.choices
        close()
        onCapture(choices)
    }

    // MARK: Pictures

    private static func color(_ c: PortraitCapture.RGB) -> UWP.Color {
        let b = c.bytes.map { UInt8(min(max($0, 0), 255)) }
        return UWP.Color(a: 255, r: b[0], g: b[1], b: b[2])
    }

    /// Cra's mark, beside Cra.exe (resources/brand, copied by build.ps1).
    nonisolated static func markPNG() -> Data? {
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        return try? Data(contentsOf: exe.appendingPathComponent("brand").appendingPathComponent("cra-mark-mono.png"))
    }

    /// The switch's glyph: the mark in white at 85 %, with a slash through it when the watermark is off.
    private static func switchIcon(on: Bool, side: Int) -> WriteableBitmap? {
        guard side > 0 else { return nil }
        var mark = markPNG().flatMap { Pixels.decode($0, side: side) }?.tinted(r: 255, g: 255, b: 255, opacity: 0.85)
            ?? Pixels(width: side, height: side, bgra: [UInt8](repeating: 0, count: side * side * 4))
        guard !on else { return mark.bitmap() }
        // From the top right to the bottom left, 1.5 points wide with round ends, white at 85 %.
        var bgra = mark.bgra
        let s = Double(side), inset = s / 20, half = 0.75 * s / 20
        let (ax, ay, bx, by) = (s - inset, inset, inset, s - inset)
        for y in 0..<side {
            for x in 0..<side {
                let px = Double(x) + 0.5, py = Double(y) + 0.5
                let t = min(1, max(0, ((px - ax) * (bx - ax) + (py - ay) * (by - ay)) / ((bx - ax) * (bx - ax) + (by - ay) * (by - ay))))
                let dx = px - (ax + t * (bx - ax)), dy = py - (ay + t * (by - ay))
                let cover = min(1, max(0, half + 0.5 - (dx * dx + dy * dy).squareRoot())) * 0.85
                guard cover > 0 else { continue }
                let i = (y * side + x) * 4
                for k in 0..<4 { bgra[i + k] = UInt8(min(255, (255 * cover + Double(bgra[i + k]) * (1 - cover)).rounded())) }
            }
        }
        mark = Pixels(width: side, height: side, bgra: bgra)
        return mark.bitmap()
    }

    /// "Captured with Cra" for the copied image, white on clear, 64 px tall (the Mac's 32 point watermark at 2x,
    /// shrunk to its 60 px in the image). Any thread.
    nonisolated static func watermark() -> PortraitCaptureRaster.Image? {
        guard let text = Pixels.text("Captured with Cra", size: 44, weight: 600) else { return nil }
        let mark = markPNG().flatMap { Pixels.decode($0, side: 64) }
        return PortraitCaptureRaster.watermark(mark: mark.map(PortraitCaptureRaster.Image.init(pixels:)),
                                               text: PortraitCaptureRaster.Image(pixels: text), height: 64)
    }

    /// The image as a compressed PNG (WIC's, cra_png_encode), else CraCore's stored one. Any thread.
    nonisolated static func png(_ image: PortraitCaptureRaster.Image) -> Data? {
        var length = 0
        let encoded = image.rgba.withUnsafeBufferPointer { cra_png_encode($0.baseAddress, Int32(image.width), Int32(image.height), &length) }
        guard let encoded, length > 0 else { return PNGFile.encode(rgba: image.rgba, width: image.width, height: image.height) }
        defer { cra_data_free(encoded) }
        return Data(bytes: encoded, count: length)
    }

    /// Windows' desktop picture (Control Panel ▸ Desktop's WallPaper), at most `maxSide` a side; nil for a slideshow
    /// or a plain colour, which leave no file Cra can read.
    static func wallpaper(maxSide: Int) -> PortraitCaptureRaster.Image? {
        guard let path = WinRegistry.string("Control Panel\\Desktop", "WallPaper"), !path.isEmpty,
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let pixels = Pixels.decode(data, fitting: maxSide) else { return nil }
        return PortraitCaptureRaster.Image(pixels: pixels)
    }

    /// The choices on disk, under Arc's names.
    private struct Stored: Codable {
        var portraitCaptureBackground: Int
        var portraitCaptureColorPercentage: Double
        var portraitCaptureHidesWatermark: Bool

        static var file: URL { WinPaths.supportDir.appendingPathComponent("portrait-capture.json") }

        static func load() -> PortraitCapture.Choices {
            guard let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Stored.self, from: data) else {
                return PortraitCapture.Choices()
            }
            return PortraitCapture.Choices(background: PortraitCapture.Background(rawValue: s.portraitCaptureBackground) ?? .website,
                                           colorPosition: s.portraitCaptureColorPercentage, hidesWatermark: s.portraitCaptureHidesWatermark)
        }

        static func save(_ c: PortraitCapture.Choices) {
            let s = Stored(portraitCaptureBackground: c.background.rawValue, portraitCaptureColorPercentage: c.colorPosition,
                           portraitCaptureHidesWatermark: c.hidesWatermark)
            try? JSONEncoder().encode(s).write(to: file, options: .atomic)
        }
    }
}

extension PortraitCaptureRaster.Image {
    /// From the bridge's premultiplied BGRA. Only an opaque picture's colours come over as they are; a glyph's
    /// coverage is in its alpha, which is all the watermark reads.
    init(pixels: Pixels) {
        self.init(width: pixels.width, height: pixels.height, rgba: pixels.rgba)
    }
}

extension Pixels {
    /// For XAML: straight RGBA made premultiplied BGRA.
    init(raster: PortraitCaptureRaster.Image) {
        var out = raster.rgba
        for i in stride(from: 0, to: out.count, by: 4) {
            let a = Int(out[i + 3])
            let r = out[i], b = out[i + 2]
            out[i] = UInt8(Int(b) * a / 255)
            out[i + 1] = UInt8(Int(out[i + 1]) * a / 255)
            out[i + 2] = UInt8(Int(r) * a / 255)
        }
        self.init(width: raster.width, height: raster.height, bgra: out)
    }
}
