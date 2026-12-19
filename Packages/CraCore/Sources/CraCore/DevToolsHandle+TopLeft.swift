#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// DevToolsHandle for hosts whose y grows downward (Windows, whose CEF bridge docks DevTools itself, #1762): the same
/// split, size and drag, with rects and drags measured from the top left, and the frontend call a drag makes.
extension DevToolsHandle {
    /// `split(room:frontend:)` in a frontend of `size` whose origin is its top left, `room` measured the same way. The
    /// page and the strip come back measured the same way; `side` is still where DevTools sit on screen.
    public static func split(topLeftRoom room: CGRect, frontend size: CGSize) -> Split? {
        let h = size.height
        guard let s = split(room: flipped(room, height: h), frontend: CGRect(origin: .zero, size: size)) else { return nil }
        return Split(page: flipped(s.page, height: h), handle: flipped(s.handle, height: h), side: s.side)
    }

    /// `devToolsSize` for a split from `split(topLeftRoom:frontend:)`.
    public static func devToolsSize(topLeftSplit s: Split, frontend size: CGSize) -> CGFloat {
        let h = size.height
        return devToolsSize(Split(page: flipped(s.page, height: h), handle: flipped(s.handle, height: h), side: s.side),
                            frontend: CGRect(origin: .zero, size: size))
    }

    /// DevTools' size after the strip is dragged by `drag` with y growing downward (screen pixels' way).
    public static func size(from start: CGFloat, side: Side, dragDown drag: CGVector) -> CGFloat {
        size(from: start, side: side, drag: CGVector(dx: drag.dx, dy: -drag.dy))
    }

    /// The frontend's own call when its divider is dragged: its sidebar (DevTools) to `size`, within its limits and
    /// remembered (AdvancedApp's root SplitWidget, which InspectorView names its owner split). The Mac's
    /// EmbeddedDevTools.resizeScript.
    public static func resizeScript(_ size: CGFloat) -> String {
        "import('./ui/legacy/legacy.js').then(function(m){var s=m.InspectorView.InspectorView.instance().ownerSplit();"
            + "if(s)s.setSidebarSize(\(Int(size)))})"
    }

    /// The side as the Windows bridge numbers it: 1 right, 2 left, 3 bottom, 4 top (0 is no handle).
    public static func bridgeCode(_ side: Side) -> Int32 {
        switch side {
        case .right: 1
        case .left: 2
        case .bottom: 3
        case .top: 4
        }
    }

    private static func flipped(_ r: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height)
    }
}
