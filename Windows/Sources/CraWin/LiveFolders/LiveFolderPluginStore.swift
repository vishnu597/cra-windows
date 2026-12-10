import CraCore
import Foundation
import Observation

/// The live folder plugins Cra knows (the Mac's LiveFolderPluginStore): the bundled ones in
/// `live-folder-plugins` next to Cra.exe and a person's own in `LiveFolderPlugins` in the data
/// folder, each asked to describe itself once loaded. A plugin switched off in Settings stays in
/// `packages` but gets no entry, and its folders stop refreshing.
@MainActor
@Observable
final class LiveFolderPluginStore {
    struct Entry {
        let package: LiveFolderPluginPackage
        let presentation: LiveFolderPluginPresentation
    }

    static let shared = LiveFolderPluginStore()

    private(set) var entries: [String: Entry] = [:]
    private(set) var packages: [LiveFolderPluginPackage] = []
    private(set) var failures: [String] = []
    private(set) var loaded = false
    private(set) var reloading = false
    private(set) var disabled: Set<String>

    @ObservationIgnored private let disabledFile = JSONStore<[String]>("disabled-live-folder-plugins.json", in: WinPaths.supportDir)
    @ObservationIgnored private var reloadWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var reloadAgain = false

    private init() { disabled = Set(disabledFile.load(or: { [] })) }

    static var directory: URL { WinPaths.supportDir.appendingPathComponent("LiveFolderPlugins", isDirectory: true) }

    /// The plugins that ship with Cra (build.ps1 copies resources/live-folder-plugins beside Cra.exe).
    static var builtin: URL? {
        LiveFolderPluginRunner.executable.map {
            URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("live-folder-plugins", isDirectory: true)
        }
    }

    func isEnabled(_ id: String) -> Bool { !disabled.contains(id) }

    func isBundled(_ package: LiveFolderPluginPackage) -> Bool {
        Self.builtin.map(package.isInside) ?? false
    }

    func setEnabled(_ enabled: Bool, id: String) async {
        if enabled { disabled.remove(id) } else { disabled.insert(id) }
        disabledFile.saveNow(disabled.sorted())
        await reload()
        await LiveFolderManager.shared.migrateFolders()
        LiveFolderManager.shared.refreshStale()
    }

    func entry(for live: LiveFolderData) -> Entry? {
        if let id = live.plugin?.id { return entries[id] }
        return entries.values.first { $0.package.manifest.legacySource == live.source.rawValue }
    }

    func entry(forCommand id: String) -> Entry? {
        entries.values.first { isEnabled($0.package.manifest.id) && Self.commandID($0) == id }
    }

    static func commandID(_ entry: Entry) -> String {
        entry.package.manifest.legacyCommand ?? "liveFolderPlugin:" + entry.package.manifest.id
    }

    /// The entries in the order the Live Folders menu lists them.
    var sortedEntries: [Entry] { entries.values.sorted { $0.package.manifest.name < $1.package.manifest.name } }

    /// Reads both plugin folders again. A call while one runs waits for a second pass that starts
    /// after it, so a toggle never returns before its plugin is (or isn't) loaded.
    func reload() async {
        if reloading {
            reloadAgain = true
            await withCheckedContinuation { reloadWaiters.append($0) }
            return
        }
        reloading = true
        repeat {
            reloadAgain = false
            await loadPackages()
        } while reloadAgain
        reloading = false
        let waiters = reloadWaiters
        reloadWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    private func loadPackages() async {
        let builtin = Self.builtin
        let roots = [builtin, Self.directory].compactMap { $0 }
        var directories: [URL] = []
        var errors: [String] = []
        for root in roots {
            guard FileManager.default.fileExists(atPath: root.path) else { continue }
            do {
                directories += try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                                           options: [.skipsHiddenFiles])
                    .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
            } catch { errors.append(error.localizedDescription) }
        }
        let catalog = LiveFolderPluginCatalog(directories: directories)
        packages = catalog.packages
        errors += catalog.failures.map { "\($0.directory.lastPathComponent): \($0.message)" }
        var loaded: [String: Entry] = [:]
        for package in catalog.packages {
            do {
                if !(builtin.map(package.isInside) ?? false),
                   package.manifest.legacySource != nil || package.manifest.legacyCommand != nil {
                    throw LiveFolderPluginError.invalidManifest("Legacy migration metadata is reserved for bundled plugins")
                }
                guard isEnabled(package.manifest.id) else { continue }
                let data = try await invoke(package, method: "describe", input: Data("{}".utf8), origins: [], profile: nil)
                let presentation = try JSONDecoder().decode(LiveFolderPluginPresentation.self, from: data)
                try presentation.validate()
                // The icon is drawn by the Mac; here it only has to be the package's own file.
                _ = try package.resource(presentation.icon)
                loaded[package.manifest.id] = Entry(package: package, presentation: presentation)
            } catch { errors.append("\(package.manifest.id): \(error.localizedDescription)") }
        }
        entries = loaded
        failures = errors
        for failure in errors { print("Cra: live folder plugin: \(failure)") }
        self.loaded = true
    }

    /// One call of `method` (LiveFolderPluginRunner), its session requests made with `profile`
    /// while `isCurrent` and the plugin is still on.
    func invoke(_ package: LiveFolderPluginPackage, method: String, input: Data, origins: [LiveFolderSessionOrigin],
                profile: String?, isCurrent: @escaping @MainActor () -> Bool = { true }) async throws -> Data {
        let id = package.manifest.id
        return try await withCheckedThrowingContinuation { (done: CheckedContinuation<Data, Error>) in
            LiveFolderPluginRunner.invoke(script: package.script, method: method, input: input, origins: origins,
                                          profilePath: profile, isCurrent: {
                isCurrent() && LiveFolderPluginStore.shared.isEnabled(id)
                    && LiveFolderPluginStore.shared.packages.contains { $0.manifest.id == id }
            }) { result in done.resume(with: result) }
        }
    }
}
