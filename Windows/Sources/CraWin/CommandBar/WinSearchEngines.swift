import CraCEFWin
import CraCore
import Foundation
import WinAppSDK

/// Chromium's search engines, which chrome://settings/searchEngines edits (the Mac's SearchEngines): each profile's
/// keywords from its Web Data, and whether Space starts one. Profiles are named by their folder, nil for Default.
/// The default engine is still Cra's own setting here.
@MainActor
final class WinSearchEngines {
    static let shared = WinSearchEngines()

    /// By Web Data path, as last read.
    private var cache: [String: [ChromiumSearchEngine]] = [:]
    private var reading: Set<String> = []
    private var waiting: [String: [@MainActor () -> Void]] = [:]
    /// Profiles whose space-trigger choice was looked at this run (#944).
    private var spaceDefaultChecked: Set<String> = []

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
                      (ChromiumSearchEngine(legacy), WinSearchEngines.shared.keywords(profilePath: profile))
                  },
                  spaceTriggers: { WinSearchEngines.shared.spaceTriggers(profilePath: $0) })
        warmKeywords = { WinSearchEngines.shared.warm(profilePath: $0, changed: $1) }
    }
}
