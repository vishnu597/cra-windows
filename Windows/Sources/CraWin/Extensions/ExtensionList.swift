import CraCEFWin
import CraCore
import Foundation
import WinUI

/// The Chrome extensions installed in Cra's Chromium profiles (the Mac's ExtensionStore, for the
/// Web Store and "Load unpacked" installs Chromium keeps itself): each profile's live
/// extensions.settings, read again when Chromium says it changed. CraCore's InstalledExtensions
/// reads them; the Site Control Center shows a page's profile's.
@MainActor
final class ExtensionList {
    static let shared = ExtensionList()

    struct Entry: Equatable {
        let id: String
        let name: String
        let isEnabled: Bool
        let folder: URL
        let manifest: ExtensionManifest
        var source: ExtensionSource? = nil
        var unsupported = false
        /// One of Cra's own folders (Settings ▸ Extensions ▸ Add Unpacked Extension…), loaded with
        /// --load-extension: removing it deletes the folder. Else Chromium installed it (the Web
        /// Store, chrome://extensions' Load unpacked) and removing goes through chrome://extensions.
        var inCraFolder: Bool { ExtensionFolders.contains(folder, directory: WinPaths.extensions) }

        var launch: ExtensionLaunch.Extension {
            ExtensionLaunch.Extension(id: id, popupPath: manifest.popupPath, optionsPath: manifest.optionsPath, enabled: isEnabled)
        }
    }

    /// Called after a profile's extensions changed (an install, a switch, a removal).
    var onChange: [() -> Void] = []
    /// Settings ▸ Extensions added or removed one of Cra's folders this session: Chromium reads
    /// them at start-up, so a restart applies it.
    var needsRestart = false
    /// Icons by "<folder>|<file>", decoded once.
    private var icons: [String: WriteableBitmap] = [:]

    private init() {
        cra_cef_set_extensions_changed_handler(nil) { _ in
            onMain { ExtensionList.shared.changed() }
        }
    }

    private func changed() {
        icons.removeAll()
        dropRemovedCopies()
        for f in onChange { f() }
    }

    /// The profiles to watch for a removed copy: Default's (nil) and each profile's folder.
    var profilePaths: () -> [String?] = { [nil] }
    private var copyRemovals = ExtensionCopyRemovals()

    /// Remove in chrome://extensions for one of Cra's own folders (an import, Add Unpacked
    /// Extension…): Chromium only drops its record of a --load-extension install, so the next
    /// launch would load the folder again. Its folder goes (the Mac's ExtensionStore
    /// dropRemovedCopies). Windows loads Cra's folders in every profile at once, so a removal in
    /// one profile removes it from all of them after the next launch.
    func dropRemovedCopies() {
        let fm = FileManager.default
        let folders = ExtensionFolders.loadable(in: WinPaths.extensions)
        for path in profilePaths() {
            guard let settings = Self.liveSettings(profilePath: path) else { continue }
            for folder in folders {
                let manifest = (try? Data(contentsOf: folder.appendingPathComponent("manifest.json")))
                    .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                let id = ExtensionCopyRemovals.keyedID(base64Key: manifest?["key"] as? String) ?? ""
                guard copyRemovals.wasRemoved(folder: folder.lastPathComponent, copyPath: WinPaths.native(folder), extensionID: id,
                                              profile: path ?? "Default", settings: settings) else { continue }
                do {
                    try fm.removeItem(at: folder)
                    print("Cra: extension \(folder.lastPathComponent) was removed in chrome://extensions; its folder is gone")
                } catch {
                    print("Cra: extension \(folder.lastPathComponent): could not remove its folder (\(error))")
                }
            }
        }
    }

    /// The extensions of the profile whose folder is `profilePath` (nil: Default), turned off
    /// ones included, by name. Live from Chromium once the profile has loaded, else from its files.
    func entries(profilePath: String?, chromiumCache: URL) -> [Entry] {
        let dir = profilePath.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? chromiumCache.appendingPathComponent("Default", isDirectory: true)
        let settings = Self.liveSettings(profilePath: profilePath) ?? InstalledExtensions.settings(inProfile: dir)
        // Cra's own folders load from the command line (ExtensionFolders.commandLineLocation).
        let locations = InstalledExtensions.storeOrUnpacked.union([ExtensionFolders.commandLineLocation])
        return InstalledExtensions.installed(settings: settings, inProfile: dir, locations: locations).map { item in
            let entry = settings[item.id] as? [String: Any] ?? [:]
            let unsupported = InstalledExtensions.unsupportedInStockEngine(entry)
            let source = InstalledExtensions.stockSource(id: item.id, entry: entry, folder: item.folder, profile: dir)
            return Entry(id: item.id, name: item.manifest.name, isEnabled: item.isEnabled && !unsupported,
                         folder: item.folder, manifest: item.manifest, source: source, unsupported: unsupported)
        }
    }

    /// The ones that run: Arc's Site Control Center and Chrome's toolbar leave turned-off
    /// extensions out, and running one crashes Chromium (the Mac's #41).
    func enabled(profilePath: String?, chromiumCache: URL) -> [Entry] {
        entries(profilePath: profilePath, chromiumCache: chromiumCache).filter(\.isEnabled)
    }

    /// The turned-on extension whose search engine a loaded profile uses, if any (ExtensionSearchControl, #1987).
    func searchController(profilePath: String?, chromiumCache: URL) -> Entry? {
        guard let settings = Self.liveSettings(profilePath: profilePath) else { return nil }
        let on = enabled(profilePath: profilePath, chromiumCache: chromiumCache)
        guard let id = ExtensionSearchControl.controller(settings: settings, enabled: Set(on.map(\.id))) else { return nil }
        return on.first { $0.id == id }
    }

    private static func liveSettings(profilePath: String?) -> [String: Any]? {
        guard let json = cra_cef_preference_json(profilePath, "extensions.settings") else { return nil }
        defer { cra_data_free(json) }
        return InstalledExtensions.settings(json: Data(String(cString: json).utf8))
    }

    /// The extension's button icon at `points` DIPs for a screen at `scale`: the action's icon
    /// file Chromium would draw (ExtensionIcons), decoded once.
    func icon(_ entry: Entry, points: Int, scale: Double) -> WriteableBitmap? {
        let files = entry.manifest.iconFiles(points: points, scales: [1, 2])
        guard let file = scale > 1.25 ? files.last : files.first else { return nil }
        let key = entry.folder.path + "|" + file
        if let icon = icons[key] { return icon }
        guard let data = try? Data(contentsOf: entry.folder.appendingPathComponent(file)),
              let bitmap = Pixels.decode(data)?.bitmap() else { return nil }
        icons[key] = bitmap
        return bitmap
    }
}
