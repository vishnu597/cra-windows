import CraCore
import Testing

/// Windows' Settings search (Discussion #1089) over the rows its panes name, ranked as the Mac's.
struct WindowsSettingsSearchTests {
    @Test func windowsFindsTranslatedRowsAndPreservesTheirOriginalKeys() {
        let row = WindowsSettingsEntry(pane: .general, section: "System", title: "Language",
                                       detail: "Restart Cra to apply the change.")
        let french = L10nCatalog(language: "fr", strings: [
            "Language": "Langue", "System": "Système", "General": "Général",
            "Restart Cra to apply the change.": "Redémarrez Cra pour appliquer la modification."
        ])
        L10n.using(french) {
            for text in ["language", "langue", "système langue", "Général redem"] {
                #expect(WindowsSettingsSearch.results(for: text, in: [row]) == [row])
            }
            #expect(row.place == "Général ▸ Système")
            #expect(row.title == "Language")
        }
        let chinese = L10nCatalog(language: "zh-Hans", strings: ["Language": "显示语言"])
        L10n.using(chinese) {
            #expect(WindowsSettingsSearch.results(for: "语言", in: [row]) == [row])
        }
    }

    private let entries = [
        WindowsSettingsEntry(pane: .advanced, section: "Command bar", title: "", detail: ""),
        WindowsSettingsEntry(pane: .advanced, section: "", title: "Command bar", detail: ""),
        WindowsSettingsEntry(pane: .advanced, section: "Command bar", title: "Recent tabs",
                             detail: "How many recent tabs the command bar lists before you type."),
        WindowsSettingsEntry(pane: .advanced, section: "Cra", title: "Power saving mode", detail: "A page loading in a window behind shows its loading bar still."),
        WindowsSettingsEntry(pane: .tabs, section: "Tab Cleanup", title: "Show a toast when tabs are archived", detail: ""),
        WindowsSettingsEntry(pane: .general, section: "", title: "Switch to Dark Mode", detail: ""),
        WindowsSettingsEntry(pane: .general, section: "", title: "Dark Mode", detail: ""),
        WindowsSettingsEntry(pane: .tabs, section: "Tab Cleanup", title: "Show a toast when tabs are archived", detail: "again"),
    ]

    @Test func wordsStartWordsAndTitlesRankFirst() {
        #expect(WindowsSettingsSearch.results(for: "dark", in: entries).map(\.title) == ["Dark Mode", "Switch to Dark Mode"])
        #expect(WindowsSettingsSearch.results(for: "ark", in: entries).isEmpty, "a word has to start a word")
        #expect(WindowsSettingsSearch.results(for: "  ", in: entries).isEmpty)
        // Title words beat a section; a detail match comes last.
        #expect(WindowsSettingsSearch.results(for: "command", in: entries).map(\.title) == ["Command bar", "Recent tabs"])
        #expect(WindowsSettingsSearch.results(for: "loading", in: entries).map(\.title) == ["Power saving mode"])
        #expect(WindowsSettingsSearch.results(for: "POWER sav", in: entries).first?.place == "Advanced ▸ Cra")
    }

    @Test func aRowNamedTwiceIsListedOnceAndUntitledSectionsNever() {
        let toast = WindowsSettingsSearch.results(for: "toast", in: entries)
        #expect(toast.count == 1 && toast[0].place == "Tabs ▸ Tab Cleanup")
        #expect(!WindowsSettingsSearch.results(for: "command", in: entries).contains { $0.title.isEmpty })
        #expect(WindowsSettingsSearch.results(for: "tabs", in: entries, limit: 1).count == 1)
    }

    /// The same ranking as the Mac's SettingsSearch on entries both can name.
    @Test func ranksAsTheMacDoes() {
        let mac = [SettingsEntry(tab: .general, section: "", title: "Switch to Dark Mode", detail: "", marked: true),
                   SettingsEntry(tab: .general, section: "", title: "Dark Mode", detail: "", marked: true),
                   SettingsEntry(tab: .general, section: "System", title: "Default browser", detail: "Dark", marked: true)]
        let win = mac.map { WindowsSettingsEntry(pane: .general, section: $0.section, title: $0.title, detail: $0.detail) }
        for query in ["dark", "mode", "default", "dark mode", "system"] {
            #expect(WindowsSettingsSearch.results(for: query, in: win).map(\.title) == SettingsSearch.results(for: query, in: mac).map(\.title), "\(query)")
        }
    }
}
