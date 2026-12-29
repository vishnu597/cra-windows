import Foundation
import UWP
import WindowsFoundation
import WinUI

/// A plain 0…1 slider (this WinUI binding has no Slider): a track, its fill and a round thumb; a
/// press or drag sets the value where the pointer is.
@MainActor
final class FractionSlider {
    let root = Grid()
    private let fill = Border()
    private let thumb = WinUI.Ellipse()
    private var value: Double
    private var held = false {
        didSet { if oldValue != held { onEditing(held) } }
    }
    var onEditing: (Bool) -> Void = { _ in }
    private var width: Double { max(17, root.actualWidth > 0 ? root.actualWidth : 147) }
    private let changed: (Double) -> Void

    init(value: Double, stretches: Bool = false, changed: @escaping (Double) -> Void) {
        self.value = min(1, max(0, value))
        self.changed = changed
        if stretches {
            root.sizeChanged.addHandler { [weak self] _, _ in self?.layout() }
        } else { root.width = 147 }
        root.height = 20
        root.background = UI.clear
        let track = Border()
        track.height = 4
        track.cornerRadius = CornerRadius(topLeft: 2, topRight: 2, bottomRight: 2, bottomLeft: 2)
        track.background = UI.brush(200, 200, 204)
        track.verticalAlignment = .center
        fill.height = 4
        fill.cornerRadius = CornerRadius(topLeft: 2, topRight: 2, bottomRight: 2, bottomLeft: 2)
        fill.background = UI.brush(242, 164, 86)
        fill.horizontalAlignment = .left
        fill.verticalAlignment = .center
        thumb.width = 16
        thumb.height = 16
        thumb.fill = UI.brush(255, 255, 255)
        thumb.stroke = UI.brush(180, 180, 184)
        thumb.strokeThickness = 1
        thumb.horizontalAlignment = .left
        thumb.verticalAlignment = .center
        for part: FrameworkElement in [track, fill, thumb] {
            part.isHitTestVisible = false
            root.children.append(part)
        }
        root.pointerPressed.addHandler { [weak self] _, args in
            guard let self, let args, let p = try? args.getCurrentPoint(self.root),
                  (try? self.root.capturePointer(args.pointer)) == true else { return }
            args.handled = true
            self.held = true
            self.set(Double(p.position.x))
        }
        root.pointerMoved.addHandler { [weak self] _, args in
            guard let self, self.held, let args, let p = try? args.getCurrentPoint(self.root) else { return }
            args.handled = true
            self.set(Double(p.position.x))
        }
        root.pointerReleased.addHandler { [weak self] _, args in
            args?.handled = true
            self?.held = false
        }
        root.pointerCaptureLost.addHandler { [weak self] _, _ in self?.held = false }
        root.pointerCanceled.addHandler { [weak self] _, _ in self?.held = false }
        layout()
    }

    /// Sync a playing page without interrupting a drag or sending feedback.
    func display(_ fraction: Double) {
        guard !held else { return }
        value = min(1, max(0, fraction))
        layout()
    }

    private func set(_ x: Double) {
        value = min(1, max(0, (x - 8) / (width - 16)))
        layout()
        changed(value)
    }

    private func layout() {
        let x = value * (width - 16)
        fill.width = x + 8
        thumb.margin = Thickness(left: x, top: 0, right: 0, bottom: 0)
    }
}
