import CraCore
import Foundation
import WinUI

extension SettingsPanes {
    /// The Mac's PluginsPane, nested in Extensions as it is there: each live folder plugin with
    /// Built-in or Installed plugin under its name, Remove… for a person's own and a switch to turn
    /// it on or off; Add Plugin… (a ZIP, after Arc's card that lists the sites it may load signed in
    /// as you) and Reload Plugins under the card; load errors in red.
    static func plugins(palette: SettingsPalette, owner: @escaping @MainActor () -> UInt,
                        presentDialog: @escaping @MainActor (AppDialog, @escaping (Int?) -> Void) -> Void) -> (element: UIElement, sync: () -> Void) {
        let registry = LiveFolderPluginStore.shared
        let stack = StackPanel()
        stack.orientation = .vertical
        stack.margin = Thickness(left: 0, top: 20, right: 0, bottom: 0)
        stack.children.append(header("Live folder plugins", palette: palette))
        let holder = Border()
        stack.children.append(holder)

        let buttons = Grid()
        buttons.margin = Thickness(left: 0, top: 7.5, right: 0, bottom: 0)
        buttons.columnDefinitions.append(UI.column(UI.auto))
        buttons.columnDefinitions.append(UI.column(UI.star))
        buttons.columnDefinitions.append(UI.column(UI.auto))
        let add = Button()
        add.content = UI.text(L10n.tr("Add Plugin…"), trimmed: false)
        buttons.children.append(add)
        let reload = Button()
        reload.content = UI.text(L10n.tr("Reload Plugins"), trimmed: false)
        buttons.children.append(reload)
        try? Grid.setColumn(reload, 2)
        stack.children.append(buttons)

        let footnote = UI.text(L10n.tr("Create folders from the sidebar’s Live Folders menu. Disabling or removing a plugin keeps its existing folders and tabs."),
                               size: 11, color: palette.secondaryText, trimmed: false)
        footnote.textWrapping = .wrap
        footnote.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 10, right: 0, bottom: 0)
        stack.children.append(footnote)
        let errors = UI.text("", size: 11, color: palette.error, trimmed: false)
        errors.textWrapping = .wrap
        errors.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 6, right: 0, bottom: 0)
        stack.children.append(errors)

        var error: String?
        var busy = false
        var kept: [AnyObject] = []
        var shown: String?
        func rebuild() {
            let lines = ([error].compactMap { $0 } + registry.failures)
            errors.text = lines.joined(separator: "\n")
            errors.visibility = lines.isEmpty ? .collapsed : .visible
            let idle = !busy && !registry.reloading
            add.isEnabled = idle
            reload.isEnabled = idle
            let packages = registry.packages.sorted { $0.manifest.name < $1.manifest.name }
            let signature = packages.map { "\($0.manifest.id)|\($0.manifest.version)|\(registry.isEnabled($0.manifest.id))" }.joined(separator: "\n")
                + "|\(idle)"
            guard signature != shown else { return }
            shown = signature
            var parts: [AnyObject] = []
            guard !packages.isEmpty else {
                let empty = UI.text(registry.loaded ? "No plugins installed." : "Loading…", color: palette.secondaryText, trimmed: false)
                empty.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 12, right: 0, bottom: 12)
                holder.child = card([empty], palette: palette)
                kept = []
                return
            }
            holder.child = card(packages.map { package in
                let id = package.manifest.id, name = package.manifest.name
                let trailing = StackPanel()
                trailing.orientation = .horizontal
                trailing.spacing = 12
                if !registry.isBundled(package) {
                    let remove = Button()
                    remove.content = UI.text(L10n.tr("Remove…"), trimmed: false)
                    remove.isEnabled = idle
                    try? AutomationProperties.setName(remove, "Remove \(name)…")
                    remove.click.addHandler { _, _ in
                        let dialog = AppDialog(title: "Remove “\(name)”?",
                            message: "The plugin will move to the Recycle Bin. Its existing folders and tabs will stay in the sidebar.",
                            actions: [DialogAction(L10n.tr("Remove Plugin"), role: .destructive), .cancel])
                        presentDialog(dialog) { picked in
                            guard picked == 0 else { return }
                            run { try await registry.remove(package) }
                        }
                    }
                    trailing.children.append(remove)
                    parts.append(remove)
                }
                let toggle = ToggleSwitch()
                toggle.onContent = ""
                toggle.offContent = ""
                toggle.minWidth = 0
                toggle.isOn = registry.isEnabled(id)
                toggle.isEnabled = idle
                try? AutomationProperties.setName(toggle, "Enable \(name)")
                toggle.toggled.addHandler { [weak toggle] _, _ in
                    guard let toggle, toggle.isOn != registry.isEnabled(id) else { return }
                    let on = toggle.isOn
                    run { await registry.setEnabled(on, id: id) }
                }
                trailing.children.append(toggle)
                parts.append(toggle)
                return cardRow("\(name) \(package.manifest.version)", detail: registry.isBundled(package) ? "Built-in" : "Installed plugin",
                               trailing: trailing, palette: palette)
            }, palette: palette)
            kept = parts
        }

        /// One change at a time; the pane redraws as it starts and once it's done.
        func run(_ work: @escaping @MainActor () async throws -> Void) {
            busy = true
            rebuild()
            Task { @MainActor in
                do { try await work(); error = nil } catch let failure { error = failure.localizedDescription }
                busy = false
                rebuild()
            }
        }

        reload.click.addHandler { _, _ in
            run {
                await registry.reload()
                await LiveFolderManager.shared.migrateFolders()
                LiveFolderManager.shared.refreshStale()
            }
        }
        add.click.addHandler { _, _ in
            guard let zip = WinShell.pickFile(owner: owner(), title: "Choose a ZIP archive containing a live folder plugin") else { return }
            busy = true
            rebuild()
            Task { @MainActor in
                defer { busy = false; rebuild() }
                let archive: LiveFolderPluginArchive
                do {
                    archive = try await Task.detached { try LiveFolderPluginArchive(url: zip) }.value
                } catch let failure {
                    error = failure.localizedDescription
                    return
                }
                let manifest = archive.package.manifest
                var permissions = manifest.sessionOrigins.map { "• " + $0 }
                if manifest.sessionSetting != nil { permissions.append("• The address you enter when you add its folder") }
                // A plugin reads these sites signed in as you, and can pass what it read from one to another.
                let message = permissions.isEmpty
                    ? "This plugin doesn’t use your browser session. It can’t read files or reach the network."
                    : "This plugin can load pages from these sites signed in as you, with the profile of the Space its folder is in, "
                        + "and can send what it reads to any of them:\n\n" + permissions.joined(separator: "\n")
                        + "\n\nOnly add plugins from people you trust."
                let dialog = AppDialog(title: "Add “\(manifest.name)”?", message: message, actions: [DialogAction(L10n.tr("Add Plugin")), .cancel])
                presentDialog(dialog) { picked in
                    guard picked == 0 else { return }
                    run { try await registry.install(archive.package.directory) }
                }
            }
        }
        rebuild()
        return (stack, rebuild)
    }
}
