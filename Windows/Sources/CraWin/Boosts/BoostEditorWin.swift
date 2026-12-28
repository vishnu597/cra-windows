import CraCEFWin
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
/// fonts, Size and Case, Zap (BoostPageTools, with its shelf under the page), and Code, which widens the
/// panel to 480 DIPs with a CSS / JS switch, the selector picker and the page's DevTools. Each
/// change goes to WinBoosts at once, and the pages on the site restyle as their windows refresh.
@MainActor
final class BoostEditorWin {
    static let shared = BoostEditorWin()

    private var window: FloatingWindow?
    private weak var owner: BoostToolHost?
    private var hostWindow: HostWindow?
    private var boost = Boost(host: "")
    private var history = BoostHistory()
    private var showingCode = false
    private var codeIsJS = false
    private var showingColors = false
    private var root = Grid()
    /// Controls built from Swift are only wrappers: kept here so their handlers find them.
    private var kept: [AnyObject] = []
    /// The code panel's strip of tools, while the code shows.
    private var toolStrip: StackPanel?
    private weak var codeField: TextBox?
    private var wheel: BoostWheelView?
    /// Zap and the selector picker on the page.
    private let tools = BoostPageTools()

    private static let width = 183.0, codeWidth = 480.0, height = 588.0

    /// The Boost the editor shows, nil while it is closed.
    var editing: UUID? { window == nil ? nil : boost.id }

    private init() {
        tools.onZapped = { [weak self] selectors in self?.change { b in for s in selectors { b.zap(s) } } }
        tools.onUnzap = { [weak self] selector in self?.change { $0.unzap(selector) } }
        tools.onEnded = { [weak self] in self?.build() }
    }

    /// The window the editor is over closes: so does the editor.
    func ownerCloses(_ window: BoostToolHost) { if owner === window { close() } }

    /// The page's DevTools opened or closed (the hammer, Ctrl+Shift+I or their own ✕), told from inside
    /// Chromium's callback: the hammer follows a turn later.
    func devToolsChanged(_ page: WebPage) {
        guard window != nil, showingCode, page === owner?.boostToolPage else { return }
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [weak self] in self?.drawTools() }
    }

    /// Zap's button or the eyedropper: on, off, or over from the other.
    private func toggle(_ tool: BoostPageTools.Tool) {
        if tools.tool == tool { tools.stop() } else if let owner { tools.start(tool, in: owner, zapped: boost.zapped) }
        if tool == .pick { drawTools() } else { build() }
    }

    /// Opens `boost` over `owner`'s window (the same one again keeps its history).
    func open(_ boost: Boost, over owner: BoostToolHost, host: HostWindow) {
        if editing == boost.id, self.owner === owner, hostWindow === host { return }
        close()
        self.boost = boost
        self.owner = owner
        hostWindow = host
        history = BoostHistory()
        showingCode = false
        showingColors = false
        // A content tree of its own: the last window's goes with it.
        root = Grid()
        do {
            let w = try FloatingWindow(owner: host, content: root)
            w.onClose = { [weak self] in self?.close() }
            window = w
        } catch {
            self.owner = nil
            hostWindow = nil
            print("Cra: the Boost editor could not open: \(error)")
            return
        }
        WinBoosts.shared.editorOpened(boost.id)
        build()
        place()
        window?.show { }
    }

    func close() {
        guard let window else { return }
        tools.stop()
        owner = nil
        hostWindow = nil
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
        var b = boost
        edit(&b)
        guard b != boost else { return }
        history.record(boost)
        set(b)
    }

    private func set(_ b: Boost) {
        boost = b
        WinBoosts.shared.update(b)
        tools.show(zapped: b.zapped)
        build()
    }

    private func undo() {
        guard let last = history.popLast() else { return }
        set(last)
    }

    private func setCode(_ on: Bool) {
        if !on, tools.tool == .pick { tools.stop() }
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
        guard window != nil else { return }
        kept = []
        toolStrip = nil
        codeField = nil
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
        menu.horizontalAlignment = .stretch
        menu.horizontalContentAlignment = .center
        try? AutomationProperties.setName(menu, boost.name)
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
        let actions = WinBoosts.shared.library.menu(for: boost)
        var disabled = Set<Int>()
        if !actions.rename { disabled.insert(0) }
        if !actions.reset { disabled.insert(2) }
        if !actions.delete { disabled.insert(3) }
        WinShell.popupMenu(owner: window.hwnd, rows, disabled: disabled) { [weak self] chosen in
            guard let self else { return }
            switch chosen {
            case 0: self.rename()
            case 1: self.change { $0.shuffleAppearance() }
            case 2:
                self.change { b in
                    let enabled = b.enabled
                    b = Boost(id: b.id, host: b.host, name: b.name)
                    b.enabled = enabled
                }
            case 3: self.delete()
            default: break
            }
        }
    }

    private func rename() {
        guard let hostWindow else { return }
        let dialog = AppDialog(title: "Rename this Boost", actions: [DialogAction(L10n.tr("Rename")), DialogAction(L10n.tr("Cancel"), role: .cancel)],
                               input: boost.name, requiresInput: true)
        dialog.present(over: hostWindow) { [weak self, dialog] index in
            guard let self, index == 0, let name = dialog.input?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return }
            self.change { $0.name = name }
        }
    }

    private func delete() {
        guard let hostWindow else { return }
        let dialog = AppDialog(title: "Delete this Boost?", message: "Its changes to \(boost.host) go away.",
                               actions: [DialogAction(L10n.tr("Delete"), role: .destructive), DialogAction(L10n.tr("Cancel"), role: .cancel)])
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
        wheel.onEditing = { [weak self] in self?.editingColors($0) }
        wheel.onPick = { [weak self] hue, strength in self?.edit { $0.hue = hue; $0.strength = strength } }
        wheel.onDarkHue = { [weak self] dark in self?.edit { $0.darkHue = dark } }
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
        // Arc 1.172.2: with something zapped the bolt gives way to the count.
        let zapping = tools.tool == .zap
        let zap = wide("Zap", trailing: "bolt.fill", count: boost.zapped.count, on: zapping, width: 147) { [weak self] in self?.toggle(.zap) }
        ArcTip.set(zap, L10n.tr("Click things on the page to hide them"))
        try? AutomationProperties.setName(zap, boost.zapped.isEmpty ? "Zap" : "Zap, \(boost.zapped.count)")
        column.children.append(zap)
        column.children.append(wide("Code", trailing: "curlybraces", width: 147) { [weak self] in self?.setCode(true) })
        return column
    }

    /// A press, move and release make one undo step. A click that changes nothing makes none.
    private func editingColors(_ active: Bool) {
        let wasEmpty = history.isEmpty
        history.editing(active, current: boost)
        if !active && wasEmpty && !history.isEmpty {
            _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [weak self] in self?.build() }
        }
    }

    private func edit(_ apply: (inout Boost) -> Void) {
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
            let slider = BoostSlider(value: boost[keyPath: key] / 100) { [weak self] v in
                guard let self else { return }
                self.boost[keyPath: key] = v * 100
                WinBoosts.shared.update(self.boost)
            }
            slider.onEditing = { [weak self] in self?.editingColors($0) }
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
        WinShell.popupMenu(owner: window.hwnd, sizes.map { $0 == 1 ? "Original" : "\(Int($0 * 100)) %" }) { [weak self] i in
            guard let self, let i else { return }
            self.change { $0.textScale = sizes[i] }
        }
    }

    private func pickCase() {
        guard let window else { return }
        let cases = Boost.TextCase.allCases
        WinShell.popupMenu(owner: window.hwnd, cases.map(\.title)) { [weak self] i in
            guard let self, let i else { return }
            self.change { $0.textCase = cases[i] }
        }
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
        panel.rowDefinitions.append(UI.row(UI.star))
        // Arc's strip under the code: 69 DIPs, its squares 15 in.
        panel.rowDefinitions.append(UI.row(UI.pixels(69)))
        let field = TextBox()
        field.margin = Thickness(left: 10, top: 10, right: 10, bottom: 0)
        field.acceptsReturn = true
        field.textWrapping = .noWrap
        field.fontFamily = FontFamily("Cascadia Mono, Consolas")
        field.fontSize = 12
        field.isSpellCheckEnabled = false
        field.text = codeIsJS ? boost.js : boost.css
        field.placeholderText = codeIsJS ? "// JavaScript run on \(boost.host)" : "/* CSS for \(boost.host) */"
        let js = codeIsJS
        var first = true
        try? ToolTipService.setToolTip(field, "Ctrl+Space for code suggestions")
        field.previewKeyDown.addHandler { [weak self, weak field] _, args in
            guard let self, let field, let args, Int32(truncatingIfNeeded: args.key.rawValue) == 0x20,
                  GetKeyState(0x11) < 0, GetKeyState(0x12) >= 0 else { return }
            args.handled = true
            self.offerCompletions(field, code: js ? .js : .css)
        }
        field.textChanged.addHandler { [weak self, weak field] _, _ in
            guard let self, let field, field.text != (js ? self.boost.js : self.boost.css) else { return }
            if first { self.history.record(self.boost); first = false }
            if js { self.boost.js = field.text } else { self.boost.css = field.text }
            WinBoosts.shared.update(self.boost)
        }
        kept.append(field)
        panel.children.append(field)
        try? Grid.setRow(field, 0)
        let strip = StackPanel()
        strip.orientation = .horizontal
        strip.spacing = 10
        strip.padding = Thickness(left: 15, top: 0, right: 15, bottom: 0)
        strip.verticalAlignment = .center
        codeField = field
        toolStrip = strip
        drawTools()
        panel.children.append(strip)
        try? Grid.setRow(strip, 1)
        return panel
    }

    private func offerCompletions(_ field: TextBox, code: BoostCode) {
        guard let window, field.selectionLength == 0 else { return }
        let source = field.text
        let caret = Int(field.selectionStart)
        guard caret >= 0 && caret <= source.utf16.count else { return }
        let before = (source as NSString).substring(to: caret)
        let words = Array(code.suggestions(before).prefix(12))
        guard !words.isEmpty else { return }
        let prefix = code.prefix(before).utf16.count
        WinShell.popupMenu(owner: window.hwnd, words) { [weak field] picked in
            guard let field, field.text == source, let picked, words.indices.contains(picked) else { return }
            let word = words[picked]
            let range = NSRange(location: caret - prefix, length: prefix)
            field.text = (source as NSString).replacingCharacters(in: range, with: word)
            _ = try? field.focus(.programmatic)
            try? field.select(Int32(range.location + word.utf16.count), 0)
        }
    }

    /// The code panel's strip: the selector picker, the page's DevTools and, for JavaScript, Refresh this Page.
    /// Drawn on its own, so the code keeps its caret.
    /// ChooseColor edits the RGB part only. Preserve a CSS alpha byte and validate the
    /// selection again after the modal loop in case the editor has been closed or replaced.
    private func pickCodeColor() {
        guard let window, let field = codeField, !codeIsJS else { return }
        let selection = NSRange(location: Int(field.selectionStart), length: Int(field.selectionLength))
        let source = field.text
        guard let range = BoostCode.css.colorRange(in: source, selection: selection),
              let old = BoostCode.CSSColor((source as NSString).substring(with: range)) else {
            _ = try? field.focus(.programmatic)
            return
        }
        var picked: UInt32 = 0
        let initial = Int32(FavoriteTileColors.dialogRGB(tileColor: old.rgb))
        guard cra_choose_color(window.hwnd, initial, &picked) != 0, self.window === window, field === codeField,
              field.text == source, var color = BoostCode.CSSColor(FavoriteTileColors.hex(rgb: picked)) else { return }
        color.opacity = old.opacity
        if color.rgb != old.rgb {
            field.text = (source as NSString).replacingCharacters(in: range, with: color.literal)
            try? field.select(Int32(range.location), Int32(color.literal.utf16.count))
        }
        _ = try? field.focus(.programmatic)
    }

    private func drawTools() {
        guard let strip = toolStrip else { return }
        strip.children.clear()
        let picking = tools.tool == .pick
        strip.children.append(square("eyedropper", on: picking, help: picking ? "Hide Selector Picker" : "Show Selector Picker", width: 38) { [weak self] in
            self?.toggle(.pick)
        })
        let open = owner?.boostToolPage?.devTools.showsOpen ?? false
        strip.children.append(square("hammer", on: open, help: open ? "Hide Developer Tools" : "Show Developer Tools", width: 38) { [weak self] in
            self?.owner?.boostToolPage?.runDevTools(.toggle)
        })
        if !codeIsJS {
            strip.children.append(square("paintpalette.fill", on: false, help: "Change the hex color at the cursor", width: 38) { [weak self] in
                self?.pickCodeColor()
            })
        } else {
            strip.children.append(square("arrow.clockwise", on: false, help: "Refresh this Page", width: 38) { [weak self] in self?.owner?.reloadShownPage() })
        }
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

    /// A 42 × 38 grey button with a glyph, white on the ink while on.
    private func square(_ symbol: String, on: Bool, help: String, width: Double = 42, _ action: @escaping @MainActor () -> Void) -> Button {
        let glyph = FontIcon()
        glyph.glyph = WinGlyph.code(symbol)
        glyph.fontSize = 15
        glyph.foreground = on ? UI.brush(255, 255, 255) : Self.ink
        let b = UI.button(glyph, fill: on ? Self.ink : Self.shade(BoostEditorLook.button), padding: Thickness(left: 0, top: 0, right: 0, bottom: 0), action)
        for key in ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed"] {
            _ = b.resources.insert(key, on ? Self.ink : Self.shade(BoostEditorLook.buttonFill(hovered: true)))
        }
        b.width = width
        b.height = 38
        b.cornerRadius = CornerRadius(topLeft: 9, topRight: 9, bottomRight: 9, bottomLeft: 9)
        ArcTip.set(b, help)
        try? AutomationProperties.setName(b, help)
        return b
    }

    /// `count`: shown in place of the glyph when there is one. `on`: white on the ink.
    private func wide(_ title: String, trailing: String? = nil, count: Int = 0, on: Bool = false, width: Double, _ action: @escaping @MainActor () -> Void) -> Button {
        let line = Grid()
        line.columnDefinitions.append(UI.column(UI.star))
        line.columnDefinitions.append(UI.column(UI.auto))
        let ink = on ? UI.brush(255, 255, 255) : Self.ink
        let words = UI.text(title, size: 13, color: ink)
        words.fontWeight = UWP.FontWeight(weight: 600)
        line.children.append(words)
        if count > 0 {
            let number = UI.text("\(count)", size: 13, color: ink)
            number.fontWeight = UWP.FontWeight(weight: 600)
            line.children.append(number)
            try? Grid.setColumn(number, 1)
        } else if let trailing {
            let glyph = FontIcon()
            glyph.glyph = WinGlyph.code(trailing)
            glyph.fontSize = 13
            glyph.foreground = ink
            line.children.append(glyph)
            try? Grid.setColumn(glyph, 1)
        }
        let b = UI.button(line, fill: on ? Self.ink : Self.shade(BoostEditorLook.button), padding: Thickness(left: 12, top: 0, right: 12, bottom: 0), action)
        for key in ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed"] {
            _ = b.resources.insert(key, on ? Self.ink : Self.shade(BoostEditorLook.buttonFill(hovered: true)))
        }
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
    private var held = false {
        didSet { if oldValue != held { onEditing(held) } }
    }
    var onEditing: (Bool) -> Void = { _ in }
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
        root.pointerCanceled.addHandler { [weak self] _, _ in self?.held = false }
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
