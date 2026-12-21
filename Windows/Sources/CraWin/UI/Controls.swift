import CraCore
import Foundation
import UWP
import WindowsFoundation
import WinUI

/// Small builders for the code-made XAML (there is no markup in the Windows shell).
@MainActor
enum UI {
    static func text(_ string: String, size: Double = 13, color: Brush? = nil, trimmed: Bool = true) -> TextBlock {
        let t = TextBlock()
        t.text = string
        t.fontSize = size
        if let color { t.foreground = color }
        if trimmed { t.textTrimming = .characterEllipsis }
        return t
    }

    /// A borderless button whose content is `content`, filled with `fill` (transparent by default).
    static func button(_ content: UIElement, fill: Brush? = nil, padding: Thickness = Thickness(left: 8, top: 5, right: 8, bottom: 5),
                       _ action: @escaping @MainActor () -> Void) -> Button {
        let b = Button()
        b.content = content
        // On press: a click from a page moves Win32 focus into the XAML island, and the release
        // that would finish a release-mode click was lost.
        b.clickMode = .press
        b.background = fill ?? clear
        b.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        b.padding = padding
        b.cornerRadius = CornerRadius(topLeft: 6, topRight: 6, bottomRight: 6, bottomLeft: 6)
        b.click.addHandler { _, _ in action() }
        return b
    }

    static func button(_ title: String, color: Brush? = nil, _ action: @escaping @MainActor () -> Void) -> Button {
        button(text(title, color: color, trimmed: false), action)
    }

    static func menuItem(_ title: String, _ action: @escaping @MainActor () -> Void) -> MenuFlyoutItem {
        let item = MenuFlyoutItem()
        item.text = title
        item.click.addHandler { _, _ in action() }
        return item
    }

    /// A row for a KeyBindings command, its shortcut on the right as the Mac's context menus show it
    /// (MenuItems.add(_:action:), #89): the key the user set in Settings ▸ Shortcuts, nothing when
    /// the command has none on Windows.
    static func menuItem(_ title: String, action id: String, _ action: @escaping @MainActor () -> Void) -> MenuFlyoutItem {
        let item = menuItem(title, action)
        if let keys = WinKeyBindings.shared.action(id)?.primary?.windowsDisplay { item.keyboardAcceleratorTextOverride = keys }
        return item
    }

    static func column(_ length: GridLength) -> ColumnDefinition {
        let c = ColumnDefinition()
        c.width = length
        return c
    }

    static func row(_ length: GridLength) -> RowDefinition {
        let r = RowDefinition()
        r.height = length
        return r
    }

    /// An open arc in a `size` square, from 12 o'clock clockwise, `fraction` of the way round (the Mac's strokeEnd), in
    /// steps of at most 6°: a progress ring, since the projection has no ProgressRing.
    static func arc(size: Double, radius: Double, fraction: Double) -> PathGeometry {
        let centre = size / 2
        func point(_ angle: Double) -> WindowsFoundation.Point {
            WindowsFoundation.Point(x: Float(centre + radius * sin(angle)), y: Float(centre - radius * cos(angle)))
        }
        let sweep = min(1, max(0, fraction)) * 2 * Double.pi
        let steps = max(1, Int((sweep / (Double.pi / 30)).rounded(.up)))
        let figure = PathFigure()
        figure.startPoint = point(0)
        figure.isClosed = false
        figure.isFilled = false
        let segments = PathSegmentCollection()
        if sweep > 0 {
            for i in 1...steps {
                let line = LineSegment()
                line.point = point(sweep * Double(i) / Double(steps))
                segments.append(line)
            }
        }
        figure.segments = segments
        let figures = PathFigureCollection()
        figures.append(figure)
        let geometry = PathGeometry()
        geometry.figures = figures
        return geometry
    }

    static let auto = GridLength(value: 0, gridUnitType: .auto)
    static let star = GridLength(value: 1, gridUnitType: .star)
    static func pixels(_ n: Double) -> GridLength { GridLength(value: n, gridUnitType: .pixel) }

    static func brush(_ hex: String, alpha: UInt8 = 255) -> SolidColorBrush {
        let c = HexColor.components(hex) ?? (r: 0.5, g: 0.5, b: 0.5)
        return brush(UI.byte(c.r), UI.byte(c.g), UI.byte(c.b), alpha: alpha)
    }

    /// A 0...1 channel or opacity as a byte. CraCore's colour maths can step just past 0...1 on a saturated theme
    /// (a pure red space's palette), and UInt8 traps on 256 or -1, which crashed the command bar (PC test, 13 Dec 2026).
    static func byte(_ v: Double) -> UInt8 { v.isNaN ? 0 : UInt8((min(max(v, 0), 1) * 255).rounded()) }

    static func brush(_ r: UInt8, _ g: UInt8, _ b: UInt8, alpha: UInt8 = 255) -> SolidColorBrush {
        SolidColorBrush(UWP.Color(a: alpha, r: r, g: g, b: b))
    }

    static let clear = brush(0, 0, 0, alpha: 0)

    /// A CraCore colour, 0...1 a channel.
    static func color(_ c: RGB, alpha: UInt8 = 255) -> UWP.Color {
        return UWP.Color(a: alpha, r: byte(c.r), g: byte(c.g), b: byte(c.b))
    }

    static func brush(_ c: RGB, alpha: UInt8 = 255) -> SolidColorBrush { SolidColorBrush(color(c, alpha: alpha)) }

    /// A sidebar tone: white or black at its opacity.
    static func brush(_ tone: SidebarTones.Tone) -> SolidColorBrush {
        let v: UInt8 = tone.white ? 255 : 0
        return brush(v, v, v, alpha: UInt8((min(max(tone.alpha, 0), 1) * 255).rounded()))
    }
}

/// The sidebar's colours for a space, from its theme as the app shows it (an Auto theme's light or
/// dark half by Windows' app mode or View ▸ Appearance): CraCore's SidebarSurface, the Mac's
/// SpacePalette. Windows has no live material behind the sidebar, so a see-through theme is drawn
/// as it reads over Arc's, active or not (`flatStops(over:)` with SidebarMaterialFill's grey).
@MainActor
struct SidebarPalette {
    /// The space's gradient on a part that stands alone (a Manage Spaces card, the downloads list):
    /// Arc's 45° from its top left, blended in Oklab (#669). The sidebar column draws its slice of
    /// the window's gradient instead (`windowFill`).
    let fill: Brush
    /// The gradient's colours, first to last, blended in Oklab (WindowGradientSlice.colors).
    let colors: [RGB]
    /// Its top colour, opaque: a glyph or a line in the space's colour, the page area's ground.
    let top: RGB
    let ground: Brush
    let text: Brush
    let secondaryText: Brush
    /// The open tab's row and a hovered row.
    let selected: Brush
    /// The URL pill and a favorite tile at rest (SidebarTones.pill).
    let tile: Brush
    /// The fill is dark: one-colour favicons are drawn white on it (FaviconView).
    let isDark: Bool
    /// A three-colour theme's third colour and its opacities from the window's top down (#1581,
    /// WindowGradientSlice.overlay); nil for one or two colours.
    let overlay: (color: RGB, opacities: [Double])?
    /// The text's colour without its opacity: white on a dark theme, the theme's ink on a light one. A
    /// space's picture tinted as a symbol is drawn in it (Space.iconImageTinted, #1847).
    let ink: RGB

    /// `active` is the window's active look (HostWindow.activeLook): a theme Arc draws over its
    /// material goes to the material's flat inactive grey under its colours (SidebarMaterialFill),
    /// and an opaque one shifts its colours (OpaqueThemeInactive).
    init(_ theme: SpaceTheme, active: Bool = true) {
        let dark = WinAppearance.isDark
        let colors = SidebarSurface.shown(theme, systemDark: dark)
        let grey = SidebarMaterialFill.grey(theme: theme, active: active, systemDark: dark,
                                            reduceTransparency: WinAppearance.reduceTransparency)
        // An opaque theme covers the material, so Arc shifts its colours instead while the window isn't in front:
        // up 12.5/255 a channel on a light theme, down 26.7 on a dark one (OpaqueThemeInactive, #1401).
        let shift = OpaqueThemeInactive.shift(colors, vibrant: theme.vibrant, windowActive: active, intensity: theme.intensity)
        let stops = OpaqueThemeInactive.apply(WindowGradientSlice.colors(colors, over: grey), shift: shift)
        overlay = WindowGradientSlice.overlay(colors, shift: shift)
        ink = colors.dark ? RGB(1, 1, 1) : colors.ink
        self.colors = stops
        isDark = colors.dark
        top = stops.first ?? .black
        let square = WindowGradientSlice.unitEnd(width: 1, height: 1)
        fill = Self.gradient(stops, start: (0, 0), end: square, absolute: false)
        ground = UI.brush(top)
        if colors.dark {
            text = UI.brush(255, 255, 255, alpha: 235)
            secondaryText = UI.brush(255, 255, 255, alpha: 153)
            selected = UI.brush(255, 255, 255, alpha: 33)
        } else {
            // Arc's light themes: titles in the theme's ink, the open tab a near-white pill.
            text = UI.brush(colors.ink)
            secondaryText = UI.brush(0, 0, 0, alpha: 128)
            selected = UI.brush(255, 255, 255, alpha: 189)
        }
        tile = UI.brush(SidebarTones.pill(dark: colors.dark))
    }

    /// The sidebar column's slice of the window's gradient: the window is `width`×`height` DIPs and
    /// the column's top left is at `originX`, `originY` in it (on the right, or floated out).
    /// `colors` stand in for the palette's own while a space switch cross-fades them.
    func windowFill(width: Double, height: Double, originX: Double, originY: Double, colors: [RGB]? = nil) -> Brush {
        let axis = WindowGradientSlice.axis(windowWidth: width, windowHeight: height, originX: originX, originY: originY)
        return Self.gradient(colors ?? self.colors, start: axis.start, end: axis.end, absolute: true)
    }

    /// A three-colour theme's overlay over the sidebar column (#1581): the third colour from the window's
    /// top (clear) to its bottom, in the column's own DIPs for a column whose top is `originY` down a
    /// window `height` tall. nil when the theme has no third colour.
    func windowOverlay(height: Double, originY: Double) -> Brush? {
        guard let overlay else { return nil }
        let brush = LinearGradientBrush()
        brush.mappingMode = .absolute
        brush.startPoint = WindowsFoundation.Point(x: 0, y: Float(-originY))
        brush.endPoint = WindowsFoundation.Point(x: 0, y: Float(height - originY))
        let n = overlay.opacities.count
        for (i, opacity) in overlay.opacities.enumerated() {
            let stop = GradientStop()
            stop.color = UI.color(overlay.color, alpha: UInt8((min(max(opacity, 0), 1) * 255).rounded()))
            stop.offset = Double(i) / Double(max(1, n - 1))
            brush.gradientStops.append(stop)
        }
        return brush
    }

    /// A linear brush through `stops` spread evenly from `start` to `end`: unit points of the element
    /// it paints, or its own DIPs when `absolute`.
    private static func gradient(_ stops: [RGB], start: (x: Double, y: Double), end: (x: Double, y: Double),
                                 absolute: Bool) -> Brush {
        guard stops.count > 1, stops.contains(where: { $0 != stops[0] }) else { return UI.brush(stops.first ?? .black) }
        let brush = LinearGradientBrush()
        if absolute { brush.mappingMode = .absolute }
        brush.startPoint = WindowsFoundation.Point(x: Float(start.x), y: Float(start.y))
        brush.endPoint = WindowsFoundation.Point(x: Float(end.x), y: Float(end.y))
        for (i, c) in stops.enumerated() {
            let stop = GradientStop()
            stop.color = UI.color(c)
            stop.offset = Double(i) / Double(stops.count - 1)
            brush.gradientStops.append(stop)
        }
        return brush
    }
}
