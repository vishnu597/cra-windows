import CraCEFWin
import CraCore
import Foundation

/// Standard blocks YouTube's ads (StandardYouTubeRules, the Mac's BlockLists): while ad and tracker blocking is on,
/// Cra fetches uBlock Origin's uBlock filters and Quick fixes, a day apart at most, and runs only their rules for
/// YouTube's own sites. Windows' engine takes page rules as scripts (StandardYouTubePageScripts): the scriptlets go
/// in the script every new page runs before its own (beside TabSleepProbe's), the element and procedural hiding in
/// the one each page runs as it commits (beside Block Cookie Banners' stylesheet). What the last run read is kept
/// (youtube-page-scripts.json), so pages restored at launch get the rules from their first load.
@MainActor
enum WinYouTubeRules {
    private(set) static var scripts = StandardYouTubePageScripts()
    private static var ads = false
    private static var banners = false
    private static var fetching = false
    private static var check: ScheduledWork?

    private static var folder: URL { WinPaths.supportDir.appendingPathComponent("Blocklists", isDirectory: true) }
    private static var keptFile: URL { folder.appendingPathComponent("youtube-page-scripts.json") }

    /// The kept copy of one of the lists.
    private static func copy(_ index: Int) -> URL { folder.appendingPathComponent("youtube-rules-\(index).txt") }

    /// Cra's scriptlets and procedural runner (resources/blocklist, beside Cra.exe).
    private static let scriptlets = bundled("scriptlets")
    static let procedural = bundled("procedural")

    private static func bundled(_ name: String) -> String {
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        return (try? String(contentsOf: exe.appendingPathComponent("blocklist").appendingPathComponent(name + ".js"), encoding: .utf8)) ?? ""
    }

    /// At launch, before any page: the kept rules, and a look every six hours for lists a day old.
    static func start(clock: WinScheduler) {
        if let data = try? Data(contentsOf: keptFile), let kept = try? JSONDecoder().decode(StandardYouTubePageScripts.self, from: data) {
            scripts = kept
        }
        check = clock.every(6 * 3600) { update() }
    }

    /// The switches the page scripts follow (Settings ▸ Privacy's ad blocking and Block Cookie Banners).
    static func apply(ads: Bool, banners: Bool) {
        self.ads = ads
        self.banners = banners
        install()
        update()
    }

    static func install() {
        let pages = WinBlockLists.pages
        let standard = ads && pages?.coversYouTube != true
        let youTubeStart = standard ? scripts.documentStartScript(scriptlets: scriptlets) : ""
        let selected = StandardYouTubePageScripts(scriptletTable: pages?.table ?? "")
        let added = WinBlockLists.enabled ? selected.documentStartScript(scriptlets: scriptlets) : ""
        let paused = (try? JSONEncoder().encode(WinBlockLists.paused.sorted())).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        func onActiveSites(_ code: String) -> String {
            guard !code.isEmpty else { return "" }
            return "(()=>{if(!/^https?:$/.test(location.protocol)||\(paused).includes(location.hostname.toLowerCase()))return;\n" + code + "\n})()"
        }
        let start = onActiveSites(youTubeStart + added)
        cra_cef_set_document_start_script(TabSleepProbe.documentStartScript + (start.isEmpty ? "" : ";\n" + start))
        let commit = [banners ? CookieBanners.pageScript : "", standard ? onActiveSites(scripts.commitScript(procedural: procedural)) : ""]
        cra_cef_set_page_start_script(commit.filter { !$0.isEmpty }.joined(separator: ";\n"))
        print("Cra: YouTube rules: \(ads ? "on" : "off"), scriptlets \(scripts.scriptletTable.utf8.count / 1024) KB, "
            + "hiding on \(scripts.css.count) hosts, procedural on \(scripts.procedural.count)")
    }

    /// Fetches the lists that are due (none while blocking is off), then reads both copies again.
    private static func update() {
        guard ads, WinBlockLists.pages?.coversYouTube != true, !fetching else { return }
        let now = Date()
        let sources = StandardYouTubeRules.sources
        let due = sources.indices.filter { i in
            let fetched = (try? FileManager.default.attributesOfItem(atPath: copy(i).path)[.modificationDate]) as? Date
            return fetched.map { CustomBlocklist.isDue(fetched: $0, now: now, atLaunch: true) } ?? true
        }
        guard !due.isEmpty || scripts.isEmpty else { return }
        fetching = true
        let folder = folder, copies = sources.indices.map(copy), keptFile = keptFile
        Task { @MainActor in
            let read = await Task.detached(priority: .utility) { () -> StandardYouTubePageScripts? in
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for i in due {
                    guard let url = URL(string: sources[i]), case .success(let data) = await WinBlockLists.download(url),
                          !data.isEmpty else { continue }
                    try? data.write(to: copies[i], options: .atomic)
                }
                let lists = sources.indices.compactMap { i -> CachedBlocklist? in
                    guard let text = try? String(contentsOf: copies[i], encoding: .utf8) else { return nil }
                    return DesktopHidingRules.read(text, address: sources[i], fetched: now)
                }
                guard !lists.isEmpty else { return nil }
                let scripts = StandardYouTubePageScripts(lists: lists)
                if let data = try? JSONEncoder().encode(scripts) { try? data.write(to: keptFile, options: .atomic) }
                return scripts
            }.value
            fetching = false
            guard let read, read != scripts else { return }
            scripts = read
            install()
        }
    }
}
