import WinUI

/// Native anchors belong to one Settings window, never a global registry. The wrappers are held for
/// the shown pane's lifetime: a XAML parent alone does not retain a Swift/WinRT control's wrapper.
@MainActor
final class SettingsSearchTargets {
    private struct Target {
        let row: FrameworkElement
        let control: Control?
        let paint: (Bool) -> Void
    }
    private var targets: [String: Target] = [:]
    private var highlighted: String?
    var names: Set<String> { Set(targets.keys) }

    func mark(_ title: String, row: FrameworkElement, control: Control? = nil) {
        let fill = UI.brush(63, 109, 245, alpha: 45)
        let paint: (Bool) -> Void
        if let grid = row as? Grid {
            let original = grid.background
            paint = { grid.background = $0 ? fill : original }
        } else if let control = row as? Control {
            let original = control.background
            paint = { control.background = $0 ? fill : original }
        } else {
            paint = { _ in }
        }
        targets[title] = Target(row: row, control: control, paint: paint)
    }

    func clear() {
        if let highlighted { targets[highlighted]?.paint(false) }
        highlighted = nil
        targets = [:]
    }

    func reveal(_ title: String) {
        guard let target = targets[title] else { return }
        if let highlighted { targets[highlighted]?.paint(false) }
        highlighted = title
        target.paint(true)
        // StartBringIntoView is asynchronous; the window lays out the new pane before calling us.
        try? target.row.startBringIntoView()
        if let control = target.control { _ = try? control.focus(.programmatic) }
    }
}
