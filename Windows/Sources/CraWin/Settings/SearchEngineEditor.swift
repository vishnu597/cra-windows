import CraCore
import Foundation
import UWP
import WindowsFoundation
import WinUI

/// Profiles ▸ Search. Custom engines and shortcut overrides live in Cra's settings. Chromium owns
/// each profile's default and its own keyword rows.
@MainActor
final class SearchEngineEditor {
    let root = StackPanel()
    private let store: SidebarStore
    private let changed: @MainActor () -> Void
    private let pick = ComboBox()
    private let address = TextBox()
    private let name = TextBox()
    private let keyword = TextBox()
    private let save = Button()
    private let remove = Button()
    private let reset = Button()
    private let message: TextBlock
    private var custom: [CustomSearchEngine] = []
    private var overrides: [String: String] = [:]
    private var disabled: Set<String> = []
    private var rebuilding = false

    private enum Choice {
        case new
        case custom(CustomSearchEngine)
        case site(SiteSearch)
    }

    private var choice: Choice {
        let i = Int(pick.selectedIndex) - 1
        if custom.indices.contains(i) { return .custom(custom[i]) }
        let j = i - custom.count
        if SiteSearch.all.indices.contains(j) { return .site(SiteSearch.all[j]) }
        return .new
    }

    init(store: SidebarStore, palette: SettingsPalette, changed: @escaping @MainActor () -> Void) {
        self.store = store
        self.changed = changed
        message = UI.text("", size: 12, color: palette.secondaryText, trimmed: false)
        message.textWrapping = .wrap
        root.spacing = 8
        root.margin = Thickness(left: 0, top: 16, right: 0, bottom: 6)
        root.children.append(SettingsPanes.header("Search engines and site shortcuts", palette: palette))
        root.children.append(SettingsPanes.note("Use %s for the search words. Choose a saved engine to rename it or a site to change its search address.", palette: palette))
        SettingsIndexRecorder.row("Site shortcuts", detail: "Custom search engines", element: pick)
        pick.horizontalAlignment = .stretch
        try? AutomationProperties.setName(pick, L10n.tr("Search engine"))
        pick.selectionChanged.addHandler { [weak self] _, _ in
            guard let self, !self.rebuilding else { return }
            self.load()
        }
        root.children.append(pick)
        address.placeholderText = "https://example.com/search?q=%s"
        name.placeholderText = L10n.tr("Name")
        keyword.placeholderText = L10n.tr("Keyword")
        for field in [address, name, keyword] {
            try? AutomationProperties.setName(field, field.placeholderText)
            field.isSpellCheckEnabled = false
            root.children.append(field)
        }
        let actions = StackPanel()
        actions.orientation = .horizontal
        actions.spacing = 8
        reset.content = UI.text(L10n.tr("Reset"), trimmed: false)
        save.click.addHandler { [weak self] _, _ in self?.apply() }
        remove.click.addHandler { [weak self] _, _ in self?.removeOrRestore() }
        reset.click.addHandler { [weak self] _, _ in
            guard let self, case .site(let site) = self.choice else { return }
            self.store.settings.siteSearchAddresses[site.host] = nil
            self.refresh(self.pick.selectedIndex)
        }
        for button in [save, remove, reset] { actions.children.append(button) }
        root.children.append(actions)
        root.children.append(message)
        refresh(0)
    }

    func sync() {
        if custom != store.settings.customSearchEngines || overrides != store.settings.siteSearchAddresses
            || disabled != store.settings.disabledSiteSearches { refresh(0) }
    }

    private func refresh(_ index: Int32) {
        rebuilding = true
        custom = store.settings.customSearchEngines
        overrides = store.settings.siteSearchAddresses
        disabled = store.settings.disabledSiteSearches
        pick.items.clear()
        pick.items.append(L10n.tr("Add Search Engine"))
        for engine in custom { pick.items.append("\(engine.name)  ·  \(engine.keyword)") }
        for site in SiteSearch.all {
            let state = disabled.contains(site.host) ? "  ·  " + L10n.tr("Off") : ""
            pick.items.append("\(site.name)  ·  \(site.host)" + state)
        }
        pick.selectedIndex = index
        rebuilding = false
        load()
    }

    private func load() {
        name.visibility = .collapsed
        keyword.visibility = .collapsed
        address.isReadOnly = false
        remove.visibility = .visible
        reset.visibility = .collapsed
        save.content = UI.text(L10n.tr("Save"), trimmed: false)
        message.text = ""
        switch choice {
        case .new:
            address.text = ""
            save.content = UI.text(L10n.tr("Add"), trimmed: false)
            remove.visibility = .collapsed
        case .custom(let engine):
            address.text = engine.address
            address.isReadOnly = true
            name.text = engine.name
            keyword.text = engine.keyword
            name.visibility = .visible
            keyword.visibility = .visible
            remove.content = UI.text(L10n.tr("Remove"), trimmed: false)
        case .site(let site):
            address.text = overrides[site.host] ?? site.url
            remove.content = UI.text(disabled.contains(site.host) ? L10n.tr("Enable") : L10n.tr("Disable"), trimmed: false)
            reset.visibility = overrides[site.host] == nil ? .collapsed : .visible
        }
    }

    private func apply() {
        let engines = WinSearchEngines.shared
        let others = engines.freshKeywords(profilePath: store.profilePath(space: store.focusedSpaceID))
        let index = pick.selectedIndex
        switch choice {
        case .new:
            switch store.settings.addSearchEngine(address.text, others: others) {
            case .success: refresh(Int32(store.settings.customSearchEngines.count))
            case .failure(let problem):
                message.text = problem.message
                return
            }
        case .custom(let engine):
            if let problem = store.settings.editSearchEngine(engine.id, name: name.text, keyword: keyword.text, others: others) {
                message.text = problem.message
                return
            }
            if let updated = store.settings.customSearchEngines.first(where: { $0.id == engine.id }) {
                engines.refreshCustom(updated, previous: engine.keyword, store: store)
            }
            refresh(index)
        case .site(let site):
            if let problem = store.settings.setSiteSearchAddress(address.text, forHost: site.host) {
                message.text = problem.message
                return
            }
            refresh(index)
        }
        changed()
    }

    private func removeOrRestore() {
        switch choice {
        case .new: return
        case .custom(let engine):
            // A profile already using this engine keeps its own copy until its owner selects another.
            store.settings.removeSearchEngine(engine.id)
            refresh(0)
        case .site(let site):
            if disabled.contains(site.host) {
                store.settings.disabledSiteSearches.remove(site.host)
            } else {
                store.settings.disabledSiteSearches.insert(site.host)
            }
            refresh(pick.selectedIndex)
        }
        changed()
    }
}
