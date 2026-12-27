import Foundation

extension SidebarStore {
    public struct ImportResult {
        public var spaces = 0
        public var tabs = 0
        public var folders = 0
        public var archived = 0
        public var spaceIDs: [UUID] = []
        /// The Cra profile each source profile of an imported space landed in.
        public var profiles = ImportProfileMap()
        /// The source profile folders and destinations of typed history (#809).
        public var historySources: [ImportHistorySource] = []
        /// How much of the plan is in Cra, and what was left out, a tile each.
        public var report = ImportReports(tabs: 0, favorites: [], archive: 0, skipped: [])
        /// How many of Cra's switches took Arc's value (#1726); none when they already had it.
        public var habits = 0

        public init() {}
    }

    /// Apply the histories read in the background with the same merge and immediate-save policy
    /// on every platform: each batch's typed addresses (#809), then the pages visited there
    /// (`ImportedVisitHistory`, #1761), as the Mac's `importTypedHistory` does, so a page both typed
    /// and visited keeps its typed count. A second import changes nothing and never lowers Cra's own
    /// counts. How many entries changed, typed and visited together.
    @discardableResult
    public func adoptTypedHistory(_ batches: [ImportedTypedHistory.Batch]) -> Int {
        waitForSecondaryLoad()
        var changed = 0, visited = 0
        for batch in batches {
            let entries = ImportedTypedHistory.merging(batch.rows, into: history, profile: batch.source.profile)
            adoptHistory(entries)
            changed += entries.count
            let pages = ImportedVisitHistory.merging(batch.visited, into: history, profile: batch.source.profile)
            adoptHistory(pages)
            visited += pages.count
        }
        if changed > 0 { CoreLog.note("import: \(changed) typed addresses into history") }
        if visited > 0 { CoreLog.note("import: \(visited) visited pages into history") }
        return changed + visited
    }

    /// Add a plan to the sidebar. Like Dia, every imported space is a new one (importing
    /// twice gives two of each), so people pick what to keep; a taken title gets a number
    /// ("JYSK 2"). Favorites on the current space skip URLs it already has. `replacing`
    /// spaces (a fresh install's empty one) are deleted afterwards and don't take titles.
    /// Favicons the source browser cached are copied into `favicons` (Cra's favicon folder).
    @discardableResult
    public func apply(_ plan: ImportPlan, includeArchive: Bool, includeSettings: Bool, replacing: [UUID] = [],
                      favicons: URL?) -> ImportResult {
        waitForSecondaryLoad()
        var result = ImportResult()
        // A tab or favorite Cra already has (an earlier import, the same address twice here) counts as copied.
        result.report = plan.report(includeArchive: includeArchive)

        // A pinned tab that has navigated still counts as present via its home URL.
        func existingURLs(under container: UUID) -> Set<String> {
            Set(tabs(under: container).flatMap { [$0.tab?.url, $0.tab?.savedURL].compactMap { $0 } })
        }

        // Each host's favicon first, for every item (also ones skipped as duplicates): what
        // suggestions and a tab imported with no icon show.
        func copyFavicon(_ src: String?, url: String?) {
            guard let favicons, let src, let key = url.flatMap(FaviconKey.key(for:)) else { return }
            let dst = favicons.appendingPathComponent(FaviconKey.fileName(key))
            if !FileManager.default.fileExists(atPath: dst.path) {
                try? FileManager.default.copyItem(atPath: src, toPath: dst.path)
            }
        }
        func copyFavicons(_ items: [ImportedItem]) {
            for it in items {
                if it.isFolder { copyFavicons(it.children) } else { copyFavicon(it.faviconPath, url: it.url) }
            }
        }
        copyFavicons(plan.favorites)
        for sp in plan.spaces { copyFavicons(sp.favorites); copyFavicons(sp.pinned); copyFavicons(sp.today) }
        if includeArchive { for e in plan.archive { copyFavicon(e.faviconPath, url: e.url) } }

        // The icon the other browser had for this very tab, under the tab's own key (FaviconKey, #211).
        // Arc keeps one per sidebar item, so a Google Doc and a Sheet come with different ones; under
        // the host alone they all showed one icon, and that of whichever page there loaded last (#673).
        func ownIconKey(_ src: String?, url: String?, tabID: UUID) -> String? {
            guard let favicons, let src, let site = url.flatMap(FaviconKey.key(for:)) else { return nil }
            let key = FaviconKey.key(site: site, tabID: tabID)
            let dst = favicons.appendingPathComponent(FaviconKey.fileName(key))
            return (try? FileManager.default.copyItem(atPath: src, toPath: dst.path)) != nil ? key : nil
        }

        func insert(_ items: [ImportedItem], into parent: UUID, skip: Set<String>, pinned: Bool) {
            var skip = skip
            for it in items {
                if let live = it.liveFolder {
                    insertLiveFolder(it, live, into: parent, pinned: pinned)
                } else if let layout = it.split {
                    // Arc's split (#979): its panes as tabs, then one split of them in their place. Panes
                    // already here (an earlier import) stay where they are.
                    var ids: [UUID: Int] = [:]
                    for (i, pane) in it.children.enumerated() {
                        guard let url = pane.url, !skip.contains(url) else { continue }
                        skip.insert(url)
                        ids[insertTab(pane, into: parent, pinned: pinned)] = i
                    }
                    let order = ids.sorted { $0.value < $1.value }.map(\.key)
                    guard order.count > 1, let split = createSplit(with: order, inPlace: true) else { continue }
                    if it.customTitle != nil { rename(split.id, to: it.customTitle) }
                    if var item = self.items[split.id], var data = item.split {
                        data.orientation = layout.orientation
                        data.widthFactors = Dictionary(uniqueKeysWithValues: ids.compactMap { id, i in
                            layout.widthFactors.indices.contains(i) ? layout.widthFactors[i].map { (id, $0) } : nil
                        })
                        if let f = layout.focusIndex, let id = ids.first(where: { $0.value == f })?.key { data.focusTabID = id }
                        item.data = .split(data)
                        self.items[split.id] = item
                    }
                } else if it.isFolder {
                    let name = it.customTitle ?? it.pageTitle
                    // Re-importing must not duplicate folders: reuse one with the same name.
                    let folder: SidebarItem
                    if let existing = children(of: parent).first(where: { $0.isFolder && ($0.title ?? "") == name }) {
                        folder = existing
                    } else {
                        folder = createFolder(named: name, in: parent, open: false)
                        result.folders += 1
                    }
                    if let pick = it.folderIconPick, self.items[folder.id]?.folderIconPick == nil {
                        self.items[folder.id]?.folderIconPick = pick
                    }
                    insert(it.children, into: folder.id, skip: existingURLs(under: folder.id), pinned: pinned)
                } else if let url = it.url, !skip.contains(url) {
                    skip.insert(url)
                    insertTab(it, into: parent, pinned: pinned)
                }
            }
        }

        @discardableResult
        func insertTab(_ it: ImportedItem, into parent: UUID, pinned: Bool) -> UUID {
            var tab = SidebarItem.tab(it.url ?? "", title: it.pageTitle, parent: parent)
            tab.title = it.customTitle
            tab.createdAt = it.createdAt
            // An open tab was alive in the other browser: auto-archive counts from the import,
            // not from when the tab was made (Dia keeps tabs for weeks with auto-clean off).
            if var t = tab.tab {
                t.timeLastActiveAt = pinned ? it.createdAt : clock.now
                if self.items[parent]?.isLiveFolder == true { t.liveItemURL = it.liveItemURL }
                if let key = ownIconKey(it.faviconPath, url: it.url, tabID: tab.id) { t.faviconKey = key }
                tab.data = .tab(t)
            }
            insertItem(tab, into: parent, at: nil)
            result.tabs += 1
            return tab.id
        }

        // A space has one GitHub live folder: importing again fills the one it has.
        func insertLiveFolder(_ it: ImportedItem, _ live: LiveFolderData, into parent: UUID, pinned: Bool) {
            guard let sid = self.spaceID(ofItem: parent), !isIncognito(space: sid) else { return }
            let folder: SidebarItem
            if let existing = self.liveFolder(live.source, inSpace: sid) {
                folder = existing
            } else {
                folder = createFolder(named: it.customTitle ?? it.pageTitle, in: parent, open: false)
                self.items[folder.id]?.liveFolder = live
                result.folders += 1
            }
            // A child that stands for no live item stays out, a folder with every tab in it.
            func tabs(_ item: ImportedItem) -> [ImportedItem] { item.isFolder ? item.children.flatMap(tabs) : [item] }
            for tab in it.children.filter({ $0.liveItemURL == nil }).flatMap(tabs) {
                result.report[.tabs].copied -= 1
                if let url = tab.url { result.report[.tabs].skipped.append(ImportSkip(title: tab.customTitle ?? tab.pageTitle, url: url, reason: .notALiveItem)) }
            }
            insert(it.children.filter { $0.liveItemURL != nil }, into: folder.id, skip: existingURLs(under: folder.id), pinned: pinned)
        }

        let current = focusedSpace.favoritesContainerID
        insert(plan.favorites, into: current, skip: existingURLs(under: current), pinned: true)

        // Archive entries and link routes name spaces by title: point them at this import's spaces.
        var imported: [String: UUID] = [:]
        func spaceID(titled title: String) -> UUID? {
            imported[title.lowercased()] ?? orderedSpaces.first { $0.title.caseInsensitiveCompare(title) == .orderedSame }?.id
        }
        func freeTitle(_ title: String) -> String {
            let taken = Set(orderedSpaces.filter { !replacing.contains($0.id) }.map { $0.title.lowercased() })
            guard taken.contains(title.lowercased()) else { return title }
            var n = 2
            while taken.contains("\(title) \(n)".lowercased()) { n += 1 }
            return "\(title) \(n)"
        }

        // A source profile's spaces go on the Cra profile of its name; the rest stay on Default.
        for sp in plan.spaces {
            let space = createSpace(title: freeTitle(sp.title), emoji: sp.emoji, symbol: sp.symbol, theme: sp.theme, focus: false)
            if let source = sp.profile {
                let folder = result.profiles.folders[source.folder] ?? importedProfile(named: source.name).directoryName
                result.profiles.folders[source.folder] = folder
                if let p = profiles.first(where: { $0.directoryName == folder }) { setProfile(p.id, forSpace: space.id) }
            } else {
                result.profiles.folders["Default"] = "Default"
            }
            let history = ImportHistorySource(folder: sp.historySource, profile: self.space(space.id)?.profileID)
            if !result.historySources.contains(history) { result.historySources.append(history) }
            result.spaces += 1
            result.spaceIDs.append(space.id)
            if imported[sp.title.lowercased()] == nil { imported[sp.title.lowercased()] = space.id }
            // With shared favorites (#154) the profile picks which list the space shows.
            let favorites = self.space(space.id)?.favoritesContainerID ?? space.favoritesContainerID
            insert(sp.favorites, into: favorites, skip: existingURLs(under: favorites), pinned: true)
            insert(sp.pinned, into: space.pinnedContainerID, skip: existingURLs(under: space.pinnedContainerID), pinned: true)
            insert(sp.today, into: space.todayContainerID, skip: existingURLs(under: space.todayContainerID), pinned: false)
        }
        for id in replacing { deleteSpace(id) }

        if includeArchive {
            let known = Set(archive.compactMap { $0.item.tab?.url })
            var entries: [ArchivedItem] = []
            for e in plan.archive where !known.contains(e.url) {
                var item = SidebarItem.tab(e.url, title: e.pageTitle, parent: nil)
                item.title = e.customTitle
                if var t = item.tab, let key = ownIconKey(e.faviconPath, url: e.url, tabID: item.id) {
                    t.faviconKey = key
                    item.data = .tab(t)
                }
                let sid = e.spaceTitle.flatMap(spaceID(titled:))
                entries.append(ArchivedItem(archivedAt: e.archivedAt, reason: e.reason, sourceSpaceID: sid, wasPinned: false, item: item))
            }
            appendArchived(contentsOf: entries)
            result.archived += entries.count
        }

        if includeSettings {
            if let a = plan.settings.autoArchive { settings.autoArchive = a }
            if let w = plan.settings.sidebarWidth { prefs.sidebarWidth = SidebarWidth.clamped(w) }
            if let t = plan.settings.showToolbar { settings.showToolbar = t }
            if let f = plan.settings.toolbarShowsFullURL { settings.toolbarShowsFullURL = f }
            // Arc's switches (#1726), on a copy: setting `settings` saves it and runs its hooks, so only when one changed.
            var switches = settings
            result.habits = ArcHabitsImport.apply(plan.settings.habits, to: &switches)
            if result.habits > 0 {
                settings = switches
                CoreLog.note("import: \(result.habits) of Arc's switches")
            }
            // Air Traffic Control, pointed at the spaces of the same name.
            func destination(_ d: ImportedLinkDestination) -> LinkDestination {
                switch d {
                case .mostRecentSpace: return .mostRecentSpace
                case .littleWindow(let title): return .littleWindow(space: title.flatMap(spaceID(titled:)))
                case .space(let title):
                    return spaceID(titled: title).map { .space($0) } ?? .mostRecentSpace
                }
            }
            if let d = plan.settings.defaultLinkDestination { settings.defaultLinkDestination = destination(d) }
            for r in plan.settings.linkRoutes where !settings.linkRoutes.contains(where: { $0.match == r.match && $0.text == r.text }) {
                settings.linkRoutes.append(LinkRoute(match: r.match, text: r.text, destination: destination(r.destination)))
            }
            // Little Arc's profile per site, on the Cra profile its folder became; a folder no imported
            // space is on has no Cra profile, and its sites follow the window used last.
            func profile(folder: String) -> RememberedProfile? {
                if folder == "Default" { return RememberedProfile(id: nil) }
                return result.profiles.folders[folder].flatMap { dir in profiles.first { $0.directoryName == dir } }.map { RememberedProfile(id: $0.id) }
            }
            prefs.siteProfiles.adopt(Dictionary(plan.settings.siteProfiles.compactMap { pick in profile(folder: pick.folder).map { (pick.site, $0) } },
                                                uniquingKeysWith: { a, _ in a }))
        }
        // Arc's ⌘T memory (#1726) joins what Cra's bar learned; importing again adds nothing.
        let picks = adoptCommandBarPicks(plan.commandBarPicks)
        if picks > 0 { CoreLog.note("import: \(picks) command bar picks") }
        touchAfterImport()
        return result
    }

    /// The Cra profile a source profile becomes: one already there of the same name is reused, so
    /// importing again (or rebuilding from Arc) doesn't add "Work" twice.
    private func importedProfile(named name: String) -> BrowserProfile {
        profiles.first { $0.name == name } ?? createProfile(name: name)
    }

    // MARK: Rebuild from Arc (GitHub #131)

    /// Spaces an import from before Cra kept Arc's profiles left on Default, that Arc has on a
    /// profile of their own (matched by name).
    public func arcProfileMoves(_ plan: ImportPlan) -> [ArcProfileRebuild.Move] {
        let cra = orderedSpaces.map { ArcProfileRebuild.CraSpace(id: $0.id, title: $0.title, movable: $0.profileID == nil && !isIncognito(space: $0.id)) }
        let arc = plan.spaces.map { ArcProfileRebuild.ArcSpace(title: $0.title, folder: $0.profile?.folder, name: $0.profile?.name ?? "Default") }
        return ArcProfileRebuild.moves(cra: cra, arc: arc)
    }

    /// Puts each space on the Cra profile its Arc profile becomes; what Arc's profiles map to.
    @discardableResult
    public func applyArcProfileMoves(_ moves: [ArcProfileRebuild.Move]) -> ImportProfileMap {
        var map = ImportProfileMap(folders: ["Default": "Default"])
        for m in moves where spaces[m.spaceID] != nil {
            let profile = map.folders[m.folder].flatMap { f in profiles.first { $0.directoryName == f } } ?? importedProfile(named: m.profileName)
            map.folders[m.folder] = profile.directoryName
            setProfile(profile.id, forSpace: m.spaceID)
        }
        return map
    }
}

extension SidebarStore.ImportResult {
    /// What the import added, for the toast after it: "Imported 2 spaces and 31 tabs from Chrome".
    public func summary(from source: String) -> String {
        func count(_ n: Int, _ one: String) -> String? { n == 0 ? nil : "\(n) \(one)\(n == 1 ? "" : "s")" }
        let parts = [count(spaces, "space"), count(tabs, "tab"), count(folders, "folder"), count(archived, "archived tab")].compactMap { $0 }
        guard let last = parts.last else { return "Nothing new to import from \(source)" }
        let list = parts.count == 1 ? last : parts.dropLast().joined(separator: ", ") + " and " + last
        return "Imported \(list) from \(source)"
    }
}
