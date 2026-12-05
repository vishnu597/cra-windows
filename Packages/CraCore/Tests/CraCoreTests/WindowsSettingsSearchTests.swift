import Testing
@testable import CraCore

/// Windows uses the same ranking, but only offers controls its own panes can reveal (Discussion #1089).
@Suite struct WindowsSettingsSearchTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func unsupportedSettingsNeverBecomeResults() {
        for query in ["iCloud", "Dock", "Apple Intelligence", "fingerprinting", "plugins", "agents", "Mac", "⌘"] {
            #expect(WindowsSettingsSearch.results(for: query).isEmpty, "Unsupported Windows setting: \(query)")
        }
        #expect(WindowsSettingsSearch.results(for: "cookie banners").first?.entry.title == "Block cookie banners")
        #expect(WindowsSettingsSearch.results(for: "").isEmpty)
        #expect(WindowsSettingsSearch.results(for: "  ").isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func rankingAndWindowsNamesUseTheSharedSearch() {
        let entries = WindowsSettingsSearch.entries
        #expect(entries.count == 48) // Every shared route still resolves against the generated index.
        let expected = SettingsSearch.results(for: "tabs", in: entries, limit: 3)
        #expect(WindowsSettingsSearch.results(for: "tabs", limit: 3).map(\.entry) == expected)
        #expect(WindowsSettingsSearch.results(for: "SECURE dn").first?.entry.title == "Secure DNS")
        #expect(WindowsSettingsSearch.results(for: "ecure").isEmpty)
        #expect(WindowsSettingsSearch.results(for: "notification area").first?.destination.pane == .advanced)
        #expect(WindowsSettingsSearch.results(for: "tabs color").first?.destination.pane == .tabs)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func movedRowsAndAliasesRevealTheWindowsControl() {
        let cases: [(String, DiaSettingsPane, String)] = [
            ("Import from another browser", .general, "Import from another browser"),
            ("Search engine", .profiles, "Search engine"),
            ("Archive tabs I haven’t used in", .tabs, "Archive tabs I haven’t used in:"),
            ("Free memory from tabs", .tabs, "Free memory from tabs I haven’t used in:"),
            ("Secure DNS", .privacy, "Secure DNS"),
            ("Air Traffic Control", .links, "Air Traffic Control…"),
            ("App icon", .general, "Choose Image…"),
        ]
        for (query, pane, target) in cases {
            let result = WindowsSettingsSearch.results(for: query).first
            #expect(result?.destination == WindowsSettingsSearch.Destination(pane: pane, target: target))
        }
        #expect(WindowsSettingsSearch.entries.allSatisfy { entry in
            guard let destination = WindowsSettingsSearch.destination(for: entry) else { return false }
            return DiaSettingsPane.windowsPanes.contains(destination.pane) && !destination.target.isEmpty
        })
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func keyboardSelectionStopsAtTheEndsAndHandlesNoResults() {
        #expect(WindowsSettingsSearch.selection(afterMoving: 1, from: 0, count: 3) == 1)
        #expect(WindowsSettingsSearch.selection(afterMoving: -1, from: 0, count: 3) == 0)
        #expect(WindowsSettingsSearch.selection(afterMoving: 1, from: 2, count: 3) == 2)
        #expect(WindowsSettingsSearch.selection(afterMoving: -1, from: 2, count: 3) == 1)
        #expect(WindowsSettingsSearch.selection(afterMoving: 1, from: 0, count: 0) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func missingAndConditionalTargetsAreRejectedBeforeRanking() {
        let results = WindowsSettingsSearch.results(for: "tabs")
        let missing = Set(results.map(\.destination))
        #expect(!missing.isEmpty)
        #expect(WindowsSettingsSearch.results(for: "tabs", unavailable: missing).isEmpty)
        let row = SettingsEntry(tab: .max, section: "", title: "Ask on Page", detail: "", marked: true)
        #expect(WindowsSettingsSearch.destination(for: row) == nil)
        let engine = WindowsSettingsSearch.results(for: "Search engine").first!
        #expect(WindowsSettingsSearch.destination(for: engine.entry, availableTargets: []) == nil)
        #expect(WindowsSettingsSearch.destination(for: engine.entry, availableTargets: ["Search engine"]) == engine.destination)
        #expect(WindowsSettingsSearch.results(for: "tabs", unavailable: [results[0].destination], limit: 1).first == results.dropFirst().first)
    }
}
