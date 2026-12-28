import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinUI

/// A Boost on Library ▸ Boosts (the Mac's BoostRowCell, Arc 1.172.1): its site's icon on a 44 DIP light tile with a
/// white rim, its name over its site, and under the pointer a 36 × 24 DIP switch. One that's off keeps its row, its
/// icon dimmed under a diagonal stroke. The page keeps the row while the Boost changes, so its switch slides.
@MainActor
final class LibraryBoostRow {
    let root = Grid()
    private(set) var boost: Boost
    var onOpen: () -> Void = {}
    var onFlip: () -> Void = {}
    /// The name typed in the row (Rename), nil when Escape kept the old one. The field is gone by then.
    var onRenamed: (String?) -> Void = { _ in }

    private let palette: SidebarPalette
    private let tones: ZapShelfTones
    private let title: TextBlock
    private let detail: TextBlock
    private let words = StackPanel()
    private let picture = Border()
    private let strike = Grid()
    private let open: Button
    private let toggle: Button
    private let knob = Border()
    private let slide = TranslateTransform()
    private var field: TextBox?
    private var hovering = false
    /// Where the switch is: 0 off, 1 on.
    private lazy var travel = Tween(boost.enabled ? 1 : 0) { [weak self] v in self?.drawSwitch(v) }
    /// Controls built from Swift are only wrappers: kept here so their handlers find them.
    private var kept: [AnyObject] = []

    private static let tileSide = 44.0

    init(_ boost: Boost, icon: WriteableBitmap?, palette: SidebarPalette, tones: ZapShelfTones, menu: MenuFlyout) {
        self.boost = boost
        self.palette = palette
        self.tones = tones
        title = UI.text(boost.name, size: 14, color: palette.text)
        detail = UI.text(boost.host, size: 12, color: palette.secondaryText)

        let tile = Grid()
        tile.width = LibraryBoostRow.tileSide
        tile.height = LibraryBoostRow.tileSide
        let ground = Border()
        ground.background = UI.brush(237, 237, 237)
        ground.borderBrush = UI.brush(255, 255, 255)
        ground.borderThickness = Thickness(left: 3, top: 3, right: 3, bottom: 3)
        ground.cornerRadius = LibraryBoostRow.radius(10)
        ground.child = picture
        picture.horizontalAlignment = .center
        picture.verticalAlignment = .center
        tile.children.append(ground)
        // The halo keeps the stroke apart from a dark icon.
        for (width, brush) in [(6.5, UI.brush(255, 255, 255, alpha: 140)), (3.5, UI.brush(0, 0, 0, alpha: 128))] {
            let line = WinUI.Path()
            line.data = LibraryBoostRow.diagonal
            line.stroke = brush
            line.strokeThickness = width
            line.strokeStartLineCap = .round
            line.strokeEndLineCap = .round
            strike.children.append(line)
        }
        tile.children.append(strike)
        tile.margin = Thickness(left: 6, top: 0, right: 0, bottom: 0)
        tile.verticalAlignment = .center

        words.spacing = 1
        words.verticalAlignment = .center
        words.children.append(title)
        words.children.append(detail)
        let content = Grid()
        content.columnDefinitions.append(UI.column(UI.auto))
        content.columnDefinitions.append(UI.column(UI.star))
        content.columnSpacing = 8
        content.children.append(tile)
        content.children.append(words)
        try? Grid.setColumn(words, 1)

        let none = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        let openBox = Action(), flipBox = Action()
        open = UI.button(content, padding: none) { openBox.run() }
        open.horizontalAlignment = .stretch
        open.verticalAlignment = .stretch
        open.horizontalContentAlignment = .stretch
        open.cornerRadius = LibraryBoostRow.radius(10)
        // The row's own fill marks the pointer, also when it is on the switch.
        for key in ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed"] { _ = open.resources.insert(key, UI.clear) }

        knob.width = 18
        knob.height = 18
        knob.cornerRadius = LibraryBoostRow.radius(9)
        knob.background = palette.isDark ? UI.brush(38, 38, 38) : UI.brush(tones.cream)
        knob.horizontalAlignment = .left
        knob.verticalAlignment = .center
        knob.margin = Thickness(left: 3, top: 0, right: 0, bottom: 0)
        knob.renderTransform = slide
        toggle = UI.button(knob, padding: none) { flipBox.run() }
        toggle.width = 36
        toggle.height = 24
        toggle.minWidth = 0
        toggle.minHeight = 0
        toggle.cornerRadius = LibraryBoostRow.radius(12)
        toggle.horizontalAlignment = .right
        toggle.verticalAlignment = .center
        toggle.horizontalContentAlignment = .left
        toggle.margin = Thickness(left: 0, top: 0, right: 10, bottom: 0)
        toggle.visibility = .collapsed

        root.height = LibraryLayout.rowHeight - 4
        root.margin = Thickness(left: 4, top: 2, right: 4, bottom: 2)
        root.cornerRadius = LibraryBoostRow.radius(10)
        root.background = UI.clear
        root.children.append(open)
        root.children.append(toggle)
        root.contextFlyout = menu
        kept = [tile, ground, content, menu, openBox, flipBox]

        openBox.run = { [weak self] in
            guard let self, self.field == nil else { return }
            self.onOpen()
        }
        flipBox.run = { [weak self] in self?.onFlip() }
        root.pointerEntered.addHandler { [weak self] _, _ in self?.hover(true) }
        root.pointerExited.addHandler { [weak self] _, _ in self?.hover(false) }
        // Tab reaches the switch too, which only the pointer would show otherwise.
        open.gotFocus.addHandler { [weak self] _, _ in self?.toggle.visibility = .visible }
        toggle.lostFocus.addHandler { [weak self] _, _ in self?.refresh() }
        drawSwitch(travel.value)
        show(boost, icon: icon)
    }

    /// The Boost as it is now: its switch slides when it was flipped.
    func show(_ boost: Boost, icon: WriteableBitmap?) {
        self.boost = boost
        title.text = boost.name
        detail.text = boost.host
        if let icon {
            picture.child = UI.image(icon, size: 22)
        } else {
            let brush = FontIcon()
            brush.glyph = WinGlyph.code("paintbrush.pointed")
            brush.fontSize = 18
            brush.foreground = UI.brush(0, 0, 0, alpha: 128)
            picture.child = brush
        }
        picture.opacity = boost.enabled ? 1 : 0.5
        strike.visibility = boost.enabled ? .collapsed : .visible
        travel.go(to: boost.enabled ? 1 : 0, duration: 0.15, curve: TimingCurve(0.42, 0, 0.58, 1))
        try? AutomationProperties.setName(open, "\(boost.name), \(boost.host)\(boost.enabled ? "" : ", off")")
        try? AutomationProperties.setName(toggle, boost.enabled ? "Turn Boost off" : "Turn Boost on")
        refresh()
    }

    /// Rename, in the row as in Arc: Return and a click elsewhere keep what was typed, Escape the old name.
    /// `focus` gives the field the keyboard once it is on screen.
    func beginRename(focus: @escaping @MainActor (TextBox) -> Void) {
        guard field == nil else { return }
        let f = TextBox()
        f.text = boost.name
        f.fontSize = 14
        f.minHeight = 0
        f.padding = Thickness(left: 6, top: 3, right: 6, bottom: 3)
        f.isSpellCheckEnabled = false
        f.isTextPredictionEnabled = false
        f.verticalAlignment = .center
        f.horizontalAlignment = .stretch
        // Over the name, short of the switch.
        f.margin = Thickness(left: 6 + Self.tileSide + 2, top: 0, right: 54, bottom: 0)
        try? AutomationProperties.setName(f, L10n.tr("Name"))
        f.previewKeyDown.addHandler { [weak self] _, args in
            guard let args else { return }
            switch Int32(truncatingIfNeeded: args.key.rawValue) {
            case 0x0D: args.handled = true; self?.endRename(keep: true)   // Return
            case 0x1B: args.handled = true; self?.endRename(keep: false)  // Escape
            default: break
            }
        }
        f.lostFocus.addHandler { [weak self] _, _ in self?.endRename(keep: true) }
        f.loaded.addHandler { [weak self] _, _ in
            guard let f = self?.field else { return }
            focus(f)
        }
        field = f
        words.opacity = 0
        root.children.append(f)
        refresh()
    }

    private func endRename(keep: Bool) {
        // Cleared first: taking the field away loses its focus, which ends the rename again.
        guard let f = field else { return }
        let typed = f.text
        field = nil
        words.opacity = 1
        root.children.removeAtEnd()
        refresh()
        onRenamed(keep ? typed : nil)
    }

    private func hover(_ on: Bool) {
        hovering = on
        refresh()
    }

    private func refresh() {
        let lit = hovering || field != nil
        root.background = lit ? palette.selected : UI.clear
        toggle.visibility = lit ? .visible : .collapsed
        // The words end before the switch.
        words.margin = Thickness(left: 0, top: 0, right: lit ? 54 : 8, bottom: 0)
    }

    private func drawSwitch(_ v: Double) {
        slide.x = 12 * v
        let on = palette.isDark ? RGB.white : tones.ink
        let off = palette.isDark ? RGB.white : RGB.black
        let fill = UI.brush(off.mixed(with: on, v), alpha: UI.byte(0.16 + ((palette.isDark ? 0.85 : 1) - 0.16) * v))
        toggle.background = fill
        for key in ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed"] { _ = toggle.resources.insert(key, fill) }
    }

    private static func radius(_ r: Double) -> CornerRadius { CornerRadius(topLeft: r, topRight: r, bottomRight: r, bottomLeft: r) }

    /// From the tile's bottom left to its top right, 9 DIPs in.
    private static var diagonal: PathGeometry {
        let figure = PathFigure()
        figure.startPoint = WindowsFoundation.Point(x: 9, y: Float(tileSide - 9))
        figure.isClosed = false
        figure.isFilled = false
        let line = LineSegment()
        line.point = WindowsFoundation.Point(x: Float(tileSide - 9), y: 9)
        let segments = PathSegmentCollection()
        segments.append(line)
        figure.segments = segments
        let figures = PathFigureCollection()
        figures.append(figure)
        let geometry = PathGeometry()
        geometry.figures = figures
        return geometry
    }

    /// A click's work, set once the row is whole.
    private final class Action {
        var run: () -> Void = {}
    }
}
