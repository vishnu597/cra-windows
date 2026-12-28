import CraCore
import Foundation
import WinAppSDK
import WinUI

/// The command bar's settings, where the Mac has them: each profile's search engine and the
/// engine's suggestions in Profiles (where Arc has them), and Advanced's Command bar card (the site's
/// colour, #457, and this space's tabs only, #307).
@MainActor
extension SettingsPanes {
    /// Profiles: Include search engine suggestions. The command bar's search-suggestions notice opens this pane.
    static func searchCard(store: SidebarStore, palette: SettingsPalette, syncs: inout [() -> Void]) -> Border {
        card([
            settingSwitch("Show past searches in site search", detail: nil, \.siteSearchHistory, store: store, palette: palette, syncs: &syncs),
            settingSwitch("Include search engine suggestions", detail: nil, \.searchSuggestions, store: store, palette: palette, syncs: &syncs),
        ], palette: palette)
    }

    /// The engine each profile's row shows (Settings ▸ Profiles).
    static func searchEngine(profileID: UUID?, store: SidebarStore) -> ChromiumSearchEngine {
        WinSearchEngines.shared.defaultEngine(profilePath: store.profilePath(profile: profileID), legacy: store.settings.searchEngine)
    }

    /// A profile's own search engine, as in Arc (the Mac's SearchEnginePicker, #1057): Chromium's built-in engines, Cra's
    /// additions and whichever is the default. `picked` runs after a pick, to redraw the row. An extension that sets the
    /// engine has to be off first (#1987): the question opens its page in chrome://extensions, and the pick follows.
    static func searchEngineButton(name: String, profileID: UUID?, store: SidebarStore,
                                   openProfilePage: @escaping @MainActor (String, UUID?) -> Void,
                                   presentDialog: @escaping @MainActor (AppDialog, @escaping (Int?) -> Void) -> Void,
                                   picked: @escaping @MainActor () -> Void, keep: (AnyObject) -> Void) -> Button {
        let engines = WinSearchEngines.shared, current = searchEngine(profileID: profileID, store: store)
        // A profile that never loaded has no list of its own yet: Default's built-in engines are the same ones.
        var list = engines.freshKeywords(profilePath: store.profilePath(profile: profileID)).filter(\.isBuiltIn)
        if list.isEmpty { list = engines.keywords(profilePath: nil).filter(\.isBuiltIn) }
        let button = Button()
        button.content = UI.text(current.name + "  ⌄", trimmed: false)
        try? AutomationProperties.setName(button, "Search engine for \(name)")
        let menu = MenuFlyout()
        for engine in ChromiumSearchEngine.settingsChoices(builtIn: list, custom: store.settings.customSearchEngines, current: current) {
            let item = ToggleMenuFlyoutItem()
            item.text = engine.name
            item.isChecked = engine.keyword == current.keyword
            item.click.addHandler { _, _ in
                guard engine.keyword != current.keyword else { return }
                guard let blocker = engines.blocker(of: engine, current: current.keyword, profileID: profileID, store: store) else {
                    engines.setDefault(engine, profileID: profileID, store: store)
                    // A turn later: the row is redrawn, this menu with it.
                    _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { picked() }
                    return
                }
                let dialog = AppDialog(title: "“\(blocker.name)” sets your search engine",
                                       message: "Turn it off in Extensions to search with \(engine.name).",
                                       actions: [DialogAction(L10n.tr("Open Extensions")), .cancel])
                presentDialog(dialog) { index in
                    guard index == 0 else { return }
                    engines.setDefaultOnceFree(engine, profileID: profileID, store: store)
                    openProfilePage("chrome://extensions/?id=\(blocker.id)", profileID)
                }
            }
            menu.items.append(item)
        }
        button.flyout = menu
        keep(menu)
        keep(button)
        return button
    }

    /// Advanced's Command bar card.
    static func commandBarSection(store: SidebarStore, palette: SettingsPalette, syncs: inout [() -> Void]) -> [UIElement] {
        [
            header("Command bar", palette: palette),
            card([
                // GitHub #457, not in Arc: Arc's bar stays neutral, with the site in the pill.
                settingSwitch("Fill the command bar with the site’s color",
                              detail: "When Tab starts a search on a site, like YouTube or GitHub, the command bar takes that site’s color until you leave the search.",
                              \.commandBarSiteColor, store: store, palette: palette, syncs: &syncs),
                // GitHub #307, not in Arc: Ctrl+T finds tabs in the window's space only.
                settingSwitch("Only this space’s tabs",
                              detail: "The command bar finds open tabs in the space you’re in, not in all your spaces.",
                              \.commandBarCurrentSpaceOnly, store: store, palette: palette, syncs: &syncs),
            ] + commandBarRowCounts(store: store, palette: palette, syncs: &syncs), palette: palette),
        ]
    }
}
