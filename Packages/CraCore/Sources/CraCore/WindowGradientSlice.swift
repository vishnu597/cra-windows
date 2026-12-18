import Foundation

/// Arc's space gradient for a window that can't paint its whole background with it (Windows: the
/// sidebar is a XAML column beside Chromium's pages). Arc runs the gradient across the window at 45°
/// from its top left, blended in Oklab (`SpaceGradient`, #669); the column shows its own slice of that,
/// so the colour at any point of it is the colour the Mac's window has there.
public enum WindowGradientSlice {
    /// Colours along the gradient a straight-blending brush needs to follow Arc's Oklab curve
    /// (the Mac's `SpaceBackgroundView.sampleCount`).
    public static let sampleCount = 9

    /// The gradient's start and end in a part's own points, for a part of a `windowWidth`×`windowHeight`
    /// window whose top left is at `originX`, `originY` in the window (both in the same units).
    public static func axis(windowWidth: Double, windowHeight: Double, originX: Double, originY: Double)
        -> (start: (x: Double, y: Double), end: (x: Double, y: Double)) {
        let a = SpaceGradient.axis(width: windowWidth, height: windowHeight)
        return ((a.start.x - originX, a.start.y - originY), (a.end.x - originX, a.end.y - originY))
    }

    /// The sidebar's opaque colours along the gradient, first to last: `SidebarSurface.flatStops(over:)`
    /// blended in Oklab as Arc's are, `count` of them spread evenly.
    public static func colors(_ surface: SidebarSurface, over grey: Double, count: Int = sampleCount) -> [RGB] {
        let stops = surface.flatStops(over: grey).map { SpaceGradient.RGBA(r: $0.r, g: $0.g, b: $0.b) }
        guard stops.count > 1, stops.contains(where: { $0 != stops[0] }) else {
            return stops.prefix(1).map { RGB($0.r, $0.g, $0.b) }
        }
        return SpaceGradient.samples(stops, count: count).map { RGB($0.r, $0.g, $0.b) }
    }

    /// A three-colour theme's third colour as the column draws it (#1581): Arc's overlay, laid over the gradient from the
    /// window's top down. `color` is shifted as the gradient is (OpaqueThemeInactive), and `opacities` run from the
    /// window's top to its bottom, `count` of them for a straight-blending brush: the Mac's `overlaySamples`, each at
    /// `SpaceGradient.overlayLayerOpacity` over the base's opacity there, so over the flattened base the third colour
    /// shows as it does over the Mac's material. nil for one or two colours.
    public static func overlay(_ surface: SidebarSurface, shift: Double = 0, count: Int = sampleCount)
        -> (color: RGB, opacities: [Double])? {
        guard let third = surface.overlay else { return nil }
        let n = max(2, count)
        let opacities = (0..<n).map { i -> Double in
            let t = Double(i) / Double(n - 1)
            let base = min(1, surface.alphaTop + (surface.alphaBottom - surface.alphaTop) * t)
            return SpaceGradient.overlayLayerOpacity(at: t, baseOpacity: base)
        }
        return (OpaqueThemeInactive.apply([third], shift: shift)[0], opacities)
    }

    /// The end of a relative (unit-space) brush across a frame with no window around it (a Manage Spaces
    /// card): 45° in points from its top left, as `SpaceGradient.unitEnd`.
    public static func unitEnd(width: Double, height: Double) -> (x: Double, y: Double) {
        SpaceGradient.unitEnd(width: width, height: height)
    }
}
