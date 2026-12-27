import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinUI

/// Arc's button back to the open tab (CraCore's SidebarJumpButton, #1747; the Mac's
/// SidebarJumpPill): while the selected tab's row is scrolled wholly past an edge of the list, a
/// 28 DIP disc in #EDEDF0 with an arrow pointing at it stands centred 7 DIPs inside that edge
/// (JumpPillLayout.edge). It comes in from that edge growing to its size, grows a little under the
/// pointer and shrinks while pressed, its tip is the open tab's title, and a click hides it at once
/// and scrolls the tab to the list's middle in 0.2 s. Windows drew Dia's dark capsule with the
/// tab's favicons until #1747.
@MainActor
final class SidebarJumpPill {
    let body = Grid()
    private let disc = Border()
    private let arrow = FontIcon()
    private let transform = CompositeTransform()
    private(set) var edge: JumpPillLayout.Edge?
    private var hovering = false
    private var pressing = false
    private var tip = ""
    var onClick: () -> Void = {}
    /// The disc's pointer scale (SidebarJumpButton.scale) and its way in (0 out, 1 in).
    private var pointerScale: Tween!
    private var arrival: Tween!

    init() {
        let side = SidebarJumpButton.diameter
        body.width = side
        body.height = side
        body.horizontalAlignment = .center
        body.visibility = .collapsed
        body.background = UI.clear
        disc.width = side
        disc.height = side
        disc.cornerRadius = CornerRadius(topLeft: side / 2, topRight: side / 2, bottomRight: side / 2, bottomLeft: side / 2)
        disc.background = Self.brush(SidebarJumpButton.fill)
        disc.isHitTestVisible = false
        transform.centerX = side / 2
        transform.centerY = side / 2
        disc.renderTransform = transform
        arrow.fontSize = SidebarJumpButton.arrowSize
        arrow.fontWeight = UWP.FontWeight(weight: 600)
        arrow.foreground = Self.brush(SidebarJumpButton.arrow)
        arrow.horizontalAlignment = .center
        arrow.verticalAlignment = .center
        disc.child = arrow
        body.children.append(disc)
        pointerScale = Tween(1) { [weak self] _ in self?.refreshTransform() }
        arrival = Tween(0) { [weak self] _ in self?.refreshTransform() }
        body.pointerEntered.addHandler { [weak self] _, _ in self?.setPointer(hovering: true, pressing: self?.pressing ?? false) }
        body.pointerExited.addHandler { [weak self] _, _ in self?.setPointer(hovering: false, pressing: false) }
        body.pointerPressed.addHandler { [weak self] _, args in
            args?.handled = true
            self?.setPointer(hovering: true, pressing: true)
        }
        body.pointerCaptureLost.addHandler { [weak self] _, _ in self?.setPointer(hovering: self?.hovering ?? false, pressing: false) }
        body.pointerReleased.addHandler { [weak self] _, args in
            args?.handled = true
            guard let self, self.pressing else { return }
            self.pressing = false
            // Arc's disc goes on the click that scrolls.
            self.hideNow()
            self.onClick()
        }
        ArcTip.set(body, L10n.tr("Scroll to the open tab"))
    }

    /// Shows the button at `edge` with the open tab's title as its tip, or hides it (nil).
    func show(edge newEdge: JumpPillLayout.Edge?, title: String?) {
        let text = SidebarJumpButton.tip(tabTitle: title) ?? "Scroll to the open tab"
        if text != tip {
            tip = text
            ArcTip.set(body, text)
        }
        if let newEdge {
            arrow.glyph = newEdge == .top ? "\u{E74A}" : "\u{E74B}"  // Up, Down
            let inset = SidebarJumpButton.inset
            body.verticalAlignment = newEdge == .top ? .top : .bottom
            body.margin = newEdge == .top
                ? Thickness(left: 0, top: inset, right: 0, bottom: 0)
                : Thickness(left: 0, top: 0, right: 0, bottom: inset)
        }
        guard newEdge != edge else { return }
        let appearing = edge == nil
        edge = newEdge
        if newEdge != nil {
            body.visibility = .visible
            // In from the edge it points at: it rises 4 DIPs and grows from 0.75 as it fades in (the Mac's spring).
            if appearing {
                arrival.set(0)
                arrival.go(to: 1, duration: 0.25)
            }
        } else {
            setPointer(hovering: false, pressing: false)
            arrival.go(to: 0, duration: 0.15)
        }
    }

    /// Hidden at once, as Arc's disc goes on the click that scrolls.
    private func hideNow() {
        edge = nil
        hovering = false
        pointerScale.set(1)
        arrival.set(0)
    }

    private func setPointer(hovering: Bool, pressing: Bool) {
        guard hovering != self.hovering || pressing != self.pressing else { return }
        self.hovering = hovering
        self.pressing = pressing
        pointerScale.go(to: SidebarJumpButton.scale(hovered: hovering, pressed: pressing),
                        duration: pressing ? SidebarJumpButton.pressDuration : SidebarJumpButton.hoverDuration)
    }

    private func refreshTransform() {
        guard let pointerScale, let arrival else { return }
        let p = arrival.value
        let s = pointerScale.value * (0.75 + 0.25 * p)
        transform.scaleX = s
        transform.scaleY = s
        transform.translateY = (1 - p) * (edge == .bottom ? 4 : -4)
        disc.opacity = min(1, p * 2)
        if p <= 0, arrival.target <= 0 { body.visibility = .collapsed }
    }

    private static func brush(_ rgb: UInt32) -> SolidColorBrush {
        let c = SidebarJumpButton.components(rgb)
        return UI.brush(UInt8((c.r * 255).rounded()), UInt8((c.g * 255).rounded()), UInt8((c.b * 255).rounded()))
    }
}

extension SidebarView {
    /// The selected tab's row (its split's, when it's in one) and the tabs in it. A tab inside a closed folder that isn't listed under it has the folder stand in.
    private func jumpPillRow() -> (element: FrameworkElement, tabs: [UUID])? {
        guard let tab = store.selectedTabID(window: windowID) else { return nil }
        if let split = store.splitContaining(tab) {
            guard let meta = rowMeta.first(where: { $0.itemID == split.id }) else { return nil }
            return (meta.element, store.children(of: split.id).filter(\.isTab).map(\.id))
        }
        if let meta = rowMeta.first(where: { $0.itemID == tab }) { return (meta.element, [tab]) }
        var parent = store.item(tab)?.parentID
        while let p = parent {
            if let row = folderRow(p) { return (row, [tab]) }
            parent = store.item(p)?.parentID
        }
        return nil
    }

    /// The row's top and bottom in the list's own coordinates; nil before it has been laid out.
    private func listSpan(of element: FrameworkElement) -> (top: Double, bottom: Double)? {
        guard element.actualHeight > 0, let t = try? element.transformToVisual(list),
              let o = try? t.transformPoint(WindowsFoundation.Point(x: 0, y: 0)) else { return nil }
        return (Double(o.y), Double(o.y) + element.actualHeight)
    }

    /// Dia's TabOverflowGeometryTracker: the pill shows while the selected row is wholly past an
    /// edge of the visible list, at that edge. Runs on a scroll, a resize and once the selected
    /// row of a new build has its size.
    func updateJumpPill() {
        guard let (element, tabs) = jumpPillRow() else {
            jumpPill.show(edge: nil, title: nil)
            return
        }
        guard let span = listSpan(of: element) else { return }
        let top = scroll.verticalOffset
        let edge = JumpPillLayout.edge(rowTop: CGFloat(span.top), rowBottom: CGFloat(span.bottom),
                                       visibleTop: CGFloat(top), visibleBottom: CGFloat(top + scroll.viewportHeight))
        let open = store.selectedTabID(window: windowID).flatMap { tabs.contains($0) ? $0 : nil } ?? tabs.first
        jumpPill.show(edge: edge, title: open.flatMap { store.item($0)?.displayTitle })
    }

    /// After a build: the selected row is new and has no size yet, so the pill waits for it.
    func watchJumpPillRow() {
        guard let (element, _) = jumpPillRow() else {
            updateJumpPill()
            return
        }
        element.sizeChanged.addHandler { [weak self] _, _ in self?.updateJumpPill() }
        updateJumpPill()
    }

    /// The pill's click: the selected row's middle to the list's middle.
    func jumpToSelectedRow() {
        guard let (element, _) = jumpPillRow(), let span = listSpan(of: element) else { return }
        let y = JumpPillLayout.scrollTarget(rowTop: CGFloat(span.top), rowBottom: CGFloat(span.bottom),
                                            visibleHeight: CGFloat(scroll.viewportHeight), contentHeight: CGFloat(scroll.extentHeight))
        // Arc's 0.2 s, a frame at a time (WinUI's own scroll animation runs its own length).
        let from = scroll.verticalOffset
        jumpScroll?.stop()
        let tween = Tween(0) { [weak self] p in
            _ = try? self?.scroll.changeView(nil, from + (Double(y) - from) * p, nil, true)
        }
        jumpScroll = tween
        tween.go(to: 1, duration: SidebarJumpButton.scrollDuration)
    }
}
