import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinUI

/// Arc's hover and press on a sidebar button (the Mac's SidebarPressFill and SidebarHoverFade): the
/// hover fill sits on a layer of its own under the glyph and fades in and out over
/// SidebarHoverTiming.control (0.15 s, the Mac's button curve); while the button is held the fill
/// shrinks to SidebarButtonPress.fillScale about its middle and grows back on release or when the
/// pointer is dragged off, and Back and Forward push their arrow the way it points
/// (SidebarButtonPress.nudge), 0.15 s ease out each way (#1750). WinUI's own pointer-over and
/// pressed fills go, as they cover the button at once and don't shrink.
@MainActor
final class SidebarPressMotion {
    /// The Mac's SidebarHoverFade.button curve.
    static let hoverCurve = TimingCurve(0.62, 0, 0.82, 1)

    private let fill = Border()
    private let fillTransform = CompositeTransform()
    private let glyphTransform = CompositeTransform()
    private let kind: SidebarButtonPress.Kind
    private let dark: @MainActor () -> Bool
    private var hovering = false
    private var pressing = false
    private var opacity: Tween!
    private var scale: Tween!
    private var nudge: Tween!

    /// Wraps `button`'s content over a fill of its own. `dark`: the sidebar's theme is dark (the
    /// fill is white 7 %, else black 4.5 %, SidebarTones.buttonHover).
    init(_ button: Button, kind: SidebarButtonPress.Kind = .other, dark: @escaping @MainActor () -> Bool) {
        self.kind = kind
        self.dark = dark
        for key in ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed"] { _ = button.resources.insert(key, UI.clear) }
        let content = button.content as? UIElement
        let host = Grid()
        host.background = UI.clear
        // The fill covers the whole button: the padding moves inside, onto the glyph.
        let padding = button.padding
        button.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        button.horizontalContentAlignment = .stretch
        button.verticalContentAlignment = .stretch
        fill.cornerRadius = button.cornerRadius
        fill.opacity = 0
        fill.isHitTestVisible = false
        fill.renderTransform = fillTransform
        host.children.append(fill)
        if let content {
            button.content = nil
            let glyph = Border()
            glyph.padding = padding
            glyph.child = content
            glyph.horizontalAlignment = .center
            glyph.verticalAlignment = .center
            glyph.renderTransform = glyphTransform
            host.children.append(glyph)
        }
        button.content = host
        host.sizeChanged.addHandler { [weak self, weak host] _, _ in
            guard let self, let host else { return }
            self.fillTransform.centerX = host.actualWidth / 2
            self.fillTransform.centerY = host.actualHeight / 2
        }
        opacity = Tween(0) { [weak self] v in self?.fill.opacity = v }
        scale = Tween(1) { [weak self] v in
            self?.fillTransform.scaleX = v
            self?.fillTransform.scaleY = v
        }
        nudge = Tween(0) { [weak self] v in self?.glyphTransform.translateX = v }
        // The content sees the pointer before the button takes it.
        host.pointerEntered.addHandler { [weak self] _, _ in self?.set(hovering: true, pressing: self?.pressing ?? false) }
        host.pointerExited.addHandler { [weak self] _, _ in self?.set(hovering: false, pressing: self?.pressing ?? false) }
        host.pointerPressed.addHandler { [weak self] _, _ in self?.set(hovering: true, pressing: true) }
        host.pointerReleased.addHandler { [weak self] _, _ in self?.set(hovering: self?.hovering ?? false, pressing: false) }
        button.pointerCaptureLost.addHandler { [weak self] _, _ in self?.set(hovering: self?.hovering ?? false, pressing: false) }
        refreshFill()
    }

    /// The fill's colour for the theme now (after a space or appearance change).
    func refreshFill() {
        fill.background = UI.brush(SidebarTones.buttonHover(dark: dark()))
    }

    private func set(hovering: Bool, pressing: Bool) {
        let wasHovering = self.hovering, wasPressing = self.pressing
        self.hovering = hovering
        self.pressing = pressing
        if hovering != wasHovering {
            if hovering { refreshFill() }
            opacity.go(to: hovering ? 1 : 0, duration: SidebarHoverTiming.control, curve: Self.hoverCurve)
        }
        // Dragged off, the fill grows back, as a release there does nothing.
        let held = pressing && hovering
        if held != (wasPressing && wasHovering) {
            scale.go(to: SidebarButtonPress.scale(pressed: pressing, inside: hovering), duration: SidebarButtonPress.duration)
            nudge.go(to: held ? SidebarButtonPress.nudge(kind) : 0, duration: SidebarButtonPress.duration)
        }
    }
}
