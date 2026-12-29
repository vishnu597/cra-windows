import CraCore
import Foundation
import WinUI

/// What a Settings pane names as it is built, for Settings search (Discussion #1089): its section
/// headers, its card rows and its checkboxes, each with the element a pick scrolls to. The Mac reads
/// a generated index of its own panes (SettingsIndex); Windows' panes differ, so they say what they
/// hold while `SettingsPanes` builds them (`header`, `cardRow`, the forms' groups and checkboxes).
@MainActor
final class SettingsIndexRecorder {
    struct Found {
        var entry: WindowsSettingsEntry
        let element: FrameworkElement
    }

    /// The recorder of the pane being built, if anyone asked.
    private static var active: SettingsIndexRecorder?
    private var staging: SettingsCardStaging?

    static func staged(_ row: UIElement) -> UIElement {
        active?.staging?.place(row) ?? row
    }

    let pane: DiaSettingsPane
    private(set) var found: [Found] = []
    private var section = ""
    /// Where the form group being built began: its checkboxes come before its label.
    private var groupStart = 0

    private init(pane: DiaSettingsPane) { self.pane = pane }

    /// Runs `build` for `pane` and returns what it made with what it named. The pane's own name
    /// comes first, so a search for it finds the pane.
    static func record<T>(_ pane: DiaSettingsPane, staging: SettingsCardStaging? = nil, _ build: () -> T) -> (T, [Found]) {
        let recorder = SettingsIndexRecorder(pane: pane)
        recorder.staging = staging
        let outer = active
        active = recorder
        defer { active = outer }
        let built = build()
        return (built, recorder.found)
    }

    /// A section header ("Command bar"): what follows is under it.
    static func section(_ title: String, element: FrameworkElement) {
        guard let r = active else { return }
        let name = Self.trimmed(title)
        r.found.append(Found(entry: WindowsSettingsEntry(pane: r.pane, section: "", title: name, detail: ""), element: element))
        r.section = name
        r.groupStart = r.found.count
    }

    /// A row, switch or checkbox titled `title`.
    static func row(_ title: String, detail: String?, element: FrameworkElement) {
        guard let r = active else { return }
        r.found.append(Found(entry: WindowsSettingsEntry(pane: r.pane, section: r.section, title: Self.trimmed(title), detail: detail ?? ""),
                             element: element))
    }

    /// A form's group label ("Tab Cleanup:"), made after its checkboxes: they go under it.
    static func formGroup(_ label: String, element: FrameworkElement) {
        guard let r = active else { return }
        let name = Self.trimmed(label)
        for i in r.groupStart..<r.found.count where r.found[i].entry.section.isEmpty {
            let e = r.found[i].entry
            r.found[i].entry = WindowsSettingsEntry(pane: e.pane, section: name, title: e.title, detail: e.detail)
        }
        r.found.append(Found(entry: WindowsSettingsEntry(pane: r.pane, section: "", title: name, detail: ""), element: element))
        r.groupStart = r.found.count
    }

    /// "Tab Cleanup:" without its colon, "Archive tabs I haven’t used in:" too.
    private static func trimmed(_ title: String) -> String {
        var t = title.trimmingCharacters(in: .whitespaces)
        if t.hasSuffix(":") { t.removeLast() }
        return t
    }
}

/// Construct the index and bindings immediately. Only attach offscreen card
/// content to XAML as each screenful is measured. The holder occupies a row
/// until the control is in place, even when the user scrolls ahead.
@MainActor
final class SettingsCardStaging {
    private var page: SettingsRowStaging
    private var pending: [(top: Double, slot: Border, row: UIElement)] = []

    init(visible: Double) { page = SettingsRowStaging(visible: visible) }

    func place(_ row: UIElement) -> UIElement {
        let top = page.place(pictured: false)
        guard !page.draws(top: top) else { return row }
        let slot = Border()
        slot.minHeight = Double(DiaSettingsMetrics.cardRowHeight)
        pending.append((top, slot, row))
        return slot
    }

    var done: Bool { pending.isEmpty }

    func advance(finish: Bool = false) {
        if finish { page.finish() } else { page.advance() }
        while let first = pending.first, page.draws(top: first.top) {
            first.slot.minHeight = 0
            first.slot.child = first.row
            pending.removeFirst()
        }
    }
}
