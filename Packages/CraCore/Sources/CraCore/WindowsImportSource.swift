import Foundation

/// A browser Cra on Windows can import from, and where it keeps its data: the Mac's list
/// (`ImportSource` in the app) with Windows' folders. Chromium browsers keep "User Data" under
/// %LOCALAPPDATA% (Opera under %APPDATA%); Arc, a packaged app, keeps its files under
/// %LOCALAPPDATA%\Packages\TheBrowserCompany.Arc_<publisher>\LocalCache\Local\Arc. Dia and Safari
/// don't run on Windows. Firefox and Zen keep profiles.ini under %APPDATA%\Mozilla\Firefox and
/// %APPDATA%\zen, and the app reads their places.sqlite with its own SQLite. Aside, a Chromium browser
/// with no Mac counterpart in the list, is offered on Windows too.
public struct WindowsImportSource: Identifiable, Hashable {
    public enum Kind: Hashable {
        /// Arc's own sidebar files (StorableSidebar.json and friends).
        case arc
        /// Bookmarks and the last session of each Chromium profile.
        case chromium
        /// Firefox's default profile: bookmarks and open tabs (FirefoxImport).
        case firefox
        /// Zen's default profile: its spaces, Essentials and pinned tabs (ZenImport).
        case zen
    }

    /// The Windows folder a source's path starts from.
    public enum Root: Hashable {
        /// %LOCALAPPDATA%.
        case local
        /// %APPDATA%.
        case roaming
    }

    public let id: String
    public let name: String
    public let kind: Kind
    public let root: Root
    /// Folders under `root`: Chromium's "User Data" (Opera's profile folder), Arc's support folder,
    /// or the folder with Firefox's or Zen's profiles.ini.
    public let path: [String]

    public init(id: String, name: String, kind: Kind, root: Root, path: [String]) {
        self.id = id
        self.name = name
        self.kind = kind
        self.root = root
        self.path = path
    }

    /// Where Windows keeps per-user app data.
    public struct Folders: Equatable {
        public var local: URL
        public var roaming: URL

        public init(local: URL, roaming: URL) {
            self.local = local
            self.roaming = roaming
        }

        /// From %LOCALAPPDATA% and %APPDATA%; nil when either is missing.
        public init?(environment: [String: String]) {
            guard let local = environment["LOCALAPPDATA"], !local.isEmpty,
                  let roaming = environment["APPDATA"], !roaming.isEmpty else { return nil }
            self.init(local: URL(fileURLWithPath: local, isDirectory: true), roaming: URL(fileURLWithPath: roaming, isDirectory: true))
        }
    }

    static func chromium(_ id: String, _ name: String, _ root: Root = .local, _ path: String...) -> WindowsImportSource {
        WindowsImportSource(id: id, name: name, kind: .chromium, root: root, path: path)
    }

    /// Arc's package folder, whatever its publisher suffix.
    public static let arcPackagePrefix = "TheBrowserCompany.Arc_"

    public static let arc = WindowsImportSource(id: "arc", name: "Arc", kind: .arc, root: .local, path: ["Packages", arcPackagePrefix, "LocalCache", "Local", "Arc"])

    /// In the Mac's import list order (`ImportSourceList.order`: Arc, Zen, then the biggest browsers,
    /// then the small ones), without the browsers Windows doesn't have.
    public static let all: [WindowsImportSource] = {
        let sources = unordered
        return ImportSourceList.ordered(sources.map(\.id)).compactMap { id in sources.first { $0.id == id } }
    }()

    private static let unordered: [WindowsImportSource] = [
        arc,
        chromium("chrome", "Chrome", .local, "Google", "Chrome", "User Data"),
        chromium("brave", "Brave", .local, "BraveSoftware", "Brave-Browser", "User Data"),
        chromium("edge", "Edge", .local, "Microsoft", "Edge", "User Data"),
        chromium("opera", "Opera", .roaming, "Opera Software", "Opera Stable"),
        chromium("operagx", "Opera GX", .roaming, "Opera Software", "Opera GX Stable"),
        chromium("vivaldi", "Vivaldi", .local, "Vivaldi", "User Data"),
        chromium("chromium", "Chromium", .local, "Chromium", "User Data"),
        chromium("helium", "Helium", .local, "imput", "Helium", "User Data"),
        chromium("aside", "Aside", .local, "Aside", "User Data"),
        WindowsImportSource(id: "firefox", name: "Firefox", kind: .firefox, root: .roaming, path: ["Mozilla", "Firefox"]),
        WindowsImportSource(id: "zen", name: "Zen", kind: .zen, root: .roaming, path: ["zen"]),
    ]

    /// The browsers' names for "Cra didn't find …", in the list's order: "Arc, Chrome, …, Firefox or Zen".
    public static var names: String {
        let all = self.all.map(\.name)
        return all.dropLast().joined(separator: ", ") + " or " + (all.last ?? "")
    }

    /// The source's folder: Chromium's User Data, or Arc's support folder (nil when Arc's package
    /// isn't there).
    public func folder(in folders: Folders) -> URL? {
        var url = root == .local ? folders.local : folders.roaming
        for component in path {
            if kind == .arc && component == Self.arcPackagePrefix {
                let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
                guard let package = names.filter({ $0.hasPrefix(Self.arcPackagePrefix) }).sorted().first else { return nil }
                url = url.appendingPathComponent(package, isDirectory: true)
            } else {
                url = url.appendingPathComponent(component, isDirectory: true)
            }
        }
        return url
    }

    /// Chromium's User Data folder, with Local State (the key passwords and cookies are sealed
    /// with) beside the profiles: Arc's is inside its support folder. Firefox and Zen have none, so
    /// their passwords and extensions don't come.
    public func userData(in folders: Folders) -> URL? {
        switch kind {
        case .arc: return folder(in: folders).map(ArcImporter.userData(in:))
        case .chromium: return folder(in: folders)
        case .firefox, .zen: return nil
        }
    }

    /// The Chromium profiles whose data can come over (Arc's own, for Arc).
    public func profiles(in folders: Folders) -> [ChromiumProfile] {
        guard let dir = userData(in: folders) else { return [] }
        return ChromiumImporter.profiles(userData: dir)
    }

    /// Has data to bring over.
    public func isAvailable(in folders: Folders) -> Bool {
        guard let dir = folder(in: folders) else { return false }
        switch kind {
        case .arc: return ArcImporter.isAvailable(in: dir)
        case .chromium: return !ChromiumImporter.profiles(userData: dir).isEmpty
        case .firefox, .zen: return FirefoxImport.defaultProfile(root: dir) != nil
        }
    }

    /// The line under the browser's name in the import card and onboarding: what comes over, or
    /// a Chromium browser's profiles when it has more than one.
    public func detail(profiles: [String]) -> String {
        switch kind {
        case .arc: return "Spaces, pinned tabs, favorites and archive"
        case .chromium: return profiles.count > 1 ? "\(profiles.count) profiles: " + profiles.joined(separator: ", ") : "Bookmarks and open tabs"
        case .firefox: return "Bookmarks and open tabs"
        case .zen: return "Spaces, Essentials and pinned tabs"
        }
    }

    public static func available(in folders: Folders) -> [WindowsImportSource] {
        all.filter { $0.isAvailable(in: folders) }
    }

    /// What was typed in the browser's address bar, one batch for each history source the import's
    /// spaces landed on (`SidebarStore.ImportResult.historySources`): a Chromium profile's History
    /// typed counts (#809), or Firefox's and Zen's typed visits in their default profile's
    /// places.sqlite whatever the source's folder (#1341, as the Mac's FirefoxImporter.history).
    /// Each batch also holds the pages visited there last (`ImportedVisitHistory`, #1761).
    /// `sqlite` reads a query's rows from a database file another app may hold open.
    public func typedHistory(in folders: Folders, sources: [ImportHistorySource],
                             sqlite: (URL, String) -> [[String: Any]]) -> [ImportedTypedHistory.Batch] {
        guard !sources.isEmpty else { return [] }
        switch kind {
        case .arc, .chromium:
            guard let userData = userData(in: folders) else { return [] }
            return ImportedTypedHistory.read(userData: userData, sources: sources, sqlite: sqlite)
        case .firefox, .zen:
            guard let dir = folder(in: folders), let profile = FirefoxImport.defaultProfile(root: dir) else { return [] }
            let places = profile.appendingPathComponent("places.sqlite")
            let rows = sqlite(places, ImportedTypedHistory.firefoxQuery).compactMap(ImportedTypedHistory.firefoxRow)
            let visited = sqlite(places, ImportedVisitHistory.firefoxQuery).compactMap(ImportedTypedHistory.firefoxRow)
            guard !rows.isEmpty || !visited.isEmpty else { return [] }
            return sources.map { ImportedTypedHistory.Batch(source: $0, rows: rows, visited: visited) }
        }
    }

    /// What importing this browser adds. Arc on Windows keeps no preferences Cra reads.
    /// `sqlite` reads a query's rows from a database file another app may hold open (Firefox's
    /// and Zen's places.sqlite and favicons.sqlite); without it their bookmarks, older Zen's spaces
    /// and their favicons are skipped. Their favicons are written under `iconFolder` for the import
    /// to copy (FirefoxFavicons, shared with the Mac's FirefoxImporter and ZenImporter).
    public func plan(in folders: Folders, sqlite: (URL, String) -> [[String: Any]] = { _, _ in [] },
                     iconFolder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("cra-import-favicons", isDirectory: true)) throws -> ImportPlan {
        guard let dir = folder(in: folders) else { throw ImportError.notFound(name) }
        switch kind {
        case .arc:
            var plan = try ArcImporter.plan(supportDir: dir, preferences: .init())
            // Packaged Arc data and self-contained profile copies keep the cache in different roots.
            // Only inspect the selected package, never the account cache of another installation.
            for root in [dir, dir.deletingLastPathComponent()] {
                let cache = ArcBoostsImport.accountCache(in: root)
                guard let imported = try? ArcBoostsImport.snapshot(in: cache), !imported.isEmpty else { continue }
                plan.boosts = imported
                break
            }
            return plan
        case .chromium: return try ChromiumImporter.plan(browser: name, userData: dir)
        case .firefox, .zen:
            guard let profile = FirefoxImport.defaultProfile(root: dir) else { throw ImportError.notFound(name) }
            let places = profile.appendingPathComponent("places.sqlite")
            var skipped: [ImportSkip] = []
            let bookmarks = FirefoxImport.bookmarks(rows: sqlite(places, FirefoxImport.bookmarksQuery), skip: { skipped.append($0) })
            func attachFavicons(_ spaces: inout [ImportedSpace]) {
                let icons = profile.appendingPathComponent(FirefoxFavicons.fileName)
                let files = FirefoxFavicons.write(hosts: FirefoxFavicons.hosts(in: spaces), into: iconFolder, bitmapsOnly: true) { sqlite(icons, $0) }
                FirefoxFavicons.attach(files, to: &spaces)
            }
            if kind == .zen {
                let sidebar = ZenImport.sidebar(profile: profile) { sqlite(places, ZenImport.workspacesQuery) }
                return ZenImport.plan(sidebar: sidebar, bookmarks: bookmarks, bookmarksSkipped: skipped,
                                      separateEssentials: ZenImport.separateEssentials(profile: profile), favicons: attachFavicons)
            }
            let tabs = FirefoxImport.session(profile: profile, skip: { skipped.append($0) })
                .map { FirefoxImport.openTabs(session: $0, skip: { skipped.append($0) }) } ?? []
            var plan = FirefoxImport.plan(browser: name, bookmarks: bookmarks, openTabs: tabs, skipped: skipped)
            attachFavicons(&plan.spaces)
            return plan
        }
    }
}
