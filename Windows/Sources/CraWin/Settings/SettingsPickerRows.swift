import CraCore
import Foundation
import WinUI

/// Card rows with a pop-up of choices (the Mac's SettingsPlainRow with a Picker), and the Advanced
/// rows that use them: the command bar's row counts (#1333), Power saving mode (#1068) and Export
/// Data (#1200).
@MainActor
extension SettingsPanes {
    /// A card row whose trailing ComboBox lists `choices` by `label` and sets the store through `set`;
    /// `syncs` gets what puts it back in step when the setting changes elsewhere.
    static func pickerRow<Choice: Equatable>(_ title: String, detail: String?, choices: [Choice], label: @escaping (Choice) -> String,
                                             get: @escaping @MainActor () -> Choice, set: @escaping @MainActor (Choice) -> Void,
                                             palette: SettingsPalette, syncs: inout [() -> Void]) -> Grid {
        let picker = ComboBox()
        picker.verticalAlignment = .center
        picker.minWidth = 110
        for choice in choices { picker.items.append(label(choice)) }
        picker.selectedIndex = Int32(choices.firstIndex(of: get()) ?? -1)
        picker.selectionChanged.addHandler { [weak picker] _, _ in
            guard let picker else { return }
            let i = Int(picker.selectedIndex)
            guard choices.indices.contains(i), get() != choices[i] else { return }
            set(choices[i])
        }
        try? AutomationProperties.setName(picker, L10n.lookup(title))
        // The sync holds the picker: its handler's weak capture needs a Swift owner.
        syncs.append {
            let i = Int32(choices.firstIndex(of: get()) ?? -1)
            if picker.selectedIndex != i { picker.selectedIndex = i }
        }
        return cardRow(title, detail: detail, trailing: picker, palette: palette)
    }

    /// Advanced ▸ Command bar (#1333, not in Arc): how many recent tabs the empty bar lists and how
    /// many results once something is typed. Arc's bar lists five and fifteen, the first choices.
    /// With them, the Mac's Max ▸ "ChatGPT in the Command Bar" (Windows has no Max pane): ChatGPT
    /// among the bar's site searches, and its key, once its action is on Windows.
    static func commandBarRowCounts(store: SidebarStore, palette: SettingsPalette, syncs: inout [() -> Void]) -> [UIElement] {
        [
            settingSwitch(ChatGPTCommandBar.settingsTitle,
                          detail: ChatGPTCommandBar.settingsDetail(shortcut: WinKeyBindings.shared.action(ChatGPTCommandBar.actionID)?.primary?.windowsDisplay),
                          \.chatGPTInCommandBar, store: store, palette: palette, syncs: &syncs),
            pickerRow("Recent tabs",
                      detail: "How many recent tabs the command bar lists before you type. Five show at once; scroll or use the arrow keys for the rest.",
                      choices: CommandBarRowWindow.recentRowChoices, label: { "\($0)" },
                      get: { CommandBarRowWindow.recentRows(store.settings) }, set: { store.settings.commandBarRecentRows = $0 },
                      palette: palette, syncs: &syncs),
            pickerRow("Results",
                      detail: "How many results the command bar lists once you type. Five show at once; scroll or use the arrow keys for the rest.",
                      choices: CommandBarRowWindow.rowChoices, label: { "\($0)" },
                      get: { CommandBarRowWindow.rows(store.settings) }, set: { store.settings.commandBarRows = $0 },
                      palette: palette, syncs: &syncs),
        ]
    }

    /// Advanced ▸ Cra: Power saving mode (#1068, not in Arc), Export Data (Arc 1.176, #1200) and
    /// Check for Updates… (the Mac's Cra menu, WinUpdater).
    /// On Windows power saving holds the loading bar still in a window behind; the window keeps its
    /// shadow, which costs Windows nothing while idle.
    static func craCard(store: SidebarStore, palette: SettingsPalette, owner: @escaping @MainActor () -> UInt,
                        syncs: inout [() -> Void]) -> [UIElement] {
        let craHeader = header("Cra", palette: palette)
        craHeader.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 20, right: 0, bottom: 8)
        let export = Button()
        export.content = UI.text(L10n.tr("Export Data"), trimmed: false)
        export.verticalAlignment = .center
        export.click.addHandler { _, _ in SettingsPanes.exportData(store: store, owner: owner()) }
        try? AutomationProperties.setName(export, L10n.tr("Export Data"))
        // Cra ▸ Check for Updates… (WinUpdater), with the version this copy is.
        let update = Button()
        update.content = UI.text(L10n.tr("Check for Updates…"), trimmed: false)
        update.verticalAlignment = .center
        update.click.addHandler { _, _ in WinUpdater.shared.check(userAsked: true) }
        try? AutomationProperties.setName(update, L10n.tr("Check for Updates…"))
        let version = WinUpdater.shared.installed
        // Held by the sync so the buttons' handlers outlive the build.
        syncs.append { _ = export; _ = update }
        return [
            craHeader,
            card([
                pickerRow("Power saving mode",
                          detail: "A page loading in a window behind shows its loading bar still, so Windows doesn’t keep redrawing it. On battery does this only while the PC runs on its battery.",
                          choices: PowerSaving.allCases, label: \.title,
                          get: { store.settings.powerSaving }, set: { store.settings.powerSaving = $0 },
                          palette: palette, syncs: &syncs),
                cardRow("Export Data", detail: "Every space and its tabs, in the Markdown Arc writes.", trailing: export, palette: palette),
                cardRow("Updates",
                        detail: version.map { "Cra \($0). Cra looks for a newer version when it opens and every 8 hours." }
                            ?? "This copy isn’t an installed release, so it doesn’t update itself.",
                        trailing: update, palette: palette),
                // GitHub #476, not in Arc: a version that breaks something stays on New until it's fixed.
                pickerRow("Update channel",
                          detail: "New gets each version of Cra the day it comes out. Stable gets a version once it has held up on New.",
                          choices: UpdateChannel.allCases, label: \.title,
                          get: { WinUpdater.shared.channel }, set: { WinUpdater.shared.channel = $0 },
                          palette: palette, syncs: &syncs),
            ], palette: palette),
        ]
    }

    /// The Mac's SidebarExport.runDataExport: asks where to save CraCore's Markdown of every space
    /// (ArcDataExport) and writes it.
    static func exportData(store: SidebarStore, owner: UInt) {
        let text = ArcDataExport.markdown(store.document)
        guard let path = WinShell.save(owner: owner, title: "Export Data", fileName: ArcDataExport.fileName,
                                       typeName: "Markdown", fileExtension: "md") else { return }
        do {
            try text.write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
            print("Cra: data export: \(text.utf8.count) bytes")
        } catch {
            print("Cra: exporting data failed: \(error)")
        }
    }
}
