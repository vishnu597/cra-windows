import Foundation

/// Settings ▸ Profiles' "Search engine" is the chosen profile's own, as in Arc: each profile's card sets that profile's
/// Chromium default, so only the spaces on it search there (a space's own engine, #306, still comes first). Cra's
/// card set every profile at once (GitHub #1057).
public enum ProfileSearchEngine {
    /// Where Chromium keeps the engine picked on its settings page, as nested keys of a profile's Preferences file.
    public static let preferenceKeys = ["default_search_provider_data", "template_url_data"]

    /// Cra's own engine setting (settings.json `searchEngine`) stands in for a profile that has no engine of its own
    /// yet, and a new profile takes it when it loads. Only Default's pick moves it, so one profile's pick never
    /// reaches another.
    public static func appSettingFollows(profile: UUID?) -> Bool { profile == nil }

    /// Chromium's record of an engine picked as the profile's default (DefaultSearchManager): empty until one is.
    public static let pickedGUIDPref = "default_search_provider.guid"
    /// The live prefs of a profile: the pick, which reads as {} once Chromium has taken it, and its copy of the default.
    public static let pickPref = preferenceKeys.joined(separator: ".")
    public static let currentPref = preferenceKeys[0] + "." + mirroredKey

    /// Which engine a profile searches with, from what an app reads of it.
    public enum Default: Equatable, Sendable {
        case engine(ChromiumSearchEngine)
        /// The profile has loaded and never picked an engine, while Cra's own setting names another than Chromium's
        /// default: Chromium takes that one, once.
        case adoptsAppSetting
    }

    /// `waiting`: a pick the profile hasn't loaded to take. `pick`, `current` and `guid` are the live prefs above as JSON,
    /// nil while the profile hasn't loaded; `file` its Preferences, read only then. `adopted`: Chromium was given Cra's
    /// setting already this run, whatever came of it.
    public static func resolve(waiting: ChromiumSearchEngine?, pick: String?, current: String?, guid: String?,
                               file: @autoclosure () -> Data?, legacy: SearchEngine, adopted: Bool) -> Default {
        if let waiting { return .engine(waiting) }
        guard let pick else {
            return .engine(file().flatMap(engine(inPreferencesFile:)) ?? ChromiumSearchEngine(legacy))
        }
        if let picked = engine(json: pick) { return .engine(picked) }
        // Chromium keeps a pick as its GUID and empties the pick: a profile with one of its own keeps it (#1057).
        if legacy != .google, !adopted, !hasPick(guid: guid) { return .adoptsAppSetting }
        return .engine(current.flatMap(engine(json:)) ?? ChromiumSearchEngine(legacy))
    }

    private static func engine(json: String) -> ChromiumSearchEngine? {
        ((try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]).flatMap { ChromiumSearchEngine(templateURLData: $0) }
    }

    private static func hasPick(guid json: String?) -> Bool {
        guard let json, let guid = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed) as? String else { return false }
        return !guid.isEmpty
    }

    /// The profile's own row for `engine` where it has one, so Chromium keeps its GUID: the same built-in engine, else
    /// the same keyword.
    public static func own(_ engine: ChromiumSearchEngine, among engines: [ChromiumSearchEngine]) -> ChromiumSearchEngine {
        engines.first { ($0.isBuiltIn && $0.prepopulateID == engine.prepopulateID) || $0.keyword == engine.keyword } ?? engine
    }

    /// Chromium's copy of whichever engine is the profile's default, which it keeps once it has taken a pick (it empties
    /// `template_url_data` then and keeps the pick's GUID).
    public static let mirroredKey = "mirrored_template_url_data"

    /// The engine a profile's Preferences file holds, for a profile that hasn't loaded (Chromium reads the file then):
    /// a pick it hasn't taken yet, else the default it had when it last ran.
    public static func engine(inPreferencesFile data: Data) -> ChromiumSearchEngine? {
        guard let prefs = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let provider = prefs[preferenceKeys[0]] as? [String: Any] else { return nil }
        for key in [preferenceKeys[1], mirroredKey] {
            if let template = provider[key] as? [String: Any], let engine = ChromiumSearchEngine(templateURLData: template) { return engine }
        }
        return nil
    }
}
