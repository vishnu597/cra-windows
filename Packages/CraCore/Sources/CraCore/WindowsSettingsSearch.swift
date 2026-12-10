import Foundation

/// One thing the Windows Settings window names that its search can find (the Mac's SettingsEntry,
/// Discussion #1089): a row, a section or a checkbox, on one of `DiaSettingsPane.windowsPanes`.
/// Windows reads them from its panes as they are built rather than from the Mac's generated index,
/// whose rows and tabs are the Mac's.
public struct WindowsSettingsEntry: Hashable, Sendable {
    public let pane: DiaSettingsPane
    /// The section header it is under ("" for none, and for a section itself).
    public let section: String
    public let title: String
    public let detail: String

    public init(pane: DiaSettingsPane, section: String, title: String, detail: String) {
        self.pane = pane
        self.section = section
        self.title = title
        self.detail = detail
    }

    /// "Advanced ▸ Command bar": the pane, and the section when there is one (the Mac's result row).
    public var place: String { section.isEmpty ? pane.title : "\(pane.title) ▸ \(section)" }
}

/// Settings search on Windows, ranked as the Mac's `SettingsSearch.results`: every word typed starts
/// a word in the entry's title, section or pane, or detail; titles rank above sections and panes,
/// which rank above details; a title the whole query starts ranks first.
public enum WindowsSettingsSearch {
    public static func results(for query: String, in entries: [WindowsSettingsEntry], limit: Int = 60) -> [WindowsSettingsEntry] {
        let terms = SettingsSearch.words(query)
        guard !terms.isEmpty else { return [] }
        let phrase = terms.joined(separator: " ")
        var scored: [(entry: WindowsSettingsEntry, score: Int, order: Int)] = []
        for (order, e) in entries.enumerated() where !e.title.isEmpty {
            let title = SettingsSearch.words(e.title), place = SettingsSearch.words(e.section + " " + e.pane.title)
            let detail = SettingsSearch.words(e.detail)
            var score = 0
            var all = true
            for t in terms {
                if title.contains(where: { $0.hasPrefix(t) }) { score += 3 }
                else if place.contains(where: { $0.hasPrefix(t) }) { score += 2 }
                else if detail.contains(where: { $0.hasPrefix(t) }) { score += 1 }
                else { all = false; break }
            }
            guard all else { continue }
            let joinedTitle = title.joined(separator: " ")
            if joinedTitle.hasPrefix(phrase) { score += 6 } else if joinedTitle.contains(phrase) { score += 3 }
            scored.append((e, score, order))
        }
        var seen = Set<String>()
        return scored
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
            .map(\.entry)
            .filter { seen.insert($0.pane.rawValue + "/" + $0.section + "/" + $0.title).inserted }
            .prefix(limit)
            .map { $0 }
    }
}
