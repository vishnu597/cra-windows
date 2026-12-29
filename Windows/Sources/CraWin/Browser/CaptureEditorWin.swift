import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinSDK
import WinUI

/// A page capture remains editable across Copy, Save and Save to Library. Work on a
/// screen-sized preview, and paint the original only for an export.
@MainActor
final class CaptureEditorWin {
    typealias Image = CaptureRaster.Image
    private let host: HostWindow
    private let png: Data
    private let store: SidebarStore
    private var window: FloatingWindow?
    private let root = Grid()
    private let picture = WinUI.Image()
    private let status = TextBlock()
    private var buttons: [Button] = []
    private var tools: [Easel.Tool: Button] = [:]
    private var colors: [Easel.Shade: Button] = [:]
    private var undo: Button!, redo: Button!, remove: Button!, fill: Button!, crop: Button!
    private var canvas: CaptureCanvas
    private var base: Image?
    private var images: [UUID: Image] = [:]
    private var drag: [Easel.Point] = []
    private var hover: UUID?
    private var painting = false
    private var pending = false
    private var exporting = false
    private var closed = false
    var onClose: () -> Void = {}

    init?(host: HostWindow, png: Data, store: SidebarStore) {
        guard let size = PageCapture.imageSize(png) else { return nil }
        self.host = host
        self.png = png
        self.store = store
        canvas = CaptureCanvas(size: size)
    }

    func show() -> Bool {
        guard let handle = HWND(bitPattern: host.hwnd) else { return false }
        let screen = host.appWindow.clientSize
        let scale = host.scale
        var top = POINT(x: 0, y: 0)
        _ = ClientToScreen(handle, &top)
        let width = max(1, Double(screen.width) / scale)
        let height = max(1, Double(screen.height) / scale)
        let card = CaptureEditorLayout.card(pixels: canvas.size, in: CGSize(width: width, height: max(1, height - 145)))
        let w = min(width, max(810, Double(card.width) + 24))
        let h = min(height, max(335, Double(card.height) + 145))
        let zoom = min((w - 24) / Double(canvas.size.width), max(1, h - 145) / Double(canvas.size.height))
        guard zoom > 0 else { return false }
        picture.width = Double(canvas.size.width) * zoom
        picture.height = Double(canvas.size.height) * zoom
        build()
        guard let panel = try? FloatingWindow(owner: host, content: root) else { return false }
        window = panel
        panel.onClose = { [weak self] in self?.close() }
        let size = SizeInt32(width: Int32((w * scale).rounded()), height: Int32((h * scale).rounded()))
        panel.place(origin: PointInt32(x: top.x + (screen.width - size.width) / 2,
                                       y: top.y + (screen.height - size.height) / 2), size: size)
        panel.show { [weak self] in _ = try? self?.root.focus(.programmatic) }
        status.text = L10n.tr("Capture in Progress")
        let limit = min(1920, max(320, Int(max(picture.width, picture.height) * scale)))
        let bytes = png
        work({
            Pixels.decode(bytes, fitting: limit).map(Self.raster)
        }) { owner, image in
            guard let image else { owner.status.text = L10n.tr("Capture Failed"); return }
            owner.base = image
            owner.canvas.use(.pointer, crop: true)
            owner.refresh()
        }
        return true
    }

    func close() {
        guard !closed else { return }
        closed = true
        let panel = window
        window = nil
        panel?.hide()
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { panel?.destroy() }
        onClose()
    }

    /// The editor may be closed between dispatch and completion. Drop stale bitmaps and
    /// never put a queued copy on the clipboard after its owner has gone away.
    private func work<T: Sendable>(_ job: @escaping @Sendable () -> T,
                                   _ done: @escaping @MainActor (CaptureEditorWin, T) -> Void) {
        guard let dispatcher = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil else { return }
        let target = UncheckedSendable(value: dispatcher)
        let deliver: @MainActor (T) -> Void = { [weak self] result in
            guard let self, !self.closed else { return }
            done(self, result)
        }
        let reply = UncheckedSendable(value: deliver)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = job()
            _ = try? target.value.tryEnqueue { onMain { reply.value(result) } }
        }
    }

    nonisolated private static func raster(_ pixels: Pixels) -> Image {
        Image(width: pixels.width, height: pixels.height, rgba: PNGFile.rgba(fromPremultipliedBGRA: pixels.bgra))
    }

    private func build() {
        root.requestedTheme = .dark
        root.background = UI.brush(30, 31, 35)
        root.isTabStop = true
        for length in [UI.pixels(42), UI.star, UI.pixels(42), UI.pixels(42)] {
            root.rowDefinitions.append(UI.row(length))
        }
        let actions = row(0)
        button(L10n.tr("Copy"), in: actions) { $0.export(.copy) }
        button(L10n.tr("Save As…"), in: actions) { $0.export(.save) }
        button(L10n.tr("Save to Library"), in: actions) { $0.export(.library) }
        button(L10n.tr("Done"), in: actions) { $0.close() }
        status.foreground = UI.brush(205, 211, 227)
        status.verticalAlignment = .center
        status.fontSize = 12
        status.maxWidth = 340
        status.textTrimming = .characterEllipsis
        actions.children.append(status)
        picture.stretch = .fill
        picture.horizontalAlignment = .center
        picture.verticalAlignment = .center
        root.children.append(picture)
        try? Grid.setRow(picture, 1)
        installInput()
        let bar = row(2)
        crop = button(L10n.tr("Crop"), in: bar) { owner in
            if owner.canvas.crop != nil { owner.canvas.clearCrop() }
            else { owner.canvas.use(.pointer, crop: !owner.canvas.cropping) }
            owner.refresh()
        }
        let choices: [(Easel.Tool, String)] = [(.pointer, L10n.tr("Select")), (.ellipse, L10n.tr("Circle")),
            (.rectangle, L10n.tr("Rectangle")), (.arrow, L10n.tr("Arrow")), (.freehand, L10n.tr("Draw")),
            (.text, L10n.tr("Text")), (.image, L10n.tr("Image"))]
        for (tool, title) in choices {
            let b = button(title, in: bar) { $0.choose(tool) }
            ArcTip.set(b, title + " (" + String(tool.key).uppercased() + ")")
            tools[tool] = b
        }
        fill = button(L10n.tr("Outline"), in: bar) { $0.canvas.toggleOutline(); $0.refresh() }
        remove = button(L10n.tr("Delete"), in: bar) { $0.canvas.deleteSelection(); $0.refresh() }
        let palette = row(3)
        undo = button(L10n.tr("Undo"), in: palette) { $0.canvas.undo(); $0.refresh() }
        redo = button(L10n.tr("Redo"), in: palette) { $0.canvas.redo(); $0.refresh() }
        for shade in Easel.pickerRows.flatMap({ $0 }) {
            let swatch = Border()
            swatch.width = 18
            swatch.height = 18
            swatch.cornerRadius = CornerRadius(topLeft: 9, topRight: 9, bottomRight: 9, bottomLeft: 9)
            let hex = Easel.hex(shade, palette: canvas.drawing.palette, dark: false)
            swatch.background = UI.brush(hex)
            let pick = UI.button(swatch, padding: Thickness(left: 5, top: 4, right: 5, bottom: 4)) { [weak self] in
                self?.canvas.tint(shade)
                self?.refresh()
            }
            ArcTip.set(pick, hex)
            try? AutomationProperties.setName(pick, shade.rawValue + " " + hex)
            colors[shade] = pick
            buttons.append(pick)
            palette.children.append(pick)
        }
    }

    private func row(_ index: Int32) -> StackPanel {
        let bar = StackPanel()
        bar.orientation = .horizontal
        bar.spacing = 5
        bar.verticalAlignment = .center
        bar.horizontalAlignment = .center
        let scroll = ScrollViewer()
        scroll.horizontalScrollBarVisibility = .auto
        scroll.verticalScrollBarVisibility = .disabled
        scroll.content = bar
        bar.margin = Thickness(left: 6, top: 0, right: 6, bottom: 0)
        root.children.append(scroll)
        try? Grid.setRow(scroll, index)
        return bar
    }

    @discardableResult
    private func button(_ title: String, in bar: StackPanel, _ action: @escaping @MainActor (CaptureEditorWin) -> Void) -> Button {
        let button = UI.button(title) { [weak self] in
            guard let self, !self.closed else { return }
            action(self)
        }
        button.height = 31
        bar.children.append(button)
        buttons.append(button)
        return button
    }

    private func installInput() {
        picture.pointerPressed.addHandler { [weak self] _, args in
            guard let self, self.base != nil, let args, let p = try? args.getCurrentPoint(self.picture),
                  args.pointer?.pointerDeviceType != .mouse || p.properties?.isLeftButtonPressed == true, (try? self.picture.capturePointer(args.pointer)) == true else { return }
            args.handled = true
            _ = try? self.root.focus(.programmatic)
            let point = self.point(p.position)
            self.canvas.select(at: point)
            self.hover = nil
            self.drag = [point]
            self.refresh()
        }
        picture.pointerMoved.addHandler { [weak self] _, args in
            guard let self, let args, let p = try? args.getCurrentPoint(self.picture) else { return }
            let point = self.point(p.position)
            if !self.drag.isEmpty {
                args.handled = true
                if self.canvas.tool != .freehand, self.drag.count > 1 { self.drag.removeLast() }
                self.drag.append(point)
                self.paint()
            } else if !self.canvas.cropping {
                let picked = self.canvas.picked.map { [$0] } ?? []
                let over = self.canvas.drawing.hoveredShape(at: point, picked: picked, tool: self.canvas.tool)
                if over != self.hover { self.hover = over; self.paint() }
            }
        }
        picture.pointerExited.addHandler { [weak self] _, _ in
            guard let self, self.hover != nil else { return }
            self.hover = nil
            self.paint()
        }
        picture.pointerReleased.addHandler { [weak self] _, args in
            guard let self, !self.drag.isEmpty else { return }
            if let args, let p = try? args.getCurrentPoint(self.picture) {
                args.handled = true
                self.drag.append(self.point(p.position))
                self.canvas.stroke(self.drag)
            }
            self.cancelDrag()
        }
        picture.pointerCanceled.addHandler { [weak self] _, _ in self?.cancelDrag() }
        picture.pointerCaptureLost.addHandler { [weak self] _, _ in self?.cancelDrag() }
        root.keyDown.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            let key = Int32(truncatingIfNeeded: args.key.rawValue)
            if key == 0x1B {
                if !self.drag.isEmpty { self.cancelDrag() }
                else if self.canvas.cropping || self.canvas.tool != .pointer || self.canvas.picked != nil {
                    self.choose(.pointer)
                } else { self.close() }
            } else if GetKeyState(0x11) < 0 {
                switch key {
                case 0x43: self.export(.copy)
                case 0x53: self.export(.save)
                case 0x5A where GetKeyState(0x10) >= 0: self.canvas.undo(); self.refresh()
                case 0x59, 0x5A: self.canvas.redo(); self.refresh()
                default: return
                }
            } else if key == 0x2E {
                self.canvas.deleteSelection()
                self.refresh()
            } else if GetKeyState(0x12) >= 0, (65...90).contains(key), let scalar = UnicodeScalar(Int(key)),
                      let tool = Easel.Tool.picked(byKey: String(scalar).lowercased()) {
                self.choose(tool)
            } else { return }
            args.handled = true
        }
    }

    private func cancelDrag() {
        guard !drag.isEmpty else { return }
        drag = []
        refresh()
    }

    private func point(_ position: WindowsFoundation.Point) -> Easel.Point {
        let x = max(0, min(1, Double(position.x) / picture.width))
        let y = max(0, min(1, Double(position.y) / picture.height))
        return Easel.Point(x * Double(canvas.size.width), y * Double(canvas.size.height))
    }

    private func refresh() {
        let active = UI.brush(48, 94, 171)
        for (tool, button) in tools { button.background = tool == canvas.tool && !canvas.cropping ? active : UI.clear }
        for (shade, button) in colors { button.background = shade == canvas.shade ? active : UI.clear }
        undo.isEnabled = canvas.history.canUndo
        redo.isEnabled = canvas.history.canRedo
        remove.isEnabled = canvas.picked != nil
        crop.background = canvas.cropping || canvas.crop != nil ? active : UI.clear
        fill.background = canvas.outlined ? active : UI.clear
        let size = canvas.crop?.size ?? canvas.size
        let hint = canvas.cropping ? L10n.tr("Drag to crop") : canvas.crop == nil ? "" : L10n.tr("Crop again to reset")
        status.text = "\(Int(size.width)) × \(Int(size.height))   \(hint)"
        hover = nil
        paint()
    }

    /// Coalesce pointer moves during a frame. A late result cannot replace the final stroke.
    private func paint() {
        guard let base else { return }
        if painting { pending = true; return }
        painting = true
        var state = canvas
        if drag.count >= 2 { state.stroke(drag) }
        let snapshot = state, over = hover, assets = images
        work({
            CaptureRaster.render(base, canvas: snapshot, images: assets, preview: true, hovered: over).map { Pixels(raster: $0) }
        }) { owner, pixels in
            owner.painting = false
            if let pixels, let bitmap = pixels.bitmap() { owner.picture.source = bitmap }
            if owner.pending { owner.pending = false; owner.paint() }
        }
    }

    private func choose(_ tool: Easel.Tool) {
        guard let window, base != nil else { return }
        drag = []
        if tool == .image {
            guard let url = WinShell.pickPicture(owner: window.hwnd) else { return }
            work({ () -> Pixels? in
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
                return Pixels.photo(data, fitting: 2048)
            }) { owner, pixels in
                guard let pixels else { owner.status.text = L10n.tr("Couldn’t Load Image"); return }
                owner.insert(pixels, kind: .image(file: UUID().uuidString + ".png"))
            }
        } else if tool == .text {
            let dialog = AppDialog(title: L10n.tr("Text"), actions: [DialogAction(L10n.tr("Add")),
                DialogAction(L10n.tr("Cancel"), role: .cancel)], input: "", requiresInput: true)
            let size = max(16, min(96, Double(canvas.size.width) / 47))
            dialog.present(over: window.dialogOwner) { [weak self, weak dialog] index in
                guard index == 0, let self, let text = dialog?.input else { return }
                let line = String(text.prefix(240))
                self.work({ Pixels.text(line, size: size, weight: 600) }) { owner, pixels in
                    guard let pixels else { return }
                    owner.insert(pixels, kind: .text(line, size: size))
                }
            }
        } else {
            canvas.use(tool)
            refresh()
        }
    }

    private func insert(_ pixels: Pixels, kind: Easel.Item.Kind) {
        let rect = canvas.crop ?? CGRect(origin: .zero, size: canvas.size)
        let fit = min(1, Double(rect.width) * 0.8 / Double(pixels.width), Double(rect.height) * 0.7 / Double(pixels.height))
        let w = Double(pixels.width) * fit, h = Double(pixels.height) * fit
        let frame = Easel.Rect(x: Double(rect.midX) - w / 2, y: Double(rect.midY) - h / 2, width: w, height: h)
        var item = Easel.Item(kind: kind, frame: frame)
        if Easel.takesShade(kind) { item.shade = canvas.shade }
        images[item.id] = Self.raster(pixels)
        canvas.add(item)
        refresh()
    }

    private enum Destination { case copy, save, library }

    private func export(_ target: Destination) {
        guard let window, !exporting, base != nil, drag.isEmpty else { return }
        let path: String?
        if target == .save {
            guard let chosen = WinShell.savePNG(owner: window.hwnd, title: L10n.tr("Save Capture Image"),
                                                fileName: PageCapture.fileName(at: Date())) else { return }
            path = chosen
        } else { path = nil }
        exporting = true
        status.text = L10n.tr("Capture in Progress")
        let source = png, state = canvas, assets = images
        work({ () -> Data? in
            if state.crop == nil && state.drawing.items.isEmpty { return source }
            guard let pixels = Pixels.decode(source), pixels.width == Int(state.size.width), pixels.height == Int(state.size.height),
                  let output = CaptureRaster.render(Self.raster(pixels), canvas: state, images: assets) else { return nil }
            return PortraitCapturePopover.png(output)
        }) { owner, data in
            guard let data else {
                owner.exporting = false
                owner.status.text = L10n.tr("Capture Failed")
                return
            }
            if target == .copy {
                owner.exporting = false
                owner.status.text = WinShell.copy(png: data) ? L10n.tr("Screenshot Copied to Clipboard") : L10n.tr("Capture Failed")
                return
            }
            let folder = MediaScannerWin.url(.captures)
            owner.work({ () -> Bool in
                do {
                    if let path { try data.write(to: URL(fileURLWithPath: path), options: .atomic) }
                    else if let folder { _ = try PageCapture.save(data, in: folder) }
                    else { return false }
                    return true
                } catch { return false }
            }) { editor, ok in
                editor.exporting = false
                guard ok else { editor.status.text = L10n.tr("Failed to Save Capture"); return }
                editor.status.text = target == .library ? L10n.tr("Saved to Library") : L10n.tr("Saved")
                if target == .library, editor.store.settings.mediaLibraryEnabled, editor.store.settings.mediaFolders.contains(.captures) {
                    MediaScannerWin.shared.rescan(editor.store.settings.mediaFolders)
                }
            }
        }
    }
}

extension WebPage {
    /// Capture this exact page, including when it lives in a Little Window or a Peek.
    /// A full page still goes through the bridge's frozen viewport and restore barrier.
    @MainActor func captureImage(fullPage: Bool, done: @escaping @MainActor (Data?) -> Void) {
        let navigation = navigationStarts
        let shoot: @MainActor (String) -> Void = { [weak self] params in
            guard let self, !self.isClosed, self.navigationStarts == navigation else { return done(nil) }
            self.captureScreenshot(params: params) { [weak self] shot, _ in
                guard let self, !self.isClosed, self.navigationStarts == navigation else { return done(nil) }
                done(shot.flatMap(PageCapture.png(screenshot:)))
            }
        }
        guard fullPage else { return shoot(PageCapture.screenshotParams()) }
        sendDevToolsMethod("Page.getLayoutMetrics") { result, _ in
            guard let size = result.flatMap(PageCapture.contentSize(layoutMetrics:)) else { return done(nil) }
            shoot(PageCapture.screenshotParams(fullPageWidth: size.width, height: size.height))
        }
    }
}
