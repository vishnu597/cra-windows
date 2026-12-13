import Foundation

/// OpaqueThemeInactive (#1401) for a window that draws SidebarSurface's flat colours (Windows, with no live material
/// behind its sidebar): which themes shift, and the gradient's colours shifted.
extension OpaqueThemeInactive {
    /// What is added to each channel of `surface`'s colours: an opaque theme in an inactive window shifts; one whose
    /// colours let the material through (an imported Arc theme's vibrant stops, one colour or an editor gradient over
    /// Arc's material, `surface.overMaterial`) changes with that material's inactive grey instead (SidebarMaterialFill),
    /// as the Mac's SpacePalette shifts only when it isn't vibrant. `intensity`: the theme's, which sets how far a
    /// light theme lifts.
    public static func shift(_ surface: SidebarSurface, vibrant: Bool, windowActive: Bool, intensity: Double = 0.5) -> Double {
        shift(opaque: !vibrant && !surface.overMaterial, dark: surface.dark, windowActive: windowActive, intensity: intensity)
    }

    /// `colors` with `shift` added to every channel, each kept in range.
    public static func apply(_ colors: [RGB], shift: Double) -> [RGB] {
        guard shift != 0 else { return colors }
        return colors.map { RGB(apply($0.r, shift: shift), apply($0.g, shift: shift), apply($0.b, shift: shift)) }
    }
}
