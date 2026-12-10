import CraCore
import Foundation
import UWP
import WinUI

/// Arc's theme editor (the Mac's SpaceStyleEditor), which Edit Theme Color… opens beside the
/// sidebar: the colour pad with Auto / Light / Dark on top and − / + at the bottom, nine preset
/// swatches between paging arrows (SpaceColorPresets), the intensity and the grain. Every change
/// shows in the space at once (SidebarStore.previewTheme) and is written when the editor closes,
/// as in Arc. The theme comes from the pad's state through SpaceThemeVariants, as on the Mac.
/// Every control is kept here (a WinRT control made in Swift is only a wrapper).
@MainActor
final class SpaceStyleEditorView {
    static let padSide = 340.0
    /// The page shown last (Arc: currentThemeEditorPresetPage) while Cra runs.
    private static var lastPage = 0

    let flyout = Flyout()
    private let card = Border()
    private let column = StackPanel()
    private let pad = Grid()
    private let padFill = Border()
    private let padDots = WinUI.Image()
    /// The ink the dots were drawn in (they're drawn again when it or the screen's scale changes).
    private var dotsDrawn: (light: Bool, scale: Double)?
    private let knobs = Canvas()
    private let hint = TextBlock()
    private let appearanceRow = StackPanel()
    private var appearanceButtons: [(value: String, button: Button)] = []
    private let minus = Button()
    private let plus = Button()
    /// The pad's first colour as a hex code (SpaceThemeHex, #1454), on its tile.
    private let hexTile = Border()
    private let hexField = TextBox()
    private var hexFocused = false
    /// The card is light: the field's ink is black.
    private var hexLight = false
    private let swatchRow = StackPanel()
    private let previous = Button()
    private let next = Button()
    private let swatches = StackPanel()
    private var intensity: ThemeWaveSlider!
    private var grain: ThemeGrainDial!
    private var labels: [TextBlock] = []
    private var icons: [FontIcon] = []
    private var knobViews: [(view: Grid, scale: CompositeTransform)] = []
    /// The knob under the pointer (Arc's PadWheel knob grows under it).
    private var hovered: Int?

    /// Each change, drawn at once (a space's previewTheme, or the Create a Space draft), and the
    /// editor closing.
    private let onChange: @MainActor (SpaceTheme) -> Void
    private let onClose: @MainActor () -> Void
    private var key: [String]
    /// Where + , − and a drag put the second and third colours (Arc's `wheel`, #632).
    private var wheel: SpaceColorWheel.Wheel
    private var appearance: String
    private var page: Int
    /// The knob a press holds (0 is the main colour).
    private var held: Int?
    /// A press that began on a knob, where: it only takes the knob until the pointer moves 3 DIPs (#1330).
    private var pressedOnKnob: (x: Double, y: Double)?

    /// The editor on a space: it wears each change (SidebarStore.previewTheme), which is written
    /// when the editor closes.
    convenience init(store: SidebarStore, space: Space) {
        let id = space.id
        // A space imported from Arc opens on the dots Arc's editor shows, not its baked stops (#1330).
        let arcPad = WindowsImportSource.Folders(environment: ProcessInfo.processInfo.environment)
            .flatMap { WindowsImportSource.arcThemePad(for: space.theme, in: $0) }
        self.init(theme: space.theme, pad: arcPad) { theme in
            store.previewTheme(theme, forSpace: id)
        } onClose: {
            store.endThemePreview(forSpace: id, keep: true)
        }
    }

    /// `opened`: the pad to open on instead of the theme's own (Arc's dots for a space imported from it, #1330).
    init(theme: SpaceTheme, pad opened: ThemePad? = nil, onChange: @escaping @MainActor (SpaceTheme) -> Void,
         onClose: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        self.onClose = onClose
        let opened = opened ?? theme.pad
        key = opened.key
        wheel = opened.wheel
        appearance = theme.appearance
        page = SpaceColorPresets.page(of: key) ?? (SpaceColorPresets.pages.indices.contains(Self.lastPage) ? Self.lastPage : 0)

        column.orientation = .vertical
        column.spacing = 14
        column.width = 355
        column.padding = Thickness(left: 7.5, top: 9, right: 7.5, bottom: 16)

        // The pad: a rounded field, the knobs over it, the appearance toggles and − / +.
        pad.width = Self.padSide
        pad.height = Self.padSide
        padFill.cornerRadius = CornerRadius(topLeft: 8, topRight: 8, bottomRight: 8, bottomLeft: 8)
        pad.children.append(padFill)
        // Arc's dots: 1 pt every 4 pt, at the ink × 0.12.
        padDots.width = Self.padSide
        padDots.height = Self.padSide
        padDots.stretch = .fill
        padDots.isHitTestVisible = false
        pad.children.append(padDots)
        pad.loaded.addHandler { [weak self] _, _ in self?.drawDots() }
        hint.text = "Tap to pick a color for this space"
        hint.fontSize = 13
        hint.horizontalAlignment = .center
        hint.verticalAlignment = .center
        hint.isHitTestVisible = false
        pad.children.append(hint)
        knobs.background = UI.clear
        knobs.width = Self.padSide
        knobs.height = Self.padSide
        pad.children.append(knobs)
        knobs.pointerPressed.addHandler { [weak self] _, args in
            guard let self, let args, let point = try? args.getCurrentPoint(self.knobs),
                  (try? self.knobs.capturePointer(args.pointer)) == true else { return }
            args.handled = true
            let at = (x: Double(point.position.x), y: Double(point.position.y))
            self.held = self.knob(at: at)
            // A press on a knob takes it; one on the empty pad brings the main knob there (#754, #1330).
            if self.knobUnder(at) != nil { self.pressedOnKnob = at } else { self.place(at: at) }
            self.scaleKnobs()
        }
        knobs.pointerMoved.addHandler { [weak self] _, args in
            guard let self, let args, let point = try? args.getCurrentPoint(self.knobs) else { return }
            let at = (x: Double(point.position.x), y: Double(point.position.y))
            guard self.held != nil else {
                self.hover(self.knobUnder(at))
                return
            }
            args.handled = true
            if let start = self.pressedOnKnob {
                guard SpaceColorWheel.pressMoves(onKnob: true, from: CGPoint(x: start.x, y: start.y), to: CGPoint(x: at.x, y: at.y))
                else { return }
                self.pressedOnKnob = nil
            }
            self.place(at: at)
        }
        knobs.pointerExited.addHandler { [weak self] _, _ in self?.hover(nil) }
        knobs.pointerReleased.addHandler { [weak self] _, args in
            args?.handled = true
            self?.release()
        }
        knobs.pointerCaptureLost.addHandler { [weak self] _, _ in self?.release() }

        appearanceRow.orientation = .horizontal
        appearanceRow.spacing = 7.5
        appearanceRow.horizontalAlignment = .center
        appearanceRow.verticalAlignment = .top
        appearanceRow.margin = Thickness(left: 0, top: 24, right: 0, bottom: 0)
        for (value, glyph, name) in [("auto", "", "Auto"), ("light", "\u{E706}", "Light"), ("dark", "\u{E708}", "Dark")] {
            let content: UIElement
            if glyph.isEmpty { content = label("A", size: 13) } else { content = icon(glyph) }
            let b = UI.button(content, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
                self?.appearance = value
                self?.changed()
            }
            b.width = 32
            b.height = 32
            b.cornerRadius = CornerRadius(topLeft: 8, topRight: 8, bottomRight: 8, bottomLeft: 8)
            try? ToolTipService.setToolTip(b, name)
            try? AutomationProperties.setName(b, name)
            appearanceButtons.append((value, b))
            appearanceRow.children.append(b)
        }
        pad.children.append(appearanceRow)

        let padButtons = StackPanel()
        padButtons.orientation = .horizontal
        padButtons.spacing = 16
        padButtons.horizontalAlignment = .center
        padButtons.verticalAlignment = .bottom
        padButtons.margin = Thickness(left: 0, top: 0, right: 0, bottom: 20)
        for (b, glyph, name) in [(minus, "\u{E738}", "Remove a color"), (plus, "\u{E710}", "Add a color")] {
            b.content = icon(glyph)
            b.background = UI.clear
            b.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
            try? AutomationProperties.setName(b, name)
            padButtons.children.append(b)
        }
        // − takes the last colour too: an empty pad is Arc's colourless theme (#300).
        minus.click.addHandler { [weak self] _, _ in
            guard let self, SpaceColorWheel.canRemove(self.key.count) else { return }
            self.key = SpaceColorWheel.removing(from: self.key, wheel: self.wheel)
            self.changed()
        }
        plus.click.addHandler { [weak self] _, _ in
            guard let self else { return }
            (self.key, self.wheel) = SpaceColorWheel.adding(to: self.key, wheel: self.wheel)
            self.changed()
        }
        pad.children.append(padButtons)
        buildHexField()
        column.children.append(pad)

        // Nine swatches between the paging arrows.
        swatchRow.orientation = .horizontal
        swatchRow.horizontalAlignment = .center
        swatches.orientation = .horizontal
        swatches.spacing = 5.5
        swatches.verticalAlignment = .center
        for (b, glyph, name, step) in [(previous, "\u{E76B}", "Move to previous preset page.", -1), (next, "\u{E76C}", "Move to next preset page.", 1)] {
            b.content = icon(glyph, size: 13)
            b.background = UI.clear
            b.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
            b.width = 36
            try? AutomationProperties.setName(b, name)
            b.click.addHandler { [weak self] _, _ in self?.turnPage(by: step) }
        }
        swatchRow.children.append(previous)
        swatchRow.children.append(swatches)
        swatchRow.children.append(next)
        column.children.append(swatchRow)

        // The intensity's wave and the grain's dial, side by side as in Arc (no labels).
        intensity = ThemeWaveSlider(value: theme.intensity) { [weak self] in self?.changed() }
        grain = ThemeGrainDial(value: theme.noise, texture: theme.texture) { [weak self] in self?.changed() }
        let controls = Grid()
        controls.columnDefinitions.append(UI.column(UI.star))
        controls.columnDefinitions.append(UI.column(UI.pixels(ThemeGrainDial.side)))
        controls.height = ThemeGrainDial.side
        controls.margin = Thickness(left: 17, top: 0, right: 23, bottom: 0)
        try? AutomationProperties.setName(intensity.root, "Intensity")
        try? AutomationProperties.setName(grain.root, "Grain")
        intensity.root.verticalAlignment = .center
        controls.children.append(intensity.root)
        controls.children.append(grain.root)
        try? Grid.setColumn(grain.root, 1)
        column.children.append(controls)

        card.child = column
        card.cornerRadius = CornerRadius(topLeft: 22, topRight: 22, bottomRight: 22, bottomLeft: 22)
        flyout.content = card
        flyout.placement = .rightEdgeAlignedTop
        // A windowed popup: over the page's own window, which XAML inside the island would sit under.
        flyout.shouldConstrainToRootBounds = false
        flyout.closed.addHandler { [weak self] _, _ in self?.onClose() }
        fillSwatches()
        refresh(theme)
    }

    /// Opens beside `anchor` (the sidebar), the editor's card against its edge.
    /// The pad's first colour as a hex code in its bottom-left corner, across from − and + (the Mac's HexField, #1454,
    /// Discussion #1308; not in Arc). A code typed there and Return is the space's colour, exactly; two or three codes
    /// are the gradient's colours (SpaceThemeHex). Anything else, or leaving the field without Return, puts the pad's
    /// colour back. The card's ink at the opacities of its other controls, on a tile like the appearance toggles'.
    private func buildHexField() {
        hexField.fontFamily = FontFamily("Cascadia Mono, Consolas")
        hexField.fontSize = 12
        hexField.fontWeight = UWP.FontWeight(weight: 500)
        hexField.placeholderText = "#Hex"
        hexField.minHeight = 0
        hexField.minWidth = 0
        hexField.width = 80
        hexField.height = 24
        hexField.padding = Thickness(left: 7, top: 3, right: 7, bottom: 0)
        hexField.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        hexField.background = UI.clear
        hexField.isSpellCheckEnabled = false
        hexField.isTextPredictionEnabled = false
        for key in ["TextControlBackgroundFocused", "TextControlBackgroundPointerOver", "TextControlBorderBrushFocused",
                    "TextControlBorderBrushPointerOver", "TextControlBackground", "TextControlBorderBrush"] {
            _ = hexField.resources.insert(key, UI.clear)
        }
        ArcTip.set(hexField, "Type a hex code and press Return. Two or three codes make a gradient.")
        try? AutomationProperties.setName(hexField, "Hex color")
        hexField.previewKeyDown.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            switch Int32(truncatingIfNeeded: args.key.rawValue) {
            case 0x0D:  // Return
                self.enterHex()
                args.handled = true
            case 0x1B:  // Escape: the pad's colour back, and the editor closes as from anywhere in it.
                self.hexField.text = SpaceThemeHex.shown(self.key)
            default:
                return
            }
        }
        hexField.gotFocus.addHandler { [weak self] _, _ in
            self?.hexFocused = true
            self?.paintHex()
        }
        hexField.lostFocus.addHandler { [weak self] _, _ in
            guard let self else { return }
            self.hexFocused = false
            self.hexField.text = SpaceThemeHex.shown(self.key)
            self.paintHex()
        }
        hexTile.child = hexField
        hexTile.cornerRadius = CornerRadius(topLeft: 8, topRight: 8, bottomRight: 8, bottomLeft: 8)
        hexTile.horizontalAlignment = .left
        hexTile.verticalAlignment = .bottom
        hexTile.margin = Thickness(left: 16, top: 0, right: 0, bottom: 20)
        pad.children.append(hexTile)
    }

    /// Return in the hex field: the colours it names, or the pad's own back.
    private func enterHex() {
        if let entered = SpaceThemeHex.entered(hexField.text, key: key, wheel: wheel) {
            if entered != key {
                key = entered
                changed()
            }
        }
        hexField.text = SpaceThemeHex.shown(key)
        try? hexField.selectAll()
    }

    /// The field in the card's ink: 0.55 at rest and 0.85 while typed in, on a 0.06 tile (0.12 while typed in).
    private func paintHex() {
        let v: UInt8 = hexLight ? 0 : 255
        func ink(_ alpha: Double) -> Brush { UI.brush(v, v, v, alpha: UInt8((alpha * 255).rounded())) }
        let text = ink(hexFocused ? 0.85 : 0.55)
        hexField.foreground = text
        for key in ["TextControlForeground", "TextControlForegroundFocused", "TextControlForegroundPointerOver"] {
            _ = hexField.resources.insert(key, text)
        }
        for key in ["TextControlPlaceholderForeground", "TextControlPlaceholderForegroundFocused",
                    "TextControlPlaceholderForegroundPointerOver"] {
            _ = hexField.resources.insert(key, ink(0.3))
        }
        hexTile.background = ink(hexFocused ? 0.12 : 0.06)
    }

    func show(beside anchor: FrameworkElement) {
        try? flyout.showAt(anchor)
    }

    // MARK: Changes

    /// The pad's state as a theme (SpaceThemeVariants), shown in the space at once.
    private func changed() {
        var theme = SpaceThemeVariants.theme(key: key, intensity: intensity.value, noise: grain.value, appearance: appearance,
                                             wheel: wheel)
        // The dial's texture (#1293): without it every change went back to grain.
        theme.texture = grain.texture
        onChange(theme)
        refresh(theme)
    }

    /// Knob `held` goes under the pointer; the others keep their places round it
    /// (SpaceColorWheel.placed).
    private func place(at p: (x: Double, y: Double)) {
        let c = Self.padSide / 2
        let pick = SpaceColorWheel.padPick(dx: p.x - c, dy: p.y - c)
        key = SpaceColorWheel.placed(key, handle: held ?? 0, hue: pick.hue, saturation: pick.saturation, wheel: wheel)
        changed()
    }

    /// The knob under a press, else the main one (Arc: a press anywhere brings it there).
    private func knob(at p: (x: Double, y: Double)) -> Int {
        let c = Self.padSide / 2
        return SpaceColorWheel.grabbedKnob(at: CGPoint(x: p.x, y: p.y),
                                         knobs: SpaceColorWheel.padKnobs(key: key, centre: CGPoint(x: c, y: c)))
    }

    /// The knob a point is on, the top one first.
    private func knobUnder(_ p: (x: Double, y: Double)) -> Int? {
        let c = Self.padSide / 2
        return SpaceColorWheel.knobUnder(at: CGPoint(x: p.x, y: p.y),
                                       knobs: SpaceColorWheel.padKnobs(key: key, centre: CGPoint(x: c, y: c)))
    }

    private func hover(_ knob: Int?) {
        guard knob != hovered else { return }
        hovered = knob
        scaleKnobs()
    }

    private func release() {
        held = nil
        pressedOnKnob = nil
        scaleKnobs()
    }

    /// Each knob grows under the pointer and shrinks while held (SpaceStyleControls.pillScale).
    private func scaleKnobs() {
        for (i, k) in knobViews.enumerated() {
            let s = SpaceStyleControls.pillScale(hovered: hovered == i, pressed: held == i)
            k.scale.scaleX = s
            k.scale.scaleY = s
        }
    }

    private func turnPage(by step: Int) {
        let to = page + step
        guard SpaceColorPresets.pages.indices.contains(to) else { return }
        page = to
        Self.lastPage = to
        fillSwatches()
    }

    // MARK: Drawing

    /// Arc's card: the space's colour darkened ~58% on Dark, a near-white tint of it on Light, the
    /// controls white or black on it (#455). Auto follows Windows' app mode.
    private func refresh(_ theme: SpaceTheme) {
        let light = SpaceTheme.isLight(appearance, systemDark: WinAppearance.isDark)
        let base = HexColor.components(theme.colors.first ?? "#1C242B") ?? (0.11, 0.14, 0.17)
        func mix(_ v: Double, _ to: Double, _ t: Double) -> UInt8 { UInt8(((v * (1 - t) + to * t) * 255).rounded()) }
        let (to, t) = light ? (1.0, 0.92) : (0.0, 0.58)
        card.background = UI.brush(mix(base.r, to, t), mix(base.g, to, t), mix(base.b, to, t))
        let rgb: UInt8 = light ? 0 : 255
        func ink(_ alpha: Double) -> Brush { UI.brush(rgb, rgb, rgb, alpha: UInt8(alpha * 255)) }
        padFill.background = ink(0.04)
        drawDots(light: light)
        hint.foreground = ink(0.85)
        hint.visibility = key.isEmpty ? .visible : .collapsed
        for t in labels { t.foreground = ink(0.85) }
        for i in icons { i.foreground = ink(0.75) }
        for (value, b) in appearanceButtons { b.background = value == appearance ? ink(0.12) : UI.clear }
        intensity.apply(light: light)
        grain.apply(light: light)
        minus.isEnabled = SpaceColorWheel.canRemove(key.count)
        plus.isEnabled = SpaceColorWheel.canAdd(key)
        minus.opacity = minus.isEnabled ? 1 : 0.3
        plus.opacity = plus.isEnabled ? 1 : 0.3
        hexLight = light
        if !hexFocused { hexField.text = SpaceThemeHex.shown(key) }
        paintHex()
        drawKnobs()
    }

    private func drawKnobs() {
        knobs.children.clear()
        knobViews = []
        let c = Self.padSide / 2
        for (i, hex) in key.prefix(3).enumerated() {
            let side = i == 0 ? 44.0 : 27.0
            let box = side + 2 * Self.shadowRoom
            let view = Grid()
            view.width = box
            view.height = box
            view.isHitTestVisible = false
            // Arc's knob shadow: black at 0.25, 3 pt soft, 1 pt down.
            let shadow = WinUI.Image()
            shadow.source = Self.shadow(side: side)
            shadow.stretch = .fill
            shadow.margin = Thickness(left: 0, top: 1, right: 0, bottom: -1)
            view.children.append(shadow)
            let k = WinUI.Ellipse()
            k.width = side
            k.height = side
            k.fill = UI.brush(hex)
            k.stroke = UI.brush(255, 255, 255)
            k.strokeThickness = i == 0 ? 4.5 : 2.5
            view.children.append(k)
            let scale = CompositeTransform()
            scale.centerX = box / 2
            scale.centerY = box / 2
            view.renderTransform = scale
            let o = SpaceColorWheel.padOffset(of: hex)
            try? Canvas.setLeft(view, c + o.dx - box / 2)
            try? Canvas.setTop(view, c + o.dy - box / 2)
            knobViews.append((view, scale))
            knobs.children.append(view)
        }
        if let h = hovered, h >= knobViews.count { hovered = nil }
        scaleKnobs()
    }

    /// Room round a knob for its shadow.
    private static let shadowRoom = 5.0
    private static var shadows: [Double: WriteableBitmap] = [:]

    /// A knob's soft shadow, drawn at 2× once a size (SpaceStyleControls.knobShadow).
    private static func shadow(side: Double) -> WriteableBitmap? {
        if let made = shadows[side] { return made }
        let scale = 2.0, box = side + 2 * shadowRoom, px = Int((box * scale).rounded(.up))
        var bgra = [UInt8](repeating: 0, count: px * px * 4)
        for y in 0..<px {
            for x in 0..<px {
                let dx = (Double(x) + 0.5) / scale - box / 2, dy = (Double(y) + 0.5) / scale - box / 2
                let a = SpaceStyleControls.knobShadow(distance: (dx * dx + dy * dy).squareRoot(), radius: side / 2)
                bgra[(y * px + x) * 4 + 3] = UInt8((a * 255).rounded())
            }
        }
        let made = Pixels(width: px, height: px, bgra: bgra).bitmap()
        shadows[side] = made
        return made
    }

    /// The pad's dots in the card's ink at the screen's scale, drawn again only when either changes.
    private func drawDots(light: Bool? = nil) {
        let light = light ?? dotsDrawn?.light ?? !WinAppearance.isDark
        let scale = max(1, pad.xamlRoot.map { $0.rasterizationScale } ?? 1)
        if let d = dotsDrawn, d.light == light, d.scale == scale { return }
        dotsDrawn = (light, scale)
        let px = Int((Self.padSide * scale).rounded(.up))
        let ink: UInt8 = light ? 0 : 255
        let alpha = SpaceStyleControls.padDotOpacity
        let r = SpaceStyleControls.padDotSide / 2
        var bgra = [UInt8](repeating: 0, count: px * px * 4)
        let centres = SpaceStyleControls.padDotCentres(side: Self.padSide)
        for cy in centres {
            for cx in centres {
                let x0 = max(0, Int(((cx - r) * scale).rounded(.down)) - 1), x1 = min(px - 1, Int(((cx + r) * scale).rounded(.up)))
                let y0 = max(0, Int(((cy - r) * scale).rounded(.down)) - 1), y1 = min(px - 1, Int(((cy + r) * scale).rounded(.up)))
                guard x0 <= x1, y0 <= y1 else { continue }
                for y in y0...y1 {
                    for x in x0...x1 {
                        let dx = (Double(x) + 0.5) / scale - cx, dy = (Double(y) + 0.5) / scale - cy
                        let cover = min(max((r - (dx * dx + dy * dy).squareRoot()) * scale + 0.5, 0), 1)
                        guard cover > 0 else { continue }
                        let a = cover * alpha * 255
                        let i = (y * px + x) * 4
                        let c = UInt8((a * Double(ink) / 255).rounded())
                        bgra[i] = c
                        bgra[i + 1] = c
                        bgra[i + 2] = c
                        bgra[i + 3] = UInt8(a.rounded())
                    }
                }
            }
        }
        padDots.source = Pixels(width: px, height: px, bgra: bgra).bitmap()
    }

    private func fillSwatches() {
        swatches.children.clear()
        let page = SpaceColorPresets.pages[self.page]
        for (i, colors) in page.swatches.enumerated() {
            let dot = WinUI.Ellipse()
            dot.width = 24
            dot.height = 24
            dot.fill = Self.gradient(colors)
            let b = UI.button(dot, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0)) { [weak self] in
                // A page-2 swatch is three colours on the analogous wheel, any other one colour
                // that + takes across the wheel (#632).
                self?.key = colors
                self?.wheel = page.wheel
                self?.changed()
            }
            b.cornerRadius = CornerRadius(topLeft: 12, topRight: 12, bottomRight: 12, bottomLeft: 12)
            // Arc's ColorPillButtonStyle: a swatch grows a little under the pointer.
            let grow = CompositeTransform()
            grow.centerX = 12
            grow.centerY = 12
            dot.renderTransform = grow
            // XAML retains the COM transform, not its Swift wrapper. The handlers keep the wrapper alive.
            b.pointerEntered.addHandler { [grow] _, _ in Self.scale(grow, hovered: true) }
            b.pointerExited.addHandler { [grow] _, _ in Self.scale(grow, hovered: false) }
            // Arc: "Set space color to Catalog color: … ColorPickerBrandN".
            try? AutomationProperties.setName(b, "Set space color to \(page.name(i))")
            swatches.children.append(b)
        }
        previous.isEnabled = self.page > 0
        next.isEnabled = self.page < SpaceColorPresets.pages.count - 1
        previous.opacity = previous.isEnabled ? 1 : 0.35
        next.opacity = next.isEnabled ? 1 : 0.35
    }

    private static func scale(_ t: CompositeTransform?, hovered: Bool) {
        let s = SpaceStyleControls.pillScale(hovered: hovered, pressed: false)
        t?.scaleX = s
        t?.scaleY = s
    }

    /// A swatch's colours top left to bottom right.
    private static func gradient(_ colors: [String]) -> Brush {
        guard colors.count > 1 else { return UI.brush(colors.first ?? "#808080") }
        let brush = LinearGradientBrush()
        for (i, hex) in colors.enumerated() {
            let stop = GradientStop()
            stop.color = (UI.brush(hex)).color
            stop.offset = Double(i) / Double(colors.count - 1)
            brush.gradientStops.append(stop)
        }
        return brush
    }

    private func label(_ text: String, size: Double) -> TextBlock {
        let t = UI.text(text, size: size, trimmed: false)
        labels.append(t)
        return t
    }

    private func icon(_ glyph: String, size: Double = 15) -> FontIcon {
        let i = FontIcon()
        i.glyph = glyph
        i.fontSize = size
        icons.append(i)
        return i
    }
}
