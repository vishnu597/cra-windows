import Foundation

/// Arc's Zap shelf (BoostZap) in a space's colours, for an app that draws it without the Mac's ZapShelfColors (SwiftUI):
/// the pane's toolbar colour under cells and Done in the theme's tintedLight, with the theme's ink on them.
public struct ZapShelfTones: Equatable, Sendable {
    public var bar: RGB
    /// The bar reads dark: light words and a white separator.
    public var dark: Bool
    /// The cells, Done and the word "Zap" in the instructions.
    public var cream: RGB
    /// The cells' glyph, Done's title and the Restore pill.
    public var ink: RGB

    /// `theme` as the app shows it now (`resolved(systemDark:)`); `toolbarHex` the pane's toolbar, nil for white.
    public init(theme: SpaceTheme, toolbarHex: String?) {
        let c = HexColor.components(toolbarHex ?? "#FFFFFF") ?? (r: 1, g: 1, b: 1)
        bar = RGB(c.r, c.g, c.b)
        dark = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b < 0.5
        cream = theme.tintedLight
        ink = theme.isDark ? theme.shadedDark.mixed(with: .black, 0.7) : SidebarSurface.ink(theme.paletteSource ?? "#DDDDDD")
    }

    /// The words on the bar: on a dark one white with 30 % of the cream, at 90 % (Arc: 233/230/215 on 34).
    public var text: (color: RGB, alpha: Double) { dark ? (RGB.white.mixed(with: cream, 0.3), 0.9) : (ink, 1) }
    /// Arc darkens the cell under the pointer (250/239/198 to 224/213/171).
    public var hoveredCell: RGB { cream.mixed(with: .black, 0.105) }
    /// The 1 pt line over the shelf, at 10 %.
    public var separator: RGB { dark ? .white : .black }
}
