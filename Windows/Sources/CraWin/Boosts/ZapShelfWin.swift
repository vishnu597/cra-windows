import CraCEFWin
import CraCore
import Foundation
import UWP
import WinAppSDK
import WinSDK
import WindowsFoundation
import WinUI

/// Arc's Zap shelf (ZapShelfView on the Mac; its numbers are CraCore's BoostZap): 58 DIPs under the page, in the
/// toolbar's colour with a line on top. A 38 DIP cell per zap, a click on which shows the element again; the pointer
/// on one dims the page and turns the hint into "Restore <selector>". With nothing zapped the hint is centred. Done, at
/// the right, ends Zap. A window of its own, as the find bar is: Chromium's page covers XAML in the browser window.
@MainActor
final class ZapShelfWin {
    var onUnzap: (String) -> Void = { _ in }
    /// The pointer came onto a cell, or left the cells.
    var onDim: (Bool) -> Void = { _ in }
    var onDone: () -> Void = {}

    private let tones: ZapShelfTones
    private var zapped: [String]
    private var hovered: Int? { didSet { if (hovered == nil) != (oldValue == nil) { onDim(hovered != nil) } } }
    private let root = Grid()
    private let cells = StackPanel()
    private let hint = Grid()
    private var window: FloatingWindow?
    private var shown = false
    /// Controls built from Swift are only wrappers: kept here so their handlers find them.
    private var kept: [AnyObject] = []

    init(tones: ZapShelfTones, zapped: [String]) {
        self.tones = tones
        self.zapped = zapped
        root.background = UI.brush(tones.bar)
        root.requestedTheme = tones.dark ? .dark : .light
        let line = Border()
        line.height = 1
        line.verticalAlignment = .top
        line.background = UI.brush(tones.separator, alpha: UI.byte(0.1))
        hint.isHitTestVisible = false
        cells.orientation = .horizontal
        cells.spacing = BoostZap.cellGap
        cells.margin = Thickness(left: BoostZap.cellX(0), top: 0, right: 0, bottom: 0)
        cells.horizontalAlignment = .left
        cells.verticalAlignment = .center
        let title = UI.text(L10n.tr("Done"), size: 13, color: UI.brush(tones.ink), trimmed: false)
        title.fontWeight = UWP.FontWeight(weight: 600)
        let done = cell(title, width: BoostZap.doneSize.width) { [weak self] in self?.onDone() }
        done.horizontalAlignment = .right
        done.verticalAlignment = .center
        done.margin = Thickness(left: 0, top: 0, right: BoostZap.inset, bottom: 0)
        for part: FrameworkElement in [line, hint, cells, done] { root.children.append(part) }
        kept = [line, title, done]
        build()
    }

    func show(zapped: [String]) {
        guard zapped != self.zapped else { return }
        self.zapped = zapped
        // The cell under the pointer went, or another took its place.
        hovered = nil
        build()
    }

    /// Under the page at `frame` (window pixels); hidden without one.
    func place(_ frame: PixelRect?, owner: HostWindow) {
        guard let frame, frame.width > 0, frame.height > 0, let host = HWND(bitPattern: owner.hwnd) else {
            window?.hide()
            shown = false
            return
        }
        if window == nil {
            do {
                let w = try FloatingWindow(owner: owner, content: root)
                w.onClose = { [weak self] in self?.onDone() }
                cra_window_set_square(w.hwnd)
                window = w
            } catch {
                print("Cra: the Zap shelf could not open: \(error)")
                return
            }
        }
        var corner = POINT(x: frame.x, y: frame.y)
        _ = ClientToScreen(host, &corner)
        window?.place(origin: PointInt32(x: corner.x, y: corner.y), size: SizeInt32(width: frame.width, height: frame.height))
        // The page keeps the keyboard.
        if !shown { window?.showInactive() }
        shown = true
    }

    func close() {
        guard let window else { return }
        self.window = nil
        window.hide()
        // A turn later: Done's click runs inside the window's own messages.
        let held = self
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue {
            _ = held
            window.destroy()
        }
    }

    private func build() {
        cells.children.clear()
        kept = Array(kept.prefix(3))
        for (i, selector) in zapped.enumerated() {
            let glyph = FontIcon()
            glyph.glyph = WinGlyph.code("square.slash")
            glyph.fontSize = BoostZap.glyphSize
            glyph.foreground = UI.brush(tones.ink)
            let b = cell(glyph, width: BoostZap.cellSide) { [weak self] in
                self?.hovered = nil
                self?.onUnzap(selector)
            }
            try? AutomationProperties.setName(b, "Restore \(selector)")
            b.pointerEntered.addHandler { [weak self] _, _ in
                self?.hovered = i
                self?.drawHint()
            }
            b.pointerExited.addHandler { [weak self] _, _ in
                guard let self, self.hovered == i else { return }
                self.hovered = nil
                self.drawHint()
            }
            cells.children.append(b)
            kept += [glyph, b]
        }
        drawHint()
    }

    private func drawHint() {
        hint.children.clear()
        let ink = UI.brush(tones.text.color, alpha: UI.byte(tones.text.alpha))
        let row = StackPanel()
        row.orientation = .horizontal
        row.verticalAlignment = .center
        // A TextBlock leaves the spaces at its ends out of its width: the gap between two is the row's, a space of Segoe UI.
        let space = 13 * 0.274
        func words(_ text: String, weight: UInt16, _ brush: Brush) {
            let t = UI.text(text, size: 13, color: brush)
            t.fontWeight = UWP.FontWeight(weight: weight)
            t.verticalAlignment = .center
            row.children.append(t)
        }
        switch BoostZap.hint(zapped: zapped, hovered: hovered) {
        case .instructions:
            // Centred between the shelf's left inset and Done.
            row.horizontalAlignment = .center
            row.margin = Thickness(left: BoostZap.inset, top: 0, right: BoostZap.inset + BoostZap.doneSize.width, bottom: 0)
            row.spacing = space
            words("Click elements on the page to", weight: 500, ink)
            words("Zap", weight: 700, tones.dark ? UI.brush(tones.cream) : ink)
            words("them", weight: 500, ink)
            hint.children.append(row)
        case .clickToUnzap:
            row.horizontalAlignment = .left
            row.spacing = 4
            row.margin = Thickness(left: BoostZap.hintX(cells: zapped.count, pill: false), top: 0, right: 0, bottom: 0)
            let arrow = FontIcon()
            arrow.glyph = WinGlyph.code("arrow.left")
            arrow.fontSize = 11
            arrow.foreground = ink
            row.children.append(arrow)
            words("Click to unzap", weight: 600, ink)
            hint.children.append(row)
        case .restore(let selector):
            let pill = Border()
            let radius = BoostZap.restorePillHeight / 2
            pill.cornerRadius = CornerRadius(topLeft: radius, topRight: radius, bottomRight: radius, bottomLeft: radius)
            pill.height = BoostZap.restorePillHeight
            pill.background = UI.brush(tones.ink)
            pill.padding = Thickness(left: 10, top: 0, right: 10, bottom: 0)
            pill.horizontalAlignment = .left
            pill.verticalAlignment = .center
            // Short of Done, whatever the selector's length.
            pill.margin = Thickness(left: BoostZap.hintX(cells: zapped.count, pill: true), top: 0,
                                    right: BoostZap.inset * 2 + BoostZap.doneSize.width, bottom: 0)
            // On the ink the words are always light, as Arc's on its dark bar.
            let light = UI.brush(RGB.white.mixed(with: tones.cream, 0.3), alpha: UI.byte(0.9))
            row.spacing = space
            words("Restore", weight: 700, light)
            words(selector, weight: 500, light)
            pill.child = row
            hint.children.append(pill)
        }
    }

    /// A cream rounded button, Arc's darker cream under the pointer.
    private func cell(_ content: UIElement, width: Double, _ action: @escaping @MainActor () -> Void) -> Button {
        let b = UI.button(content, fill: UI.brush(tones.cream), padding: Thickness(left: 0, top: 0, right: 0, bottom: 0), action)
        b.width = width
        b.height = BoostZap.cellSide
        let r = BoostZap.cellCornerRadius
        b.cornerRadius = CornerRadius(topLeft: r, topRight: r, bottomRight: r, bottomLeft: r)
        for key in ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed"] { _ = b.resources.insert(key, UI.brush(tones.hoveredCell)) }
        return b
    }
}
