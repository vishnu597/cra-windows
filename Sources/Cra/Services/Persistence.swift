import Foundation

/// Folders of deleted profiles, removed before Chromium starts (it keeps a loaded
/// profile's files open for the rest of the session).
enum ProfileCleanup {
    private static var file: JSONStore<[String]> { JSONStore("deleted-profiles.json") }

    static func schedule(_ directoryName: String) {
        file.saveNow(Array(Set(file.load(or: { [] }) + [directoryName])))
    }

    /// Told each folder name removed (WebKit's data for that profile goes too).
    nonisolated(unsafe) static var removed: ((String) -> Void)?

    /// The Chromium folder's contents, for a caller that picks folders to remove().
    static var chromiumFolders: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: AppPaths.chromiumCache.path)) ?? []
    }

    /// Removes these folders of the Chromium folder now. Call before Chromium initializes.
    static func remove(_ names: [String]) {
        for name in names {
            try? FileManager.default.removeItem(at: AppPaths.chromiumCache.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// Call before Chromium initializes.
    static func run() {
        let names = file.load(or: { [] })
        guard !names.isEmpty else { return }
        // A removed tab container's folder goes the same way (#1535).
        for name in names where ChromiumProfileFolder.removable(name) {
            try? FileManager.default.removeItem(at: AppPaths.chromiumCache.appendingPathComponent(name, isDirectory: true))
            removed?(name)
        }
        file.saveNow([])
    }
}

enum AppPaths {
    private static var configuredSupportDir: URL {
        // CRA_DATA_DIR runs a second, independent Cra (testing next to the installed one).
        // Finder launches have no shell environment.
        let custom = ProcessInfo.processInfo.environment["CRA_DATA_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        return custom.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultSupportDir
    }
    /// The data folder without CRA_DATA_DIR. The dev bundle must still stay out of the signed application's profile
    /// when opened directly.
    static var defaultSupportDir: URL {
        let folder = Bundle.main.bundleIdentifier == "dk.kildahl.cra.dev" ? "CraDev" : "Cra"
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folder, isDirectory: true)
    }
    static let supportDir: URL = {
        let base = configuredSupportDir
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        // Through any symbolic link, as Chromium names its user data folder: a folder moved to another disk with a
        // link left in its place made every profile but Default fail to load (#906).
        return DataFolderPath.resolved(base)
    }()
    /// Chromium's user-data-dir: an explicit `--user-data-dir=<dir>` (so Playwright, Puppeteer and CDP clients find
    /// `Default/` and `DevToolsActivePort` directly in `<dir>`), or `Chromium/` inside `supportDir`.
    static func resolveChromiumCache(arguments: [String] = CommandLine.arguments,
                                     supportDir: URL = AppPaths.supportDir) -> URL {
        guard let custom = DataFolderPath.chromiumUserDataDir(arguments: arguments) else {
            return supportDir.appendingPathComponent("Chromium", isDirectory: true)
        }
        let base = URL(fileURLWithPath: custom, isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return DataFolderPath.resolved(base)
    }
    static let chromiumCache: URL = resolveChromiumCache()
    /// The folder `chromiumCache` will be, without making it or the data folder.
    static func readOnlyChromiumFolder(arguments: [String] = CommandLine.arguments) -> URL {
        DataFolderPath.chromiumUserDataDir(arguments: arguments)
            .map { DataFolderPath.resolved(URL(fileURLWithPath: $0, isDirectory: true)) } ?? readOnlyFile("Chromium")
    }
    static let favicons: URL = {
        let u = supportDir.appendingPathComponent("Favicons", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static var log: URL { supportDir.appendingPathComponent("chromium.log") }
    static func file(_ name: String) -> URL { supportDir.appendingPathComponent(name) }
    /// Resolves a data-folder file without creating the data folder (used by read-only CLI paths such as `cra doctor --mcp`).
    static func readOnlyFile(_ name: String) -> URL {
        DataFolderPath.resolved(configuredSupportDir).appendingPathComponent(name)
    }
}

extension JSONStore {
    /// `name` in Cra's data folder.
    convenience init(_ name: String, prettyPrinted: Bool = true) { self.init(name, in: AppPaths.supportDir, prettyPrinted: prettyPrinted) }
}
