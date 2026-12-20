import CraCore
import Foundation
import UWP
import WinAppSDK
import WinSDK
import WindowsFoundation
import WinUI

/// Arc's Boost editor (the Mac's BoostEditorController, Arc 1.172.1): a light 183 × 588 DIP panel
/// 10 DIPs in from the browser window's right edge and 215 down, over the page. Header: a grey ✕
/// (Done), the Boost's name with its menu (Rename this Boost…, Shuffle, Reset all Edits, Delete
/// this Boost), Undo. Then the colour wheel (CraCore BoostWheel), Invert lightness, Advanced colour
/// controls (Contrast, Brightness, Original Saturation) and Reset to original colours, the 20 "Aa"
/// fonts, Size and Case, and Code, which widens the panel to 480 DIPs with a CSS / JS switch. Each
/// change goes to WinBoosts at once, and the pages on the site restyle as their windows refresh.
@MainActor
final class BoostEditorWin {
    static let shared = BoostEditorWin()

    private var window: FloatingWindow?
    private weak var owner: BrowserWindow?
    private var hostWindow: HostWindow?
    private var boost = Boost(host: "")
    private var history: [Boost] = []
    private var showingCode = false
    private var codeIsJS = false
    private var showingColors = false
    private var root = Grid()
    /// Controls built from Swift are only wrappers: kept here so their handlers find them.
    private var kept: [AnyObject] = []
    private var wheel: BoostWheelView?

    private static let width = 183.0, codeWidth = 480.0, height = 588.0

    /// The Boost the editor shows, nil while it is closed.
    var editing: UUID? { window == nil ? nil : boost.id }

    /// Opens `boost` over `owner`'s window (the same one again keeps its history).
    func open(_ boost: Boost, over owner: BrowserWindow, host: HostWindow) {
        if editing == boost.id { return }
        close()
        self.boost = boost
        self.owner = owner
        hostWindow = host
        history = []
        showingCode = false
        showingColors = false
        // A content tree of its own: the last window's goes with it.
        root = Grid()
        do {
            let w = try FloatingWindow(owner: host, content: root)
            w.onClose = { [weak self] in self?.close() }
            window = w
        } catch {
            print("Cra: the Boost editor could not open: \(error)")
            return
        }
        build()
        place()
        window?.show { }
    }

    func close() {
        guard let window else { return }
        let id = boost.id
        self.window = nil
        // A turn later: Done's click runs inside the window's own messages.
        window.hide()
        let held = kept
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [held] in
            _ = held
            window.destroy()
        }
        kept = []
        wheel = nil
        // A New Boost closed untouched goes again (BoostLibrary.editorClosed, #1857).
        WinBoosts.shared.editorClosed(id)
    }

    private func place() {
        guard let window, let hostWindow, let hwnd = HWND(bitPattern: hostWindow.hwnd) else { return }
        var client = RECT(), origin = POINT(x: 0, y: 0)
        _ = GetClientRect(hwnd, &client)
        _ = ClientToScreen(hwnd, &origin)
        let scale = hostWindow.scale
        let width = showingCode ? Self.codeWidth : Self.width
        let w = Int32((width * scale).rounded()), h = Int32((Self.height * scale).rounded())
        let x = origin.x + client.right - Int32((10 * scale).rounded()) - w
        let top = BoostEditorLook.windowsTop(clientHeight: Double(client.bottom) / scale, panelHeight: Self.height)
        let y = origin.y + Int32((top * scale).rounded())
        window.place(origin: PointInt32(x: x, y: y), size: SizeInt32(width: w, height: h))
    }

    // MARK: Changes

    /// One step of the editor, undoable; saved at once.
    private func change(_ edit: (inout Boost) -> Void) {
        history.append(boost)
        var b = boost
        edit(&b)
        set(b)
    }

    private func set(_ b: Boost) {
        boost = b
        WinBoosts.shared.update(b)
        build()
    }

    private func undo() {
        guard let last = history.popLast() else { return }
        set(last)
    }

    private func setCode(_ on: Bool) {
        showingCode = on
        build()
        place()
    }

    // MARK: Drawing

    private static func shade(_ s: BoostEditorLook.Shade) -> SolidColorBrush {
        UI.brush(UInt8(s.r), UInt8(s.g), UInt8(s.b))
    }

    private static let ink = UI.brush(51, 51, 51)
    private static let secondary = UI.brush(140, 140, 140)

    private func build() {
        kept = []
        root.children.clear()
        root.rowDefinitions.clear()
        root.requestedTheme = .light
        root.background = Self.shade(BoostEditorLook.panel)
        root.rowDefinitions.append(UI.row(UI.pixels(40)))
        root.rowDefinitions.append(UI.row(UI.star))
        let head = showingCode ? codeHeader() : header()
        root.children.append(head)
        try? Grid.setRow(head, 0)
        let body = showingCode ? codeBody() : controls()
        root.children.append(body)
        try? Grid.setRow(body, 1)
    }

    private func header() -> FrameworkElement {
        let row = Grid()
        row.background = Self.shade(BoostEditorLook.header)
        row.columnDefinitions.append(UI.column(UI.pixels(40)))
        row.columnDefinitions.append(UI.column(UI.star))
        row.columnDefinitions.append(UI.column(UI.pixels(40)))
        let done = glyphButton("xmark.circle.fill", size: 18, ink: Self.shade(BoostEditorLook.done), help: "Done") { [weak self] in self?.close() }
        row.children.append(done)
        try? Grid.setColumn(done, 0)

        let name = StackPanel()
        name.orientation = .horizontal
        name.spacing = 4
        let title = UI.text(boost.name, size: 14, color: Self.ink)
        title.fontWeight = UWP.FontWeight(weight: 600)
        name.children.append(title)
        let chevron = FontIcon()
        chevron.glyph = WinGlyph.code("chevron.down")
        chevron.fontSize = 10
        chevron.foreground = Self.ink
        chevron.verticalAlignment = .center
        name.children.append(chevron)
        let menu = UI.button(name, fill: UI.clear, padding: Thickness(left: 4, top: 0, right: 4, bottom: 0)) { [weak self] in self?.showMenu() }
        menu.horizontalAlignment = .center
        row.children.append(menu)
        try? Grid.setColumn(menu, 1)

        let undo = glyphButton("arrow.counterclockwise", size: 14, ink: history.isEmpty ? UI.brush(191, 191, 191) : Self.ink, help: "Undo") { [weak self] in
            self?.undo()
        }
        row.children.append(undo)
        try? Grid.setColumn(undo, 2)
        return row
    }

    private func showMenu() {
        guard let window else { return }
        let rows = ["Rename this Boost…", "Shuffle", "Reset all Edits", "Delete this Boost"]
        switch WinShell.popupMenu(owner: window.hwnd, rows) {
        case 0: rename()
        case 1:
            change {
                $0.hue = Double.random(in: 0..<1)
                $0.strength = Double.random(in: 0.3...0.8)
                $0.font = Int.random(in: 0..<Boost.fonts.count)
            }
        case 2: change { b in b = Boost(id: b.id, host: b.host, name: b.name) }
        case 3: delete()
        default: break
        }
    }

    private func rename() {
        guard let hostWindow else { return }
        let dialog = AppDialog(title: "Rename this Boost", actions: [DialogAction("Rename"), DialogAction("Cancel", role: .cancel)],
                               input: boost.name, requiresInput: true)
        dialog.present(over: hostWindow) { [weak self, dialog] index in
            guard let self, index == 0, let name = dialog.input?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return }
            self.change { $0.name = name }
        }
    }

    private func delete() {
        guard let hostWindow else { return }
        let dialog = AppDialog(title: "Delete this Boost?", message: "Its changes to \(boost.host) go away.",
                               actions: [DialogAction("Delete", role: .destructive), DialogAction("Cancel", role: .cancel)])
        let id = boost.id
        dialog.present(over: hostWindow) { [weak self] index in
            guard index == 0 else { return }
            self?.close()
            WinBoosts.shared.delete(id)
        }
    }

    private func controls() -> FrameworkElement {
        let column = StackPanel()
        column.spacing = 14
        column.width = Self.width
        column.padding = Thickness(left: 18, top: 18, right: 18, bottom: 0)

        let wheel = BoostWheelView(hue: boost.hue, strength: boost.strength, darkHue: boost.darkHue)
        wheel.onPick = { [weak self] hue, strength, first in self?.edit(first) { $0.hue = hue; $0.strength = strength } }
        wheel.onDarkHue = { [weak self] dark, first in self?.edit(first) { $0.darkHue = dark } }
        self.wheel = wheel
        column.children.append(wheel.root)

        let squares = StackPanel()
        squares.orientation = .horizontal
        squares.spacing = 10
        squares.horizontalAlignment = .center
        squares.children.append(square("lightbulb", on: boost.invert, help: "Invert lightness") { [weak self] in
            self?.change { $0.invert.toggle() }
        })
        squares.children.append(square("slider.horizontal.3", on: showingColors, help: "Advanced color controls") { [weak self] in
            guard let self else { return }
            self.showingColors.toggle()
            self.build()
        })
        let reset = square("nosign", on: false, help: "Reset to original colors") { [weak self] in
            self?.change {
                $0.hue = 0; $0.strength = 0; $0.darkHue = BoostWheel.accentOffset; $0.invert = false
                $0.contrast = 50; $0.brightness = 50; $0.saturation = 50
            }
        }
        reset.opacity = boost.colorsUntouched ? 0.45 : 1
        squares.children.append(reset)
        column.children.append(squares)
        if showingColors { column.children.append(advanced()) } else { column.children.append(fonts()) }

        let pair = StackPanel()
        pair.orientation = .horizontal
        pair.spacing = 9
        pair.children.append(wide("Size", width: 69) { [weak self] in self?.pickSize() })
        pair.children.append(wide("Case", width: 69) { [weak self] in self?.pickCase() })
        column.children.append(pair)
        column.children.append(wide("Code", trailing: "curlybraces", width: 147) { [weak self] in self?.setCode(true) })
        return column
    }

    /// A drag's first step goes in the history; its later steps replace it.
    private func edit(_ first: Bool, _ apply: (inout Boost) -> Void) {
        if first { history.append(boost) }
        var b = boost
        apply(&b)
        boost = b
        WinBoosts.shared.update(b)
        wheel?.show(hue: b.hue, strength: b.strength, darkHue: b.darkHue)
    }

    private func advanced() -> FrameworkElement {
        let panel = StackPanel()
        panel.spacing = 6
        let rows: [(String, WritableKeyPath<Boost, Double>)] = [("Contrast", \.contrast), ("Brightness", \.brightness),
                                                                ("Original Saturation", \.saturation)]
        for (title, key) in rows {
            panel.children.append(UI.text(title, size: 12, color: Self.ink))
            var first = true
            let slider = BoostSlider(value: boost[keyPath: key] / 100) { [weak self] v in
                guard let self else { return }
                if first { self.history.append(self.boost); first = false }
                self.boost[keyPath: key] = v * 100
                WinBoosts.shared.update(self.boost)
            }
            kept.append(slider)
            panel.children.append(slider.root)
        }
        return panel
    }

    /// The 20 fonts, 5 to a row, each "Aa" in its face; the picked one on a grey disc. A Mac font
    /// Windows lacks draws in Windows' fallback, as the page will.
    private func fonts() -> FrameworkElement {
        let card = Grid()
        card.background = UI.brush(255, 255, 255)
        card.cornerRadius = CornerRadius(topLeft: 10, topRight: 10, bottomRight: 10, bottomLeft: 10)
        card.padding = Thickness(left: 4, top: 4, right: 4, bottom: 4)
        for _ in 0..<5 { card.columnDefinitions.append(UI.column(UI.pixels(27.8))) }
        for _ in 0..<4 { card.rowDefinitions.append(UI.row(UI.pixels(28))) }
        for (i, name) in Boost.fonts.enumerated() {
            let aa = UI.text("Aa", size: 13, color: Self.ink)
            aa.fontFamily = FontFamily(name.hasPrefix("-") || name.hasPrefix("ui-") ? "Segoe UI" : name)
            let picked = boost.font == i
            let disc = BoostEditorLook.fontDisc(picked: picked, hovered: false).map(Self.shade) ?? UI.clear
            let b = UI.button(aa, fill: disc, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
                self?.change { $0.font = $0.font == i ? nil : i }
            }
            b.width = 26
            b.height = 26
            b.cornerRadius = CornerRadius(topLeft: 13, topRight: 13, bottomRight: 13, bottomLeft: 13)
            ArcTip.set(b, name)
            card.children.append(b)
            try? Grid.setRow(b, Int32(i / 5))
            try? Grid.setColumn(b, Int32(i % 5))
        }
        return card
    }

    private func pickSize() {
        guard let window else { return }
        let sizes = [0.8, 0.9, 1, 1.1, 1.25, 1.5]
        guard let i = WinShell.popupMenu(owner: window.hwnd, sizes.map { $0 == 1 ? "Original" : "\(Int($0 * 100)) %" }) else { return }
        change { $0.textScale = sizes[i] }
    }

    private func pickCase() {
        guard let window else { return }
        let cases = Boost.TextCase.allCases
        guard let i = WinShell.popupMenu(owner: window.hwnd, cases.map(\.title)) else { return }
        change { $0.textCase = cases[i] }
    }

    // MARK: Code

    private func codeHeader() -> FrameworkElement {
        let row = Grid()
        row.background = Self.shade(BoostEditorLook.header)
        let back = UI.button(UI.text("← Back", size: 13, color: Self.ink), fill: UI.clear) { [weak self] in self?.setCode(false) }
        back.horizontalAlignment = .left
        back.margin = Thickness(left: 6, top: 0, right: 0, bottom: 0)
        row.children.append(back)
        let pick = StackPanel()
        pick.orientation = .horizontal
        pick.horizontalAlignment = .center
        pick.verticalAlignment = .center
        for (title, js) in [("CSS", false), ("JS", true)] {
            let on = codeIsJS == js
            let b = UI.button(UI.text(title, size: 12, color: Self.ink), fill: on ? UI.brush(255, 255, 255) : Self.shade(BoostEditorLook.button),
                              padding: Thickness(left: 12, top: 3, right: 12, bottom: 3)) { [weak self] in
                guard let self, self.codeIsJS != js else { return }
                self.codeIsJS = js
                self.build()
            }
            pick.children.append(b)
        }
        row.children.append(pick)
        return row
    }

    private func codeBody() -> FrameworkElement {
        let panel = Grid()
        panel.padding = Thickness(left: 10, top: 10, right: 10, bottom: 10)
        panel.rowDefinitions.append(UI.row(UI.star))
        panel.rowDefinitions.append(UI.row(UI.auto))
        let field = TextBox()
        field.acceptsReturn = true
        field.textWrapping = .noWrap
        field.fontFamily = FontFamily("Cascadia Mono, Consolas")
        field.fontSize = 12
        field.isSpellCheckEnabled = false
        field.text = codeIsJS ? boost.js : boost.css
        field.placeholderText = codeIsJS ? "// JavaScript run on \(boost.host)" : "/* CSS for \(boost.host) */"
        let js = codeIsJS
        var first = true
        field.textChanged.addHandler { [weak self, field] _, _ in
            guard let self else { return }
            if first { self.history.append(self.boost); first = false }
            if js { self.boost.js = field.text } else { self.boost.css = field.text }
            WinBoosts.shared.update(self.boost)
        }
        kept.append(field)
        panel.children.append(field)
        try? Grid.setRow(field, 0)
        if js {
            let reload = UI.button("Refresh this Page") { [weak self] in self?.owner?.reloadShownPage() }
            reload.margin = Thickness(left: 0, top: 8, right: 0, bottom: 0)
            panel.children.append(reload)
            try? Grid.setRow(reload, 1)
        }
        return panel
    }

    // MARK: Parts

    private func glyphButton(_ symbol: String, size: Double, ink: Brush, help: String, _ action: @escaping @MainActor () -> Void) -> Button {
        let glyph = FontIcon()
        glyph.glyph = WinGlyph.code(symbol)
        glyph.fontSize = size
        glyph.foreground = ink
        let b = UI.button(glyph, fill: UI.clear, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0), action)
        b.width = 40
        b.height = 40
        ArcTip.set(b, help)
        try? AutomationProperties.setName(b, help)
        return b
    }

    /// A 42 × 38 grey button with a glyph, darker while on.
    private func square(_ symbol: String, on: Bool, help: String, _ action: @escaping @MainActor () -> Void) -> Button {
        let glyph = FontIcon()
        glyph.glyph = WinGlyph.code(symbol)
        glyph.fontSize = 15
        glyph.foreground = Self.ink
        let b = UI.button(glyph, fill: Self.shade(BoostEditorLook.buttonFill(hovered: on)), padding: Thickness(left: 0, top: 0, right: 0, bottom: 0), action)
        b.width = 42
        b.height = 38
        b.cornerRadius = CornerRadius(topLeft: 9, topRight: 9, bottomRight: 9, bottomLeft: 9)
        ArcTip.set(b, help)
        try? AutomationProperties.setName(b, help)
        return b
    }

    private func wide(_ title: String, trailing: String? = nil, width: Double, _ action: @escaping @MainActor () -> Void) -> Button {
        let line = Grid()
        line.columnDefinitions.append(UI.column(UI.star))
        line.columnDefinitions.append(UI.column(UI.auto))
        let words = UI.text(title, size: 13, color: Self.ink)
        words.fontWeight = UWP.FontWeight(weight: 600)
        line.children.append(words)
        if let trailing {
            let glyph = FontIcon()
            glyph.glyph = WinGlyph.code(trailing)
            glyph.fontSize = 13
            glyph.foreground = Self.ink
            line.children.append(glyph)
            try? Grid.setColumn(glyph, 1)
        }
        let b = UI.button(line, fill: Self.shade(BoostEditorLook.button), padding: Thickness(left: 12, top: 0, right: 12, bottom: 0), action)
        b.width = width
        b.height = 38
        b.horizontalContentAlignment = .stretch
        b.cornerRadius = CornerRadius(topLeft: 9, topRight: 9, bottomRight: 9, bottomLeft: 9)
        return b
    }
}

/// A plain 0…1 slider (this WinUI binding has no Slider): a track, its fill and a round thumb; a
/// press or drag sets the value where the pointer is.
@MainActor
final class BoostSlider {
    let root = Grid()
    private let fill = Border()
    private let thumb = WinUI.Ellipse()
    private var value: Double
    private var held = false
    private let width = 147.0
    private let changed: (Double) -> Void

    init(value: Double, changed: @escaping (Double) -> Void) {
        self.value = min(1, max(0, value))
        self.changed = changed
        root.width = width
        root.height = 20
        root.background = UI.clear
        let track = Border()
        track.height = 4
        track.cornerRadius = CornerRadius(topLeft: 2, topRight: 2, bottomRight: 2, bottomLeft: 2)
        track.background = UI.brush(200, 200, 204)
        track.verticalAlignment = .center
        fill.height = 4
        fill.cornerRadius = CornerRadius(topLeft: 2, topRight: 2, bottomRight: 2, bottomLeft: 2)
        fill.background = UI.brush(242, 164, 86)
        fill.horizontalAlignment = .left
        fill.verticalAlignment = .center
        thumb.width = 16
        thumb.height = 16
        thumb.fill = UI.brush(255, 255, 255)
        thumb.stroke = UI.brush(180, 180, 184)
        thumb.strokeThickness = 1
        thumb.horizontalAlignment = .left
        thumb.verticalAlignment = .center
        for part: FrameworkElement in [track, fill, thumb] {
            part.isHitTestVisible = false
            root.children.append(part)
        }
        root.pointerPressed.addHandler { [weak self] _, args in
            guard let self, let args, let p = try? args.getCurrentPoint(self.root),
                  (try? self.root.capturePointer(args.pointer)) == true else { return }
            args.handled = true
            self.held = true
            self.set(Double(p.position.x))
        }
        root.pointerMoved.addHandler { [weak self] _, args in
            guard let self, self.held, let args, let p = try? args.getCurrentPoint(self.root) else { return }
            args.handled = true
            self.set(Double(p.position.x))
        }
        root.pointerReleased.addHandler { [weak self] _, args in
            args?.handled = true
            self?.held = false
        }
        root.pointerCaptureLost.addHandler { [weak self] _, _ in self?.held = false }
        layout()
    }

    private func set(_ x: Double) {
        value = min(1, max(0, (x - 8) / (width - 16)))
        layout()
        changed(value)
    }

    private func layout() {
        let x = value * (width - 16)
        fill.width = x + 8
        thumb.margin = Thickness(left: x, top: 0, right: 0, bottom: 0)
    }
}
