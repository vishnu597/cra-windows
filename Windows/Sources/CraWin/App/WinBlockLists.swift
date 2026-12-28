import CraCEFWin
import CraCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Settings ▸ Privacy ▸ Block lists (#507): CraCore's BlocklistStore with Windows' pieces, as
/// BlockLists is on the Mac. Copies are kept in %LOCALAPPDATA%\Cra\Blocklists, lists come over
/// FoundationNetworking, and the engine gets Cra's own list (blocklist\domains.txt beside Cra.exe)
/// with every added list's domains in one go (cra_cef_set_blocked_domains).
@MainActor
enum WinBlockLists {
    static let shared = BlocklistStore(environment: .init(
        folder: WinPaths.supportDir.appendingPathComponent("Blocklists", isDirectory: true),
        bundled: {
            let exe = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            return try? String(contentsOf: exe.appendingPathComponent("blocklist").appendingPathComponent("domains.txt"), encoding: .utf8)
        },
        download: { url in await WinBlockLists.download(url) },
        publish: { domains in cra_cef_set_blocked_domains(domains.joined(separator: "\n")) },
        log: { print("Cra: \($0)") },
        source: { name in
            let exe = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            return try? String(contentsOf: exe.appendingPathComponent("blocklist").appendingPathComponent(name + ".txt"), encoding: .utf8)
        },
        pageRules: { sources, lists, personal in
            let rules = WinFilterPages(sources: sources, lists: lists, personal: personal)
            Task { @MainActor in
                WinBlockLists.pages = rules
                WinYouTubeRules.install()
            }
        }))

    private(set) static var pages: WinFilterPages?
    private(set) static var paused = Set<String>()
    private(set) static var enabled = false

    static func apply(enabled: Bool, paused: Set<String>) {
        self.enabled = enabled
        if self.paused != paused {
            self.paused = paused
            cra_cef_set_paused_hosts(paused.sorted().joined(separator: "\n"))
        }
        cra_cef_set_content_blocking(enabled ? 1 : 0)
    }

    static func apply(to page: WebPage, url: String) {
        guard enabled, let pages, let host = AppSettings.filterHost(url), !paused.contains(host) else { return }
        let css = pages.hiding.css(host: host)
        let selectors = pages.procedural.selectors(for: host)
        guard !css.isEmpty || !selectors.isEmpty else { return }
        let scripts = StandardYouTubePageScripts(css: css.isEmpty ? [:] : [host: css],
                                                procedural: selectors.isEmpty ? [:] : [host: selectors])
        page.executeJavaScript(scripts.commitScript(procedural: WinYouTubeRules.procedural))
    }

    /// No cookies, and no cache: a list is fetched fresh each time it's due.
    nonisolated private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    nonisolated static func download(_ url: URL) async -> Result<Data, BlockListError> {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("text/plain, */*", forHTTPHeaderField: "Accept")
        return await withCheckedContinuation { (done: CheckedContinuation<Result<Data, BlockListError>, Never>) in
            session.dataTask(with: request) { data, response, error in
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    done.resume(returning: .failure(.status(http.statusCode)))
                } else if let data, error == nil {
                    done.resume(returning: .success(data))
                } else {
                    done.resume(returning: .failure(.network))
                }
            }.resume()
        }
    }
}

/// Prepared away from the UI thread. Only the bundled runner ever executes code. A list
/// supplies selectors and the arguments of scriptlets recognized by CraCore.
struct WinFilterPages: Sendable {
    let hiding: DesktopHidingRules
    let procedural: ProceduralTable
    let table: String
    let popups: PopupFilters
    let coversYouTube: Bool

    init(sources: [String], lists: [CachedBlocklist], personal: CachedBlocklist) {
        let subscriptions = lists.map(\.url)
        coversYouTube = StandardYouTubeRules.sources.allSatisfy(subscriptions.contains)
        let all = lists + [personal]
        hiding = DesktopHidingRules(lines: DesktopHidingRules.adRegions(builtInSources: sources) + all.flatMap(\.hidingRules))
        popups = PopupFilters(lines: all.flatMap(\.networkRules))
        var scripts = ScriptletTable()
        var selectors = ProceduralTable()
        for list in lists {
            let trusted = Scriptlets.isTrusted(source: list.url)
            scripts.add(lines: list.hidingRules, trusted: trusted)
            selectors.add(lines: list.hidingRules, trusted: trusted)
        }
        scripts.add(lines: personal.hidingRules, trusted: true)
        selectors.add(lines: personal.hidingRules, trusted: true)
        table = scripts.json(paused: [])
        procedural = selectors
    }
}
