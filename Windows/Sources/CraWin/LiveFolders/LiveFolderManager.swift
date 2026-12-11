import CraCore
import Foundation
import Observation
import WinSDK

/// Keeps live folders current on Dia's schedule, as the Mac's LiveFolderManager does: every two
/// minutes while a Cra window is in front (each folder's own interval when its plugin has one),
/// when a window takes focus, when the person asks, and when a folder's plugin asks after a page
/// moved. The requests and their reading are the plugins' (LiveFolderPluginStore); tabs, timing
/// and what a failure leaves in place are SidebarStore's, in CraCore.
@MainActor
@Observable
final class LiveFolderManager {
    static let shared = LiveFolderManager()

    @ObservationIgnored private weak var store: SidebarStore?

    /// Folders with a refresh in flight.
    private(set) var refreshing: Set<UUID> = []

    /// Groups (repositories, projects) in each folder's last results plus the hidden ones.
    private(set) var repositories: [UUID: [String]] = [:]

    /// Why each folder's last plugin call failed (also printed).
    private(set) var diagnostics: [UUID: String] = [:]

    @ObservationIgnored private var pendingRefresh: Set<UUID> = []
    @ObservationIgnored private var timer: ScheduledWork?
    @ObservationIgnored private var lastURL: [UUID: String] = [:]
    @ObservationIgnored private var signInChecks: [UUID: ScheduledWork] = [:]
    @ObservationIgnored private var checksCaches: [String: PullRequestChecksCache] = [:]
    /// Told when a pull request's checks arrive (the Mac's checksChanged notification).
    @ObservationIgnored private var checksListeners: [@MainActor () -> Void] = []

    /// Dia's github-live-folder-min-refresh-interval-seconds.
    nonisolated static let refreshInterval: TimeInterval = 120
    /// Dia's post-merge/-review retention: an item that left the results stays this long.
    nonisolated static let retention: TimeInterval = 120
    /// Arc's requestedTooSoon.
    static let minimumInterval: TimeInterval = 10
    /// A folder that failed or waits for a sign-in tries again this often.
    nonisolated static let retryInterval: TimeInterval = 30

    func start(store: SidebarStore) {
        self.store = store
        store.liveFolderChanged = { [weak self] id in
            self?.repositories[id] = nil
            self?.refresh(id, force: true)
        }
        timer = store.clock.every(15) { [weak self] in
            self?.store?.expireLiveItems(olderThan: Self.retention)
            self?.refreshStale()
        }
        Task { @MainActor in
            await LiveFolderPluginStore.shared.reload()
            await migrateFolders()
            refreshStale()
        }
    }

    /// Whether one of Cra's windows is in front (the Mac's NSApp.isActive): Dia fetches nothing
    /// while the app is in the background.
    private static var appActive: Bool {
        var process: DWORD = 0
        guard let front = GetForegroundWindow() else { return false }
        _ = GetWindowThreadProcessId(front, &process)
        return process == GetCurrentProcessId()
    }

    /// Every folder whose interval has passed (or whose failure's retry has) refreshes. A window
    /// taking focus calls it too (Dia's windowFocus trigger).
    func refreshStale(olderThan age: TimeInterval = refreshInterval) {
        guard Self.appActive, LiveFolderPluginStore.shared.loaded, let store else { return }
        for folder in store.liveFolders {
            guard let live = folder.liveFolder else { continue }
            let defaultInterval = live.plugin.flatMap { LiveFolderPluginStore.shared.entries[$0.id]?.presentation.defaultRefreshInterval } ?? age
            if live.isRefreshDue(now: store.clock.now, defaultInterval: defaultInterval, retryInterval: Self.retryInterval) {
                refresh(folder.id)
            }
        }
    }

    private struct Migration: Decodable {
        var settings: [String: String]
        var filters: [String]
        var state: [String: String]
    }

    /// GitHub and GitLab folders saved before plugins (an Arc import, an older sidebar.json)
    /// become the bundled plugin's folders, their tabs seeding its snapshot.
    func migrateFolders() async {
        guard let store else { return }
        let registry = LiveFolderPluginStore.shared
        for folder in store.liveFolders {
            guard let live = folder.liveFolder, live.plugin == nil,
                  let entry = registry.entries.values.first(where: { $0.package.manifest.legacySource == live.source.rawValue
                      && registry.isBundled($0.package) }) else { continue }
            do {
                let result = try await registry.invoke(entry.package, method: "migrate", input: JSONEncoder().encode(live), origins: [], profile: nil)
                let migrated = try JSONDecoder().decode(Migration.self, from: result)
                var configuration = try Self.configuration(entry: entry, settings: migrated.settings, filters: migrated.filters, state: migrated.state)
                configuration.snapshot = LiveFolderPluginSnapshot(items: store.tabs(under: folder.id).compactMap { item in
                    guard let tab = item.tab, let url = tab.liveItemURL else { return nil }
                    return LiveFolderPluginItem(id: url, url: url, title: item.displayTitle, subtitle: tab.liveSubtitle,
                                                group: live.repository(for: url), createdAt: item.createdAt)
                })
                try await updateSignIn(&configuration, entry: entry)
                guard store.item(folder.id)?.liveFolder == live else { continue }
                store.updateLiveFolder(folder.id) { $0.plugin = configuration }
            } catch { note(error, folder: folder.id) }
        }
    }

    /// A new folder's configuration: the plugin's own origins, plus the address its setup asked for.
    static func configuration(entry: LiveFolderPluginStore.Entry, settings: [String: String], filters: [String],
                              state: [String: String] = [:]) throws -> LiveFolderPluginConfiguration {
        var origins = entry.package.manifest.sessionOrigins
        if let key = entry.package.manifest.sessionSetting {
            guard let value = settings[key], var url = URLComponents(string: value), url.user == nil, url.password == nil else {
                throw LiveFolderPluginError.invalidManifest("Missing session address")
            }
            url.path = ""; url.query = nil; url.fragment = nil
            guard let origin = url.string else { throw LiveFolderPluginError.invalidManifest("Invalid session address") }
            _ = try LiveFolderSessionOrigin(origin)
            origins.append(origin)
        }
        return LiveFolderPluginConfiguration(id: entry.package.manifest.id, settings: settings, filters: filters,
                                             state: state, sessionOrigins: origins)
    }

    /// The plugin's sign-in action and the folder's instance-specific text, for its current settings and state.
    func updateSignIn(_ configuration: inout LiveFolderPluginConfiguration, entry: LiveFolderPluginStore.Entry) async throws {
        struct SignIn: Decodable {
            var title: String; var url: String; var warning: String
            var emptyText: String?; var failureText: String?; var failureURL: String?
            var instanceLabel: String?; var detailLabel: String?
        }
        let data = try await LiveFolderPluginStore.shared.invoke(entry.package, method: "signIn", input: JSONEncoder().encode(configuration),
                                                                 origins: [], profile: nil)
        let result = try JSONDecoder().decode(SignIn.self, from: data)
        try LiveFolderPluginItem(id: result.title, url: result.url, title: result.title).validate()
        if let url = result.failureURL { try LiveFolderPluginItem(id: "failure", url: url, title: "failure").validate() }
        configuration.signIn = .init(title: result.title, url: result.url)
        configuration.signInWarning = result.warning
        configuration.emptyText = result.emptyText
        configuration.failureText = result.failureText
        configuration.failureURL = result.failureURL
        configuration.instanceLabel = result.instanceLabel
        configuration.detailLabel = result.detailLabel
    }

    private func applySignIn(_ metadata: LiveFolderPluginConfiguration, to id: UUID) {
        store?.updateLiveFolder(id) { current in
            current.plugin?.signIn = metadata.signIn
            current.plugin?.signInWarning = metadata.signInWarning
            current.plugin?.emptyText = metadata.emptyText
            current.plugin?.failureText = metadata.failureText
            current.plugin?.failureURL = metadata.failureURL
            current.plugin?.instanceLabel = metadata.instanceLabel
            current.plugin?.detailLabel = metadata.detailLabel
        }
    }

    /// `force` skips the gap between refreshes: the folder's filters just changed.
    func refresh(_ id: UUID, force: Bool = false) {
        if store?.item(id)?.liveFolder?.plugin == nil, LiveFolderPluginStore.shared.loaded {
            Task { @MainActor in
                await migrateFolders()
                if store?.item(id)?.liveFolder?.plugin != nil { refresh(id, force: force) }
            }
            return
        }
        guard let store, let live = store.item(id)?.liveFolder, let configuration = live.plugin,
              LiveFolderPluginStore.shared.isEnabled(configuration.id),
              let entry = LiveFolderPluginStore.shared.entries[configuration.id], let context = store.liveRequestContext(id) else { return }
        if refreshing.contains(id) { if force { pendingRefresh.insert(id) }; return }
        if !force, let last = live.lastFetch, store.clock.now.timeIntervalSince(last) < Self.minimumInterval, live.lastError == nil { return }
        refreshing.insert(id)
        let profile = store.profilePath(item: id)
        Task { @MainActor in
            defer {
                refreshing.remove(id)
                if pendingRefresh.remove(id) != nil { refresh(id, force: true) }
            }
            do {
                var metadata = configuration
                try await updateSignIn(&metadata, entry: entry)
                guard acceptsResponse(id, context: context) else { return }
                applySignIn(metadata, to: id)
                guard var input = try JSONSerialization.jsonObject(with: JSONEncoder().encode(configuration)) as? [String: Any] else {
                    throw LiveFolderPluginError.executionFailed("Invalid folder configuration")
                }
                input["groups"] = store.liveRepositories(id)
                let data = try await LiveFolderPluginStore.shared.invoke(entry.package, method: "refresh",
                    input: JSONSerialization.data(withJSONObject: input),
                    origins: configuration.sessionOrigins.map { try LiveFolderSessionOrigin($0) }, profile: profile,
                    isCurrent: { store.liveRequestContext(id) == context })
                guard acceptsResponse(id, context: context) else { return }
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .secondsSince1970
                let snapshot = try decoder.decode(LiveFolderPluginSnapshot.self, from: data)
                try snapshot.validate()
                repositories[id] = store.liveRepositories(id, fetched: snapshot.items.compactMap(\.group))
                diagnostics[id] = nil
                store.applyPluginResults(snapshot, to: id, context: context)
                if let state = snapshot.state, state != configuration.state, let updatedContext = store.liveRequestContext(id) {
                    var updated = configuration
                    updated.state = state
                    try? await updateSignIn(&updated, entry: entry)
                    if store.liveRequestContext(id) == updatedContext { applySignIn(updated, to: id) }
                }
                if let title = snapshot.folderTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !title.isEmpty, store.item(id)?.title == entry.presentation.folderTitle {
                    store.rename(id, to: title)
                }
            } catch {
                guard acceptsResponse(id, context: context) else { return }
                note(error, folder: id)
                let code = error.localizedDescription.replacingOccurrences(of: "Error: ", with: "")
                store.applyLiveFailure(LiveFolderError(rawValue: code) ?? .unexpectedPage, to: id, context: context)
                if case LiveFolderPluginError.pluginFailed(_, let state) = error, !state.isEmpty, state != configuration.state {
                    var updated = configuration
                    updated.state = state
                    do {
                        try await updateSignIn(&updated, entry: entry)
                        guard store.liveRequestContext(id) == context else { return }
                        store.updateLiveFolder(id) { $0.plugin?.state = state; $0.plugin?.signIn = updated.signIn }
                    } catch { note(error, folder: id) }
                }
            }
        }
    }

    private func note(_ error: Error, folder: UUID) {
        let message = error.localizedDescription
        diagnostics[folder] = message
        print("Cra: live folder \(folder.uuidString.prefix(8)): \(message)")
    }

    private func acceptsResponse(_ id: UUID, context: SidebarStore.LiveRequestContext) -> Bool {
        guard let current = store?.liveRequestContext(id) else { return false }
        if let plugin = current.plugin, !LiveFolderPluginStore.shared.isEnabled(plugin.id) || LiveFolderPluginStore.shared.entries[plugin.id] == nil {
            return false
        }
        guard current == context else { pendingRefresh.insert(id); return false }
        return true
    }

    /// A page in a tab moved. A folder's plugin hears about pages on its own session origins only,
    /// in the folder's profile (GitHub refreshes after a pull request is created or reviewed).
    func pageChanged(tab: UUID, to url: String) {
        let previous = lastURL[tab]
        lastURL[tab] = url
        if lastURL.count > 500 { lastURL = [tab: url] }
        guard previous != url, let store, !store.liveFolders.isEmpty else { return }
        let page = URL(string: url), before = previous.flatMap { URL(string: $0) }
        struct Change: Decodable { var state: [String: String]; var refreshAfter: [Double]; var checkSignIn: Bool }
        for folder in store.liveFolders {
            guard let live = folder.liveFolder, var configuration = live.plugin,
                  configuration.sessionOrigins.contains(where: { origin in
                      guard let origin = try? LiveFolderSessionOrigin(origin) else { return false }
                      return page.map(origin.permits) == true || before.map(origin.permits) == true
                  }),
                  let entry = LiveFolderPluginStore.shared.entries[configuration.id],
                  let context = store.liveRequestContext(folder.id),
                  store.profilePath(item: tab) == store.profilePath(item: folder.id) else { continue }
            let id = folder.id
            Task { @MainActor in
                do {
                    let input: [String: Any] = ["url": url, "previousURL": previous ?? "", "state": configuration.state,
                                                "settings": configuration.settings]
                    let data = try await LiveFolderPluginStore.shared.invoke(entry.package, method: "pageChanged",
                        input: JSONSerialization.data(withJSONObject: input), origins: [], profile: nil)
                    let change = try JSONDecoder().decode(Change.self, from: data)
                    guard store.liveRequestContext(id) == context else { return }
                    if configuration.state != change.state {
                        configuration.state = change.state
                        try await updateSignIn(&configuration, entry: entry)
                        guard store.liveRequestContext(id) == context else { return }
                        store.updateLiveFolder(id) { $0.plugin?.state = configuration.state; $0.plugin?.signIn = configuration.signIn }
                    }
                    for delay in change.refreshAfter.filter({ $0.isFinite && $0 >= 0 && $0 <= 300 }).prefix(5) {
                        store.clock.after(delay) { [weak self] in self?.refresh(id, force: true) }
                    }
                    if change.checkSignIn { checkSignIn(id) }
                } catch { note(error, folder: id) }
            }
        }
    }

    /// Signing in ends on the service's own pages: a folder waiting for a sign-in tries again a
    /// moment after they stop moving, instead of waiting for the next retry.
    private func checkSignIn(_ id: UUID) {
        guard let store, let live = store.item(id)?.liveFolder, live.waitsForSignIn else { return }
        signInChecks[id]?.cancel()
        signInChecks[id] = store.clock.after(2) { [weak self] in
            guard let self, let store = self.store else { return }
            self.signInChecks[id] = nil
            guard let live = store.item(id)?.liveFolder, live.waitsForSignIn,
                  store.clock.now.timeIntervalSince(live.lastFetch ?? .distantPast) >= Self.minimumInterval else { return }
            self.refresh(id, force: true)
        }
    }

    // MARK: Pull request checks (the Previews card on a pull request in a live folder)

    func listenForChecks(_ listener: @escaping @MainActor () -> Void) { checksListeners.append(listener) }

    /// The plugin's item behind a tab in a live folder, when it is a GitHub pull request.
    func pullRequestItem(for tab: UUID) -> LiveFolderPluginItem? {
        guard let store, let url = store.item(tab)?.tab?.liveItemURL,
              PullRequestPreview.identity(for: url) != nil,
              let folder = store.liveFolder(containing: tab) else { return nil }
        return folder.liveFolder?.plugin?.snapshot?.items.first { $0.url == url }
    }

    func checks(for item: LiveFolderPluginItem, tab: UUID) -> PullRequestChecks? {
        checksCaches[store?.profilePath(item: tab) ?? ""]?.checks(for: .init(item))
    }

    func reservesChecksSlot(for item: LiveFolderPluginItem, tab: UUID) -> Bool {
        checksCaches[store?.profilePath(item: tab) ?? ""]?.reservesSlot(for: .init(item)) ?? true
    }

    /// The plugin's `checks` for the item, once per version of it; best effort, apart from refresh:
    /// no folder state or error is written.
    func fetchChecks(for item: LiveFolderPluginItem, tab: UUID) {
        guard let store, let folder = store.liveFolder(containing: tab), let configuration = folder.liveFolder?.plugin,
              let context = store.liveRequestContext(folder.id),
              LiveFolderPluginStore.shared.isEnabled(configuration.id),
              let entry = LiveFolderPluginStore.shared.entries[configuration.id] else { return }
        let profile = store.profilePath(item: tab)
        let scope = profile ?? ""
        let key = PullRequestChecksCache.Key(item)
        if checksCaches[scope] == nil { checksCaches[scope] = PullRequestChecksCache() }
        guard checksCaches[scope]!.begin(key) else { return }
        Task { @MainActor in
            var checks: PullRequestChecks?
            do {
                struct Input: Encodable {
                    var url: String
                    var revision: String?
                    var settings: [String: String]
                    var state: [String: String]
                }
                struct Output: Decodable { var checks: PullRequestChecks? }
                let input = Input(url: item.url, revision: item.revision, settings: configuration.settings, state: configuration.state)
                let data = try await LiveFolderPluginStore.shared.invoke(entry.package, method: "checks", input: JSONEncoder().encode(input),
                    origins: configuration.sessionOrigins.map { try LiveFolderSessionOrigin($0) }, profile: profile,
                    isCurrent: { store.liveRequestContext(folder.id) == context })
                checks = try JSONDecoder().decode(Output.self, from: data).checks
            } catch { checks = nil }
            checksCaches[scope]?.finish(key, checks: checks)
            for listener in checksListeners { listener() }
        }
    }

    /// The folder menu's first line: when it last updated, or why it didn't (the Mac's LiveFolderText).
    func lastUpdate(_ live: LiveFolderData) -> String {
        if let error = live.lastError { return status(error, live: live) }
        guard let last = live.lastFetch else { return "Not updated yet" }
        let age = Date().timeIntervalSince(last)
        if age < 60 { return "Updated just now" }
        return "Updated \(RelativeTime.english(-age, style: .full))"
    }

    func status(_ error: LiveFolderError, live: LiveFolderData) -> String {
        LiveFolderPluginStore.shared.entry(for: live)?.presentation.statusMessages[error.rawValue] ?? "Failed to update"
    }
}
