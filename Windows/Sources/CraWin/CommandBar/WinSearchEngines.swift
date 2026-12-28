import CraCEFWin
import CraCore
import Foundation
import WinAppSDK
import WindowsFoundation

/// Chromium's search engines, which chrome://settings/searchEngines edits (the Mac's SearchEngines): each profile's
/// default engine from its live prefs (#1057), its keywords from its Web Data, and whether Space starts one. Profiles
/// are named by their folder, nil for Default.
@MainActor
final class WinSearchEngines {
    static let shared = WinSearchEngines()

    /// By Web Data path, as last read.
    private var cache: [String: [ChromiumSearchEngine]] = [:]
    private var reading: Set<String> = []
    private var waiting: [String: [@MainActor () -> Void]] = [:]
    /// Profiles whose space-trigger choice was looked at this run (#944).
    private var spaceDefaultChecked: Set<String> = []
    /// Profiles whose older Cra engine setting went to Chromium this run (once, whatever came of it).
    private var adopted: Set<String> = []
    /// Picks waiting for their profile to load, by profile folder ("" is Default).
    private var pending: [String: ChromiumSearchEngine] = [:]
    private var pendingTimer: WinAppSDK.DispatcherQueueTimer?
    /// Picks waiting for the extension that holds the profile's engine to be turned off (#1987).
    private var held: [String: (engine: ChromiumSearchEngine, profileID: UUID?)] = [:]

    // MARK: The default

    /// The engine typed searches go to in the profile (the Mac's defaultEngine): `legacy` is Cra's own setting, which
    /// Chromium gets once while the profile has never picked one, and which stands in until it has loaded.
    func defaultEngine(profilePath: String?, legacy: SearchEngine) -> ChromiumSearchEngine {
        let key = profilePath ?? ""
        func resolve() -> ProfileSearchEngine.Default {
            ProfileSearchEngine.resolve(waiting: pending[key],
                                        pick: Self.preference(ProfileSearchEngine.pickPref, profilePath),
                                        current: Self.preference(ProfileSearchEngine.currentPref, profilePath),
                                        guid: Self.preference(ProfileSearchEngine.pickedGUIDPref, profilePath),
                                        file: try? Data(contentsOf: file(profilePath, "Preferences")),
                                        legacy: legacy, adopted: adopted.contains(key))
        }
        if case .engine(let engine) = resolve() { return engine }
        adopted.insert(key)
        let engine = ChromiumSearchEngine.migrating(legacy, among: keywords(profilePath: profilePath))
        if write(engine, profilePath: profilePath) { return engine }
        if case .engine(let current) = resolve() { return current }
        return ChromiumSearchEngine(legacy)
    }

    /// Settings ▸ Profiles' pick: that profile's default only, as in Arc (#1057); a profile that hasn't loaded takes it
    /// once it has. Cra's own setting follows Default's pick only.
    func setDefault(_ engine: ChromiumSearchEngine, profileID: UUID?, store: SidebarStore) {
        let path = store.profilePath(profile: profileID), key = path ?? ""
        let rows = CustomSearchEngine.joined(keywords(profilePath: path), store.settings.customSearchEngines)
        let own = ProfileSearchEngine.own(engine, among: rows)
        held[key] = nil
        if Self.preference(ProfileSearchEngine.pickPref, path) != nil {
            pending[key] = nil
            guard write(own, profilePath: path) else { return print("Cra: the profile refused \(own.keyword) as its search engine") }
        } else {
            pending[key] = own
            watchPending()
        }
        if ProfileSearchEngine.appSettingFollows(profile: profileID),
           let legacy = SearchEngine.allCases.first(where: { ChromiumSearchEngine($0).keyword == engine.keyword }) {
            store.settings.searchEngine = legacy
        }
    }

    /// The turned-on extension that sets the profile's engine, when picking `engine` needs it off (#1987).
    func blocker(of engine: ChromiumSearchEngine, current: String, profileID: UUID?, store: SidebarStore) -> ExtensionList.Entry? {
        let path = store.profilePath(profile: profileID)
        guard let found = ExtensionList.shared.searchController(profilePath: path, chromiumCache: store.chromiumCache),
              ExtensionSearchControl.mustTurnOff(controller: found.id, current: current, picked: engine.keyword) else { return nil }
        return found
    }

    /// `engine` becomes the profile's as soon as the extension that holds it is off. Stock CEF has no call to turn an
    /// extension off, so the user does it on chrome://extensions, which Settings opens.
    func setDefaultOnceFree(_ engine: ChromiumSearchEngine, profileID: UUID?, store: SidebarStore) {
        held[store.profilePath(profile: profileID) ?? ""] = (engine, profileID)
        guard !followsExtensions else { return }
        followsExtensions = true
        ExtensionList.shared.onChange.append { [weak self, weak store] in
            // A turn later: told from inside Chromium's own change.
            _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { [weak self, weak store] in
                guard let self, let store else { return }
                for (key, wait) in self.held where ExtensionList.shared.searchController(profilePath: key.isEmpty ? nil : key,
                                                                                         chromiumCache: store.chromiumCache) == nil {
                    self.setDefault(wait.engine, profileID: wait.profileID, store: store)
                }
            }
        }
    }
    private var followsExtensions = false

    private func write(_ engine: ChromiumSearchEngine, profilePath: String?) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: engine.templateURLData) else { return false }
        return cra_cef_set_preference_json(profilePath, ProfileSearchEngine.pickPref, String(decoding: data, as: UTF8.self)) == 1
    }

    /// A profile's live pref as JSON, nil until it has loaded.
    private static func preference(_ name: String, _ profilePath: String?) -> String? {
        guard let json = cra_cef_preference_json(profilePath, name) else { return nil }
        defer { cra_data_free(json) }
        return String(cString: json)
    }

    /// Chromium takes a profile's prefs only once it has loaded it (a space's page loads it): until then the pick waits
    /// here, and searches and Settings read it.
    private func watchPending() {
        guard pendingTimer == nil else { return }
        pendingTimer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer()
        pendingTimer?.interval = WindowsFoundation.TimeSpan(duration: 500 * 10_000)
        pendingTimer?.isRepeating = true
        pendingTimer?.tick.addHandler { [weak self] _, _ in self?.applyPending() }
        try? pendingTimer?.start()
    }

    private func applyPending() {
        for (key, engine) in pending where Self.preference(ProfileSearchEngine.pickPref, key.isEmpty ? nil : key) != nil {
            pending[key] = nil
            if !write(engine, profilePath: key.isEmpty ? nil : key) { print("Cra: the profile refused \(engine.keyword) as its search engine") }
        }
        guard pending.isEmpty else { return }
        try? pendingTimer?.stop()
        pendingTimer = nil
    }

    // MARK: Keywords

    /// The same custom engines are available from the new space page and the space menu.
    func spaceEngines(profilePath: String?, store: SidebarStore) -> [ChromiumSearchEngine] {
        let rows = freshKeywords(profilePath: profilePath)
        return CustomSearchEngine.joined(rows, store.settings.customSearchEngines)
    }

    /// A renamed engine keeps its GUID. Update the profiles that picked that GUID, leaving other defaults alone.
    func refreshCustom(_ engine: CustomSearchEngine, previous: String, store: SidebarStore) {
        let profiles: [UUID?] = [nil] + store.profiles.map { $0.id }
        for id in profiles {
            let path = store.profilePath(profile: id)
            guard id == nil || path != nil else { continue }
            let current = defaultEngine(profilePath: path, legacy: store.settings.searchEngine)
            let rows = keywords(profilePath: path)
            if engine.isSame(as: current) { setDefault(engine.chromium, profileID: id, store: store) }
            if rows.contains(where: { $0.keyword.lowercased() == previous.lowercased() && !engine.isSame(as: $0) }) { continue }
            for space in store.spaces(usingProfile: id) where space.searchEngine?.lowercased() == previous.lowercased() {
                store.setSearchEngine(engine.keyword, forSpace: space.id)
            }
        }
    }

    /// The keywords as last read, or read now the first time.
    func keywords(profilePath: String?) -> [ChromiumSearchEngine] {
        cache[file(profilePath, "Web Data").path] ?? freshKeywords(profilePath: profilePath)
    }

    /// The keywords read now, for a menu; the last ones when the file can't be read.
    func freshKeywords(profilePath: String?) -> [ChromiumSearchEngine] {
        let data = file(profilePath, "Web Data")
        if let read = Self.read(data) { cache[data.path] = read }
        return cache[data.path] ?? []
    }

    /// Reads them again off the main thread as the bar opens; `changed` runs if they differ from the last ones.
    func warm(profilePath: String?, changed: @escaping @MainActor () -> Void) {
        let data = file(profilePath, "Web Data")
        let path = data.path
        waiting[path, default: []].append(changed)
        guard reading.insert(path).inserted else { return }
        let finished: @MainActor ([ChromiumSearchEngine]?) -> Void = { [weak self] engines in
            guard let self else { return }
            self.reading.remove(path)
            let callbacks = self.waiting.removeValue(forKey: path) ?? []
            guard let engines, engines != self.cache[path] else { return }
            self.cache[path] = engines
            for callback in callbacks { callback() }
        }
        let done = UncheckedSendable(value: finished)
        let queue = UncheckedSendable(value: (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil)
        DispatchQueue.global(qos: .userInitiated).async {
            let engines = Self.read(data)
            _ = try? queue.value?.tryEnqueue { onMain { done.value(engines) } }
        }
    }

    /// Whether Space after a keyword scopes the command bar in this profile, as "Activate keyword shortcuts with" on the
    /// settings page says. A loaded profile that never picked takes Arc's Tab alone, once (SiteSearch.takesArcSpaceDefault).
    func spaceTriggers(profilePath: String?) -> Bool {
        // Unlike the Mac: until the profile has loaded, Tab alone, so the hint promises no Space it may take back.
        guard let json = cra_cef_preference_json(profilePath, SiteSearch.spaceTriggersPref) else { return false }
        let live = String(cString: json)
        cra_data_free(json)
        if spaceDefaultChecked.insert(profilePath ?? "").inserted,
           SiteSearch.takesArcSpaceDefault(livePrefJSON: live, preferencesFile: try? Data(contentsOf: file(profilePath, "Preferences"))),
           cra_cef_set_preference_json(profilePath, SiteSearch.spaceTriggersPref, "false") == 1 {
            return false
        }
        return SiteSearch.spaceTriggers(prefJSON: live)
    }

    private func file(_ profilePath: String?, _ name: String) -> URL {
        (profilePath.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? WinPaths.chromiumCache.appendingPathComponent("Default", isDirectory: true)).appendingPathComponent(name)
    }

    /// Chromium keeps the database locked, so it is read without locks. nil when it can't be read whole.
    private nonisolated static func read(_ file: URL) -> [ChromiumSearchEngine]? {
        guard FileManager.default.fileExists(atPath: file.path), let db = SQLiteDatabase(immutable: file) else { return nil }
        defer { db.close() }
        return db.completeRows(ChromiumSearchEngine.keywordsQuery)?.compactMap { ChromiumSearchEngine(keywordsRow: $0) }
    }
}

extension SuggestionEngine {
    /// Windows' engine: `commands`, search suggestions, and Chromium's keywords through WinSearchEngines.
    convenience init(store: SidebarStore, commands: @escaping @MainActor () -> [CommandBarCommand]) {
        self.init(store: store, commands: commands, load: WinSuggestLoader.load,
                  engines: { profile, legacy in
                      (WinSearchEngines.shared.defaultEngine(profilePath: profile, legacy: legacy),
                       WinSearchEngines.shared.keywords(profilePath: profile))
                  },
                  spaceTriggers: { WinSearchEngines.shared.spaceTriggers(profilePath: $0) })
        warmKeywords = { WinSearchEngines.shared.warm(profilePath: $0, changed: $1) }
    }
}
