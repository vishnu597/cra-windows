import AppKit
import Foundation

// The Mac's importers for Arc and Dia: where their files are and their preferences. The plan
// types, Arc's sidebar reader and `SidebarStore.apply` are in CraCore (ImportPlan.swift,
// ArcImporter.swift, SidebarStore+Import.swift), which Windows reads too.

private func refDate(_ v: Any?) -> Date {
    if let d = v as? Double { return Date(timeIntervalSinceReferenceDate: d) }
    return Date()
}

// MARK: - Arc

extension ArcImporter {
    /// CRA_ARC_DIR points a test instance at a made-up profile (Tests/Fixtures/Arc).
    static let supportDir = ProcessInfo.processInfo.environment["CRA_ARC_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Arc", isDirectory: true)

    static var isAvailable: Bool { isAvailable(in: supportDir) }

    /// Arc's account cache, where its Boosts are (ArcBoostsImport): beside `supportDir`, not in it. Under CRA_ARC_DIR it
    /// is the fixture's own.
    static var accountCache: URL {
        let root = ProcessInfo.processInfo.environment["CRA_ARC_DIR"] != nil ? supportDir : supportDir.deletingLastPathComponent()
        return root.appendingPathComponent("firestore/Arc/bcny-arc-server/main", isDirectory: true)
    }

    /// Arc's Chromium profiles: Default and "Profile <n>", one per profile a space can be on.
    static var userData: URL { userData(in: supportDir) }

    /// Arc's View ▸ Show Toolbar (topBarURLEnabled, off by default); nil when Arc never stored it.
    static var showsToolbar: Bool? {
        UserDefaults(suiteName: "company.thebrowser.Browser")?.object(forKey: "topBarURLEnabled") as? Bool
    }

    /// Arc's "Show Full URL" on the toolbar address (off by default); nil when Arc never stored it.
    static var showsFullURL: Bool? {
        UserDefaults(suiteName: "company.thebrowser.Browser")?.object(forKey: "toolbarShowFullURLsEnabledPreference") as? Bool
    }

    /// Arc's preferences, from its defaults.
    static var preferences: Preferences {
        Preferences(autoArchive: UserDefaults(suiteName: "company.thebrowser.Browser")?.string(forKey: "autoArchiveTimeThreshold"),
                    showsToolbar: showsToolbar, showsFullURL: showsFullURL, siteProfiles: siteProfileFolders,
                    habits: ArcHabitsImport.values(in: habitPreferences))
    }

    /// Arc's domainToProfilePreferences: site → profile folder ("Default", "Profile 1"), written when a
    /// profile is picked in a Little Arc. Under CRA_ARC_DIR it is the fixture's
    /// company.thebrowser.Browser.plist, so a test never reads this Mac's Arc.
    static var siteProfileFolders: [String: String] {
        let key = "domainToProfilePreferences"
        if ProcessInfo.processInfo.environment["CRA_ARC_DIR"] != nil {
            return NSDictionary(contentsOf: supportDir.appendingPathComponent("company.thebrowser.Browser.plist"))?[key] as? [String: String] ?? [:]
        }
        return UserDefaults(suiteName: "company.thebrowser.Browser")?.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    /// The preferences Arc's switches are read from (ArcHabitsImport.arcKeys, #1726). Under CRA_ARC_DIR they are the
    /// fixture's company.thebrowser.Browser.plist, like siteProfileFolders, so a test never reads this Mac's Arc.
    static var habitPreferences: [String: Any] {
        if ProcessInfo.processInfo.environment["CRA_ARC_DIR"] != nil {
            let plist = NSDictionary(contentsOf: supportDir.appendingPathComponent("company.thebrowser.Browser.plist"))
            return ArcHabitsImport.arcKeys.reduce(into: [:]) { out, key in out[key] = plist?[key] }
        }
        let defaults = UserDefaults(suiteName: "company.thebrowser.Browser")
        return ArcHabitsImport.arcKeys.reduce(into: [:]) { out, key in out[key] = defaults?.object(forKey: key) }
    }

    /// The editor's pad for a space imported from Arc (#1330): the dots Arc's own editor shows, from its file; nil for
    /// a theme with its own pad, or when Arc isn't here or none of its spaces has these colours. Read when Edit Theme
    /// Color… opens, so a launch never reads Arc's file for it.
    static func pad(for theme: SpaceTheme) -> ThemePad? {
        guard theme.key == nil, !theme.solid,
              let data = try? Data(contentsOf: supportDir.appendingPathComponent("StorableSidebar.json")) else { return nil }
        return ArcThemeImport.pad(for: theme, inSidebar: data)
    }

    /// With `favicons` (a User Data folder, for an import), a tab Arc's caches have no icon for takes its
    /// host's from the Favicons databases there. Rebuild from Arc reads only the spaces and skips them.
    static func plan(favicons userData: URL? = nil) throws -> ImportPlan {
        var plan = try plan(supportDir: supportDir, preferences: preferences, symbolExists: symbolExists)
        if let userData {
            ImportFavicons.attach(to: &plan, folder: "cra-arc-favicons", from: ImportSource.Kind.arc.iconStores(dataDir: userData))
            plan.boosts = boosts()
        }
        return plan
    }

    /// Arc's Boosts, from a copy of its account cache: a running Arc holds the folder's lock and replaces files in it.
    private static func boosts() -> [Boost] {
        let files = FileManager.default
        guard files.fileExists(atPath: accountCache.path) else { return [] }
        let copy = files.temporaryDirectory.appendingPathComponent("cra-arc-boosts-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: copy) }
        do { try files.copyItem(at: accountCache, to: copy) } catch {
            CraLog.note("import: Arc's boosts not read: \(error.localizedDescription)")
            return []
        }
        return ArcBoostsImport.boosts(in: copy)
    }

    /// Whether macOS has an SF Symbol of this name, for Arc's `symbol` space icons.
    static func symbolExists(_ name: String) -> Bool { NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil }

    /// The plan from a StorableSidebar.json's contents, a StorableArchiveItems.json's and a
    /// StorableCommandBarAdditionalRanking.json's (favicons and profiles still come from `supportDir`).
    static func plan(sidebar data: Data,
                     archive: Data? = try? Data(contentsOf: supportDir.appendingPathComponent("StorableArchiveItems.json")),
                     ranking: Data? = try? Data(contentsOf: supportDir.appendingPathComponent("StorableCommandBarAdditionalRanking.json"))) throws -> ImportPlan {
        try plan(sidebar: data, archive: archive, ranking: ranking, supportDir: supportDir, preferences: preferences, symbolExists: symbolExists)
    }

    /// Arc caches favicons as 32x32 PNGs named md5(item id): the sidebar's in SidebarItemsFaviconCache,
    /// archived tabs' in ArchiveItemsFaviconCache.
    static func faviconFile(forItemID id: String, in cache: String = "SidebarItemsFaviconCache") -> String? {
        faviconFile(forItemID: id, in: supportDir, cache: cache)
    }
}

// MARK: - Dia

enum DiaImporter {
    /// CRA_DIA_DIR points a test instance at a made-up profile (Tests/Fixtures/Dia).
    static let supportDir = ProcessInfo.processInfo.environment["CRA_DIA_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Dia", isDirectory: true)
    static var userData: URL { supportDir.appendingPathComponent("User Data", isDirectory: true) }

    static var isAvailable: Bool {
        FileManager.default.fileExists(atPath: supportDir.appendingPathComponent("StorableProfileContainers.json").path) || hasEncryptedSidebar
    }

    /// Dia 1.55 and later: the sidebar is in encrypted tabs.db files, read with the Keychain secret.
    static var hasEncryptedSidebar: Bool { hasEncryptedSidebar(userData: userData) }
    static func hasEncryptedSidebar(userData: URL) -> Bool { !DiaSidebar.databases(userData: userData).isEmpty }

    /// With the "Dia Safe Storage" secret the spaces come from Dia's sidebar database; without
    /// it (or from an older Dia) from the files Dia kept before 1.55, which no longer follow
    /// the sidebar: the open tabs as of then and the bookmarks bar. A secret that opens no
    /// sidebar database throws rather than fall back to those stale files. The sidebar database and
    /// favicons come from `userData`, the older files and the archive from `dir`.
    static func plan(secret: String? = nil, supportDir dir: URL = DiaImporter.supportDir, userData: URL = DiaImporter.userData) throws -> ImportPlan {
        guard isAvailable else { throw ImportError.notFound("Dia") }
        var plan = ImportPlan(source: "Dia")
        if let secret, hasEncryptedSidebar(userData: userData) {
            plan.spaces = DiaSidebar.spaces(userData: userData, rootKey: ChromiumCrypto.key(fromSecret: secret))
            if plan.spaces.isEmpty { throw ImportError.unreadableSpacesAndTabs("Dia") }
        } else {
            addLegacySidebar(to: &plan, supportDir: dir, userData: userData)
        }
        addArchive(to: &plan, supportDir: dir)
        ImportFavicons.attach(to: &plan, folder: "cra-dia-favicons", from: ImportSource.Kind.dia.iconStores(dataDir: userData))
        return plan
    }

    private static func addLegacySidebar(to plan: inout ImportPlan, supportDir: URL, userData: URL) {
        // Open tabs and the favorites container.
        if let data = try? Data(contentsOf: supportDir.appendingPathComponent("StorableProfileContainers.json")),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let containers = root["containers"] as? [[String: Any]] {
            var openTabs: [ImportedItem] = [], openSkipped: [ImportSkip] = []
            for c in containers {
                let idInfo = c["id"] as? [String: Any]
                let kind = idInfo?["container"] as? [String: Any]
                let isFavorites = kind?["favorites"] != nil
                for tab in c["tabs"] as? [[String: Any]] ?? [] {
                    guard let contents = tab["contents"] as? [[String: Any]] else { continue }
                    for content in contents {
                        guard let variant = content["variant"] as? [String: Any], let web = variant["webContent"] as? [String: Any],
                              let w = web["_0"] as? [String: Any], let url = w["url"] as? String else { continue }
                        guard ImportedAddress.keeps(url) else {
                            let skip = ImportSkip.leftOut(url, title: w["title"] as? String ?? "", kind: isFavorites ? .favorites : .tabs)
                            if isFavorites { plan.skipped += [skip].compactMap { $0 } } else { openSkipped += [skip].compactMap { $0 } }
                            continue
                        }
                        let item = ImportedItem(pageTitle: w["title"] as? String ?? "", url: url, createdAt: refDate(tab["creationDate"]))
                        if isFavorites { plan.favorites.append(item) } else { openTabs.append(item) }
                    }
                }
            }
            if !openTabs.isEmpty { plan.spaces.append(ImportedSpace(title: "Dia", emoji: "🌀", theme: nil, today: openTabs, skipped: openSkipped)) }
            else { plan.skipped += openSkipped }
        }

        // Bookmarks: Dia keeps imported Arc spaces as folders on the bookmarks bar.
        let profiles = (try? FileManager.default.contentsOfDirectory(atPath: userData.path)) ?? []
        for prof in profiles where prof == "Default" || prof.hasPrefix("Profile ") {
            let bm = supportDir.appendingPathComponent("User Data/\(prof)/Bookmarks")
            guard let data = try? Data(contentsOf: bm), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let roots = root["roots"] as? [String: Any], let bar = roots["bookmark_bar"] as? [String: Any] else { continue }
            // The tile a bookmark left out is listed on: favorites for the bar's own and its Favorites folder's.
            var kind = ImportKind.tabs, refused: [ImportSkip] = []
            func convert(_ node: [String: Any]) -> ImportedItem? {
                let name = node["name"] as? String ?? ""
                if node["type"] as? String == "url", let u = node["url"] as? String, ImportedAddress.keeps(u) {
                    return ImportedItem(customTitle: name.isEmpty ? nil : name, pageTitle: name, url: u)
                }
                if node["type"] as? String == "url" { ImportSkip.leftOut(node["url"] as? String, title: name, kind: kind).map { refused.append($0) } }
                if node["type"] as? String == "folder" {
                    let kids = (node["children"] as? [[String: Any]] ?? []).compactMap(convert)
                    return ImportedItem(customTitle: name, pageTitle: name, url: nil, isFolder: true, children: kids)
                }
                return nil
            }
            // A row goes with the space its bookmark's folder becomes, else with the plan.
            func file(_ skips: [ImportSkip], in space: String?) {
                if let i = space.flatMap({ t in plan.spaces.firstIndex { $0.title == t } }) { plan.spaces[i].skipped += skips } else { plan.skipped += skips }
            }
            for child in bar["children"] as? [[String: Any]] ?? [] {
                kind = child["type"] as? String == "url" || (child["name"] as? String)?.lowercased() == "favorites" ? .favorites : .tabs
                refused = []
                guard let item = convert(child) else { file(refused, in: nil); continue }
                if item.isFolder {
                    if item.pageTitle.lowercased() == "favorites" { plan.favorites.append(contentsOf: item.children.filter { !$0.isFolder }) }
                    else if !item.children.isEmpty {
                        if let i = plan.spaces.firstIndex(where: { $0.title == item.pageTitle }) { plan.spaces[i].pinned.append(contentsOf: item.children) }
                        else { plan.spaces.append(ImportedSpace(title: item.pageTitle, emoji: "📁", theme: nil, pinned: item.children)) }
                    }
                    file(refused, in: kind == .favorites || item.children.isEmpty ? nil : item.pageTitle)
                } else {
                    plan.favorites.append(item)
                    file(refused, in: nil)
                }
            }
            kind = .tabs
            refused = []
            if let other = roots["other"] as? [String: Any], let kids = (other["children"] as? [[String: Any]])?.compactMap(convert), !kids.isEmpty {
                plan.spaces.append(ImportedSpace(title: L10n.tr("Other Bookmarks"), emoji: "🔖", theme: nil, pinned: kids))
                file(refused, in: L10n.tr("Other Bookmarks"))
            } else {
                file(refused, in: nil)
            }
        }
    }

    private static func addArchive(to plan: inout ImportPlan, supportDir: URL) {
        // Auto-archive store (best effort; shape varies between Dia versions).
        if let data = try? Data(contentsOf: supportDir.appendingPathComponent("StorableAutoArchive.json")),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let containers = root["containers"] as? [[String: Any]] {
            for c in containers {
                for t in c["archivedTabs"] as? [[String: Any]] ?? [] {
                    if let (url, title) = firstURL(in: t) {
                        plan.archive.append(ImportedArchiveEntry(customTitle: nil, pageTitle: title, url: url,
                                                                 archivedAt: refDate(t["archivedAt"] ?? t["archiveDate"] ?? t["date"]), reason: .auto, spaceTitle: "Dia"))
                    } else if let (url, title) = anyURL(in: t), let skip = ImportSkip.notAWebPage(url, title: title, kind: .archive) {
                        plan.archiveSkipped.append(skip)
                    }
                }
            }
        }
    }

    private static func firstURL(in obj: Any) -> (String, String)? {
        if let d = obj as? [String: Any] {
            if let u = d["url"] as? String, u.hasPrefix("http") { return (u, d["title"] as? String ?? "") }
            for v in d.values { if let r = firstURL(in: v) { return r } }
        } else if let a = obj as? [Any] {
            for v in a { if let r = firstURL(in: v) { return r } }
        }
        return nil
    }

    /// The first address of any scheme, for an archived tab `firstURL` finds none in.
    private static func anyURL(in obj: Any) -> (String, String)? {
        if let d = obj as? [String: Any] {
            if let u = d["url"] as? String { return (u, d["title"] as? String ?? "") }
            return d.values.lazy.compactMap(anyURL).first
        }
        return (obj as? [Any])?.lazy.compactMap(anyURL).first
    }
}

// MARK: - Applying

extension SidebarStore {
    /// Add a plan to the sidebar, its favicons copied into Cra's favicon cache.
    @discardableResult
    func apply(_ plan: ImportPlan, includeArchive: Bool, includeSettings: Bool, replacing: [UUID] = []) -> ImportResult {
        apply(plan, includeArchive: includeArchive, includeSettings: includeSettings, replacing: replacing, favicons: AppPaths.favicons)
    }

    /// After an import (#809): what was typed in the source browser's profiles (Chromium History's typed
    /// counts, Firefox's and Zen's typed visits, #1341) goes into history.json on the Cra profiles their
    /// spaces landed on, so ⌘T completes a site's name as it did there; the pages visited there last go with them,
    /// without a typed count, so ⌘T's history rows know them as the other browser's did (ImportedVisitHistory, #1761).
    /// The Histories are read off the main thread; `done` hears how many entries changed.
    func importTypedHistory(userData: URL, sources: [ImportHistorySource], kind: ImportSource.Kind = .chromium,
                            done: (@MainActor (Int) -> Void)? = nil) {
        // A folder name read from the other browser's files is only ever one folder under `userData`.
        let sources = sources.filter { ChromiumImporter.isSafeProfileFolder($0.folder) }
        guard !sources.isEmpty else { done?(0); return }
        Self.wholeHistory.copying += 1
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let rows = sources.map { (source: $0, rows: kind.history(dataDir: userData, folder: $0.folder)) }
            defer {
                // Then the whole history, for the profiles' Chromium history (#1726): after `done`, so nothing about the
                // import waits for it, a file per source profile that the engine takes in on its history thread.
                let folder = AppPaths.file(WholeHistoryImport.folder)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var copied = 0
                for source in sources {
                    let job = WholeHistoryImport.Job(profile: source.profile)
                    if kind.copyWholeHistory(dataDir: userData, folder: source.folder, to: folder.appendingPathComponent(job.fileName)) { copied += 1 }
                }
                // A history the browser keeps of its own (Yab's, #2108) goes to the first space's profile.
                if let first = sources.first {
                    let job = WholeHistoryImport.Job(profile: first.profile)
                    if kind.copyOwnHistory(dataDir: userData, to: folder.appendingPathComponent(job.fileName)) { copied += 1 }
                }
                // Done copying before the engine is handed a file, in the same block: a launch's clean-up between the two
                // took the next half-written copy for one still being written and left it.
                DispatchQueue.main.async { [weak self] in
                    Self.wholeHistory.copying -= 1
                    if copied > 0 { self?.takeWholeHistory() }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // Merged into Cra's own history, so that is read first.
                self.waitForSecondaryLoad()
                var changed = 0, visited = 0
                for (source, rows) in rows {
                    let entries = ImportedTypedHistory.merging(rows.typed, into: self.history, profile: source.profile)
                    self.adoptHistory(entries)
                    changed += entries.count
                    // After the typed ones, so a page both typed and visited keeps its typed count.
                    let pages = ImportedVisitHistory.merging(rows.visited, into: self.history, profile: source.profile)
                    self.adoptHistory(pages)
                    visited += pages.count
                }
                if changed > 0 { CraLog.note("import: \(changed) typed addresses into history") }
                if visited > 0 { CraLog.note("import: \(visited) visited pages into history") }
                changed += visited
                done?(changed)
            }
        }
    }

    /// Hands the next whole-history file of the data folder to the engine (WholeHistoryImport, #1726), and the one after
    /// once it's in, one at a time; a file stays until the engine has every row, so one left by a quit goes in at the
    /// next launch (`atLaunch` also clears copies a quit cut short before it). Files for a profile that's gone are removed.
    func takeWholeHistory(atLaunch: Bool = false) {
        let handoff = Self.wholeHistory
        guard !handoff.taking, let engine = handoff.engine else { return }
        let fm = FileManager.default
        let folder = AppPaths.file(WholeHistoryImport.folder)
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        // An import begun at once (the first launch's) may still be writing its copy: a half-written one is a quit's only
        // while nothing is copying.
        if atLaunch && handoff.copying == 0 {
            for name in names where name.hasSuffix(".part") { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
        }
        let jobs = WholeHistoryImport.jobs(fileNames: names, knownProfiles: Set(profiles.map(\.id)))
        for name in jobs.drop { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
        guard let job = jobs.run.first else { return }
        handoff.taking = true
        let file = folder.appendingPathComponent(job.fileName)
        engine(file, WholeHistoryImport.engineQuery, profilePath(profile: job.profile)) { [weak self] added in
            guard let self else { return }
            handoff.taking = false
            guard WholeHistoryImport.finished(engineAnswer: added) else {
                CraLog.note("import: the whole history goes into the profile's Chromium history at the next launch")
                return
            }
            try? fm.removeItem(at: file)
            CraLog.note(added >= 0 ? "import: \(added) pages into the profile's Chromium history" : "import: a whole history the engine couldn't read")
            self.takeWholeHistory()
        }
    }

    /// What hands whole-history files to the engine, held here and not in the store's @Observable body.
    static let wholeHistory = WholeHistoryHandoff()

}

/// The engine's side of WholeHistoryImport (#1726), for SidebarStore.takeWholeHistory.
@MainActor
final class WholeHistoryHandoff {
    /// Imports a whole-history file into a profile's Chromium history (CraEngineRuntime.importHistory): the file, the
    /// query to read it with, the profile's path, and what the engine answers. Set by the app; the store tests stand in.
    var engine: ((_ file: URL, _ query: String, _ profilePath: String?, _ done: @escaping @MainActor (Int) -> Void) -> Void)?
    /// A file is with the engine.
    var taking = false
    /// Imports still writing their copies.
    var copying = 0
}
