import CraCore
import Foundation

/// Standard stops the ad tabs a click opens (StandardPopupRules, the Mac's BlockLists): while ad and tracker blocking
/// is on, Cra fetches EasyList, a day apart at most, and keeps only its `$popup` rules (popup-rules.txt in the data
/// folder's Blocklists). WebPage asks them before a page's new tab, Peek or Little Window opens.
@MainActor
enum WinPopupRules {
    private static var filters = PopupFilters()
    private static var ads = false
    private static var read = false
    private static var updating = false
    private static var check: ScheduledWork?

    private static var folder: URL { WinPaths.supportDir.appendingPathComponent("Blocklists", isDirectory: true) }
    private static var keptFile: URL { folder.appendingPathComponent("popup-rules.txt") }

    /// A look every six hours for a copy a day old.
    static func start(clock: WinScheduler) {
        check = clock.every(6 * 3600) { update() }
    }

    /// The switch the rules follow (Settings ▸ Privacy's ad blocking).
    static func apply(ads: Bool) {
        self.ads = ads
        update()
    }

    /// Whether the page at `opener` may not open a tab at `url`.
    static func stops(url: String, opener: String) -> Bool {
        guard WinBlockLists.enabled, let host = AppSettings.filterHost(opener), !WinBlockLists.paused.contains(host) else { return false }
        let added = WinBlockLists.pages.map { WindowsPopupRules.stops(url: url, opener: opener, filters: $0.popups) } ?? false
        guard added || (ads && WindowsPopupRules.stops(url: url, opener: opener, filters: filters)) else { return false }
        print("Cra: pop-up to \(URL(string: url)?.host ?? "?") stopped by a $popup rule")
        return true
    }

    /// Reads the kept copy the first time, then fetches EasyList when that copy is due (never while blocking is off).
    private static func update() {
        guard ads, !updating else { return }
        updating = true
        let folder = folder, keptFile = keptFile, firstRead = !read
        Task { @MainActor in
            defer { updating = false }
            if firstRead {
                let kept = await Task.detached(priority: .utility) {
                    (try? String(contentsOf: keptFile, encoding: .utf8)).map(WindowsPopupRules.filters(kept:))
                }.value
                read = true
                if let kept { filters = kept }
            }
            let fetched = (try? FileManager.default.attributesOfItem(atPath: keptFile.path)[.modificationDate]) as? Date
            guard ads, fetched.map({ CustomBlocklist.isDue(fetched: $0, now: Date(), atLaunch: true) }) ?? true,
                  let address = StandardPopupRules.sources.first, let url = URL(string: address),
                  case .success(let data) = await WinBlockLists.download(url) else { return }
            let fresh = await Task.detached(priority: .utility) { () -> (filters: PopupFilters, count: Int)? in
                guard case .success(let text) = BlocklistStore.text(from: data),
                      let rules = WindowsPopupRules.rules(inList: text, address: address) else { return nil }
                let kept = rules.joined(separator: "\n") + "\n"
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? Data(kept.utf8).write(to: keptFile, options: .atomic)
                return (WindowsPopupRules.filters(kept: kept), rules.count)
            }.value
            guard let fresh else { return print("Cra: pop-up rules: nothing usable in the fetched list") }
            filters = fresh.filters
            print("Cra: pop-up rules: \(fresh.count) from \(BlocklistStore.logName(address))")
        }
    }
}
