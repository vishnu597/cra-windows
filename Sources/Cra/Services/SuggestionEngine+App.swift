import Foundation

extension SuggestionEngine {
    /// The Mac's engine (CraCore's SuggestionEngine): the key bindings' commands, Chromium's search engines and history
    /// through SearchEngines and ChromiumHistory, Google's suggestions, and CraLog. AppDelegate adds the window's hooks.
    convenience init(store: SidebarStore, bindings: KeyBindingRegistry) {
        self.init(store: store, commands: { bindings.commandBarCommands },
                  load: SearchSuggestLoader.load,
                  engines: { profile, legacy in
                      _ = SearchEngines.shared.spaceTriggers(profilePath: profile)
                      return (SearchEngines.shared.defaultEngine(profilePath: profile, legacy: legacy),
                              SearchEngines.shared.keywords(profilePath: profile))
                  },
                  spaceTriggers: { SearchEngines.shared.spaceTriggers(profilePath: $0) })
        seedSiteSearches = {
            SearchEngines.shared.seedSiteSearches(profilePath: $0)
            return SearchEngines.shared.rowsDecideSiteSearch(profilePath: $0)
        }
        chromium = ChromiumHistory()
        // While the bar is open, the keywords come from SearchEngines' cache, read off the main thread.
        cachedKeywords = { SearchEngines.shared.cachedKeywords(profilePath: $0, onRefresh: $1) }
        warmKeywords = { SearchEngines.shared.warmKeywords(profilePath: $0, onRefresh: $1) }
        log = { CraLog.note($0) }
    }
}
