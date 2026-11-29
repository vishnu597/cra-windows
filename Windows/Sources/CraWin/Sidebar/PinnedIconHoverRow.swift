import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinSDK
import WinUI

/// The hover on the favicon of a pinned tab away from its page (the Mac's TabRowView.setOverIcon,
/// decisions in CraCore's PinnedIconHover): the pinned page's icon stands in for the page's own
/// (Ctrl, which separates, keeps the page's own), the slash hides, and "Back to Pinned URL" (or
/// "Separate From Pinned Tab") comes in under the title. A row without a line of its own slides its
/// title up while the line fades in over 0.16 s, easing out, and back the same way; a row with one
/// (a Developer Mode site's host) only changes its words.
///
/// The hovered line takes no room in the row (a negative bottom margin): at rest the title is
/// centred and the line sits under it at no opacity, so the slide is only a translation of both
/// and the row never changes height.
@MainActor
final class PinnedIconHoverRow {
    /// The line's height and how far the title moves: half of it, to the two-line place.
    static let lineHeight = 13.0
    /// Arc's icon region (TabRowView.iconRegionWidth): the pill's first 36 DIPs, full height.
    static let regionWidth = 36.0

    private let region: Border, fill: Brush
    private let ownIcon: FrameworkElement, homeIcon: FrameworkElement, slash: FrameworkElement
    private let line: TextBlock
    private let shift = TranslateTransform()
    private let resting: String?
    private let selected: Bool
    private var overIcon = false, separating = false, rowHovered = false
    /// How far into the hovered state (0 at rest, 1 on the icon) and the slide under way.
    private var shown = 0.0
    private var slide: (from: Double, to: Double, start: Double)?
    private var timer: WinAppSDK.DispatcherQueueTimer?

    /// `lines` holds the title and, under it, `line`: the row's own subtitle when it has one, else
    /// a line made here. Hooks `region` (round both icons) and `row` for the pointer; `region`
    /// takes the row's hover `fill` while the pointer is on it.
    init(region: Border, ownIcon: FrameworkElement, homeIcon: FrameworkElement, slash: FrameworkElement,
         lines: StackPanel, line: TextBlock, resting: String?, selected: Bool, fill: Brush, row: UIElement) {
        self.region = region
        self.fill = fill
        self.ownIcon = ownIcon
        self.homeIcon = homeIcon
        self.slash = slash
        self.line = line
        self.resting = resting
        self.selected = selected
        homeIcon.visibility = .collapsed
        if resting == nil {
            line.height = Self.lineHeight
            line.opacity = 0
            line.margin = Thickness(left: 0, top: 0, right: 0, bottom: -Self.lineHeight)
            lines.renderTransform = shift
        }
        // Over the open row's fill only the region's left corners round (refreshRegion).
        let r = 6.0, right = selected ? 0 : r
        region.cornerRadius = CornerRadius(topLeft: r, topRight: right, bottomRight: right, bottomLeft: r)
        region.pointerEntered.addHandler { [weak self] _, _ in self?.setOverIcon(true) }
        region.pointerExited.addHandler { [weak self] _, _ in self?.setOverIcon(false) }
        region.pointerCanceled.addHandler { [weak self] _, _ in self?.setOverIcon(false) }
        row.pointerEntered.addHandler { [weak self] _, _ in self?.setRowHovered(true) }
        row.pointerExited.addHandler { [weak self] _, _ in self?.setRowHovered(false) }
    }

    private func setRowHovered(_ on: Bool) {
        rowHovered = on
        if !on { setOverIcon(false) }
        refreshIcon()
    }

    private func setOverIcon(_ on: Bool) {
        guard on != overIcon else { return }
        let old = PinnedIconHover.subtitle(overIcon: overIcon, separating: separating, resting: resting)
        overIcon = on
        separating = on && GetKeyState(0x11) < 0
        let new = PinnedIconHover.subtitle(overIcon: overIcon, separating: separating, resting: resting)
        refreshIcon()
        // The leaving words stay on the line until it has faded.
        if let new { line.text = new }
        if PinnedIconHover.slides(from: old, to: new) {
            if WinAppearance.reduceMotion {
                slide = nil
                apply(on ? 1 : 0)
            } else {
                slide = (shown, on ? 1 : 0, Self.now)
            }
        }
        // Ctrl can change while the pointer rests on the icon: the tick watches it.
        if overIcon || slide != nil { startTicking() }
    }

    private func refreshIcon() {
        let home = overIcon && !separating
        homeIcon.visibility = home ? .visible : .collapsed
        ownIcon.visibility = home ? .collapsed : .visible
        let shows = PinnedIconHover.showsSlash(navigatedAway: true, overIcon: overIcon, rowHovered: rowHovered, highlighted: selected)
        // Keep the slash slot: hiding it must not shift the title sideways during its vertical slide.
        slash.opacity = shows ? 1 : 0
        region.background = overIcon ? fill : UI.brush(0, 0, 0, alpha: 0)
    }

    private func apply(_ f: Double) {
        shown = f
        guard resting == nil else { return }
        line.opacity = f
        shift.y = -Self.lineHeight / 2 * f
    }

    private static var now: Double { Double(GetTickCount64()) / 1000 }

    private func startTicking() {
        if timer == nil {
            timer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer()
            timer?.interval = TimeSpan(duration: 16 * 10_000)
            timer?.isRepeating = true
            timer?.tick.addHandler { [weak self] _, _ in self?.tick() }
        }
        try? timer?.start()
    }

    private func tick() {
        if let s = slide {
            let p = PinnedIconHover.progress(elapsed: Self.now - s.start)
            apply(s.from + (s.to - s.from) * p)
            if p >= 1 { slide = nil }
        }
        if overIcon {
            let ctrl = GetKeyState(0x11) < 0
            if ctrl != separating {
                separating = ctrl
                line.text = PinnedIconHover.subtitle(overIcon: true, separating: ctrl, resting: resting) ?? ""
                refreshIcon()
            }
        } else if slide == nil, resting != nil || shown == 0 {
            // Off the icon and settled: the row's own words come back.
            if let resting { line.text = resting }
            try? timer?.stop()
        }
    }

    /// The sidebar rebuilt its rows: nothing more to animate.
    func stop() {
        try? timer?.stop()
        slide = nil
    }
}
