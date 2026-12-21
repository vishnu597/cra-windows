import CraCore
import Foundation
import Testing

struct ProfileSearchEngineTests {
    private let duck = ChromiumSearchEngine(id: 7, name: "DuckDuckGo", keyword: "duckduckgo.com", url: "https://duckduckgo.com/?q={searchTerms}",
                                            prepopulateID: 92)

    /// A profile's card moves Cra's own engine setting only for Default, so a pick on another profile can't reach a
    /// profile that has no engine of its own yet (#1057).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1057"))
    func onlyDefaultsPickMovesTheAppSetting() {
        #expect(ProfileSearchEngine.appSettingFollows(profile: nil))
        #expect(!ProfileSearchEngine.appSettingFollows(profile: UUID()))
    }

    /// A profile that hasn't loaded shows the engine it had when it last ran: a pick Chromium hasn't taken yet, else
    /// its mirror of the default; nothing when the file holds neither (#1057).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1057"))
    func aProfileThatHasntLoadedReadsItsFile() throws {
        let picked = try JSONSerialization.data(withJSONObject: ["default_search_provider_data": ["template_url_data": duck.templateURLData]])
        #expect(ProfileSearchEngine.engine(inPreferencesFile: picked)?.keyword == "duckduckgo.com")
        #expect(ProfileSearchEngine.engine(inPreferencesFile: Data(#"{"profile":{}}"#.utf8)) == nil)
        #expect(ProfileSearchEngine.engine(inPreferencesFile: Data("not json".utf8)) == nil)
    }

    /// Once Chromium has taken a pick it keeps only its mirror of the default: a profile that ran before reads that
    /// back (#1057).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1057"))
    func aProfileThatRanBeforeReadsItsMirroredDefault() throws {
        let bing = ChromiumSearchEngine(name: "Bing", keyword: "bing.com", url: "https://www.bing.com/search?q={searchTerms}", prepopulateID: 3)
        let ran = try JSONSerialization.data(withJSONObject: ["default_search_provider": ["guid": "x"],
                                                              "default_search_provider_data": ["mirrored_template_url_data": bing.templateURLData]])
        #expect(ProfileSearchEngine.engine(inPreferencesFile: ran)?.keyword == "bing.com")
        var both = ["mirrored_template_url_data": bing.templateURLData]
        both["template_url_data"] = duck.templateURLData
        let waiting = try JSONSerialization.data(withJSONObject: ["default_search_provider_data": both])
        #expect(ProfileSearchEngine.engine(inPreferencesFile: waiting)?.keyword == "duckduckgo.com", "a pick not taken yet comes first")
    }

    private func json(_ engine: ChromiumSearchEngine) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: engine.templateURLData), as: UTF8.self)
    }

    /// Windows: what a profile searches with, from its live prefs or, before it has loaded, its file (#1057).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1057"))
    func aProfilesDefaultComesFromItsOwnPrefs() throws {
        let bing = ChromiumSearchEngine(.bing), google = ChromiumSearchEngine(.google)
        func resolve(waiting: ChromiumSearchEngine? = nil, pick: String?, current: String? = nil, guid: String? = nil, file: Data? = nil,
                     legacy: SearchEngine = .google, adopted: Bool = false) -> ProfileSearchEngine.Default {
            ProfileSearchEngine.resolve(waiting: waiting, pick: pick, current: current, guid: guid, file: file, legacy: legacy, adopted: adopted)
        }
        #expect(resolve(waiting: duck, pick: try json(bing)) == .engine(duck), "a pick waiting for the profile comes first")
        #expect(resolve(pick: try json(bing), current: try json(google)) == .engine(bing))
        #expect(resolve(pick: "{}", current: try json(duck)) == .engine(duck), "taken: Chromium's copy of the default")
        // Not loaded: its file, else Cra's setting, and nothing is given to Chromium.
        let file = try JSONSerialization.data(withJSONObject: ["default_search_provider_data": ["mirrored_template_url_data": duck.templateURLData]])
        #expect(resolve(pick: nil, file: file, legacy: .bing) == .engine(duck))
        #expect(resolve(pick: nil, legacy: .bing) == .engine(bing))
    }

    /// Cra's older setting goes to a profile that never picked, once; one with a pick of its own keeps it (#1057).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1057"))
    func theAppSettingReachesOnlyAProfileThatNeverPicked() throws {
        let google = try json(ChromiumSearchEngine(.google))
        func resolve(guid: String?, legacy: SearchEngine, adopted: Bool = false) -> ProfileSearchEngine.Default {
            ProfileSearchEngine.resolve(waiting: nil, pick: "{}", current: google, guid: guid, file: nil, legacy: legacy, adopted: adopted)
        }
        #expect(resolve(guid: "\"\"", legacy: .duckduckgo) == .adoptsAppSetting)
        #expect(resolve(guid: nil, legacy: .duckduckgo) == .adoptsAppSetting)
        #expect(resolve(guid: "\"485bf7d3\"", legacy: .duckduckgo) == .engine(ChromiumSearchEngine(.google)))
        #expect(resolve(guid: "\"\"", legacy: .duckduckgo, adopted: true) != .adoptsAppSetting, "once a run")
        #expect(resolve(guid: "\"\"", legacy: .google) != .adoptsAppSetting, "Google is Chromium's default already")
    }

    @Test func aPickIsTheProfilesOwnRowWhereItHasOne() {
        let row = ChromiumSearchEngine(id: 4, name: "Bing", keyword: "bing", url: "https://www.bing.com/search?q={searchTerms}", prepopulateID: 3, syncGUID: "g")
        #expect(ProfileSearchEngine.own(ChromiumSearchEngine(.bing), among: [duck, row]) == row)
        #expect(ProfileSearchEngine.own(ChromiumSearchEngine(.kagi), among: [duck, row]) == ChromiumSearchEngine(.kagi))
    }
}
