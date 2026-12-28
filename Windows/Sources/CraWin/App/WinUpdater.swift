import CraCore
import Foundation
import WinSDK

/// Cra's updater on Windows (the Mac's SoftwareUpdater): a release build (one with a version file
/// beside Cra.exe, `WindowsUpdate.installedVersion`) reads its channel's feed (New or Stable,
/// `WindowsUpdate.feedURL(for:)`) half a minute after launch and every 8 hours. A newer release is
/// downloaded in the background, as Sparkle does with automatic updates on, and then the sidebar's
/// banner says "An update is ready! / Click to restart" (`UpdateNotice`, UpdateBannerView); a
/// window with its sidebar hidden gets the toast instead. Restarting runs the installer without its
/// wizard (it closes Cra and opens it again, Windows/installer/Cra.iss). The first launch on a new
/// version shows the "Cra updated!" card (`UpdatedCardRow`). Check for Updates… (the command bar,
/// Settings ▸ Advanced) looks now and answers either way. The banner's ✕ hides it until the next
/// launch, as in Arc.
@MainActor
final class WinUpdater {
    static let shared = WinUpdater()

    private weak var windows: WindowList?
    private weak var store: SidebarStore?
    private var lastCheck: Date?
    private var checking = false
    private var downloading: String?
    private var work: [ScheduledWork] = []
    private var observers: [ObjectIdentifier: () -> Void] = [:]
    /// The notice last toasted, so hiding and showing the sidebar doesn't toast it again.
    private var told: UpdateNotice?

    /// Downloaded and one restart away.
    private(set) var ready: (release: AppcastRelease, installer: URL)? { didSet { changed() } }
    /// The first launch after an update: the "Cra updated!" card's version, nil once closed.
    private(set) var updatedTo: String? { didSet { changed() } }
    /// The card's rows, settled when it appears (a click on Star on GitHub keeps it under the pointer).
    private(set) var updatedRows: [UpdatedCardRow] = UpdatedCardRow.allCases
    private var bannerDismissed = false { didSet { changed() } }

    private static let preferencesKey = #"Software\Cra"#

    /// The running Cra's version, nil for a build that isn't a release.
    var installed: String? {
        let file = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent(WindowsUpdate.versionFileName)
        return WindowsUpdate.installedVersion(try? String(contentsOf: file, encoding: .utf8))
    }

    /// New or Stable (Settings ▸ Advanced), kept under HKCU\Software\Cra as the Mac keeps it in its
    /// defaults. A change looks again in a moment, on the other feed.
    var channel: UpdateChannel {
        get { UpdateChannel(stored: WinRegistry.string(Self.preferencesKey, WindowsUpdate.channelKey)) }
        set {
            guard newValue != channel else { return }
            _ = WinRegistry.setString(Self.preferencesKey, WindowsUpdate.channelKey, newValue.rawValue)
            print("Cra: updates: channel \(newValue.rawValue), feed \(WindowsUpdate.feedURL(for: newValue))")
            ready = nil
            lastCheck = nil
            if installed != nil { check(userAsked: false) }
        }
    }

    /// What the sidebar's "ready" banner says, and the toast says for a window whose sidebar is hidden.
    var notice: UpdateNotice? {
        UpdateNotice.current(ready: ready?.release.version, found: nil, dismissed: bannerDismissed)
    }

    func start(windows: WindowList, store: SidebarStore, clock: WinScheduler) {
        self.windows = windows
        self.store = store
        guard let installed else { return print("Cra: updates: not a release build, no update checks") }
        let lastRun = WinRegistry.string(Self.preferencesKey, WindowsUpdate.lastRunKey)
        _ = WinRegistry.setString(Self.preferencesKey, WindowsUpdate.lastRunKey, installed)
        if let version = WindowsUpdate.updatedTo(installed: installed, lastRun: lastRun) {
            updatedRows = UpdatedCardRow.rows(store.settings)
            updatedTo = version
        }
        work = [
            clock.after(WindowsUpdate.firstCheckDelay) { [weak self] in self?.check(userAsked: false) },
            // Hourly, looking only when 8 hours have passed: a PC asleep past a timer still looks.
            clock.every(60 * 60) { [weak self] in
                guard let self, WindowsUpdate.isDue(lastCheck: self.lastCheck, now: Date()) else { return }
                self.check(userAsked: false)
            },
        ]
    }

    // MARK: Observers (each window's sidebar banner)

    func observe(_ owner: AnyObject, _ change: @escaping () -> Void) { observers[ObjectIdentifier(owner)] = change }
    func stopObserving(_ owner: AnyObject) { observers[ObjectIdentifier(owner)] = nil }

    private func changed() {
        for change in observers.values { change() }
        toastIfHidden()
    }

    /// The window in use says it in a toast while its sidebar, which would show the banner, is hidden.
    func toastIfHidden() {
        guard let window = windows?.windowInUse, let store else { return }
        guard let notice = UpdateNotice.toast(notice, told: told, sidebarVisible: store.window(window.windowID).sidebarVisible) else { return }
        told = notice
        window.showToast(notice.title, action: ToastView.Action(title: notice.button) { [weak self] in self?.act(on: notice) })
    }

    // MARK: The banner

    /// Clicking the ready banner, or the toast's button: the installer runs and Cra restarts.
    func act(on notice: UpdateNotice) {
        guard let ready else { return }
        runInstaller(ready.installer)
    }

    /// The banner's ✕: the ready banner hides until the next launch; the updated card goes.
    func dismissBanner() {
        if ready != nil { bannerDismissed = true } else { updatedTo = nil }
    }

    /// A row of the "Cra updated!" card: its page in a new tab.
    func open(_ row: UpdatedCardRow, with openInNewTab: (String) -> Void) {
        if row == .star { store?.settings.answerStarRow() }
        openInNewTab(row.url)
    }

    // MARK: Looking

    /// Looks at the channel's feed. `userAsked`: Check for Updates…, which answers even when there
    /// is nothing new and offers to restart into a downloaded update at once.
    func check(userAsked: Bool) {
        guard let installed else {
            if userAsked { tell("Updates come with Cra’s installer", "This copy of Cra isn’t an installed release, so it doesn’t update itself.") }
            return
        }
        if userAsked, let ready {
            return offer(ready.release, installed: installed) { [weak self] in self?.runInstaller(ready.installer) }
        }
        guard !checking else { return }
        checking = true
        lastCheck = Date()
        let feed = WindowsUpdate.feedURL(for: channel)
        print("Cra: updates: looking at \(feed)")
        WinFetch.getData(feed, profilePath: nil) { [weak self] status, data in
            guard let self else { return }
            self.checking = false
            guard status == 200 else {
                print("Cra: updates: the feed answered \(status)")
                if userAsked { self.tell("Cra couldn’t check for updates", "Check your connection and try again.") }
                return
            }
            guard let release = WindowsUpdate.available(in: AppcastRelease.parse(data), installed: installed) else {
                print("Cra: updates: \(installed) is the newest on \(self.channel.rawValue)")
                if userAsked { self.tell("You’re up to date", "Cra \(installed) is the newest version.") }
                return
            }
            if userAsked {
                self.offer(release, installed: installed) { [weak self] in
                    self?.download(release) { file in self?.runInstaller(file) }
                }
            } else {
                // In the background, then the banner: a restart away.
                self.download(release) { [weak self] file in self?.ready = (release, file) }
            }
        }
    }

    private func offer(_ release: AppcastRelease, installed: String, install: @escaping () -> Void) {
        guard let window = windows?.windowInUse else { return }
        let prompt = WindowsUpdate.prompt(installed: installed, available: release.version)
        let sheet = AppDialog(title: prompt.title, message: prompt.message,
                              actions: [DialogAction(L10n.tr("Install and Relaunch")), DialogAction("Later", role: .cancel)])
        sheet.present(over: window.window) { picked in
            if picked == 0 { install() }
        }
    }

    private func download(_ release: AppcastRelease, then done: @escaping (URL) -> Void) {
        if let ready, ready.release.build == release.build { return done(ready.installer) }
        guard downloading != release.build else { return }
        downloading = release.build
        print("Cra: updates: downloading \(release.archiveURL)")
        WinFetch.getData(release.archiveURL, profilePath: nil) { [weak self] status, data in
            guard let self else { return }
            self.downloading = nil
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(WindowsUpdate.installerFileName(version: release.version))
            guard status == 200, !data.isEmpty, (try? data.write(to: file, options: .atomic)) != nil else {
                print("Cra: updates: the installer download answered \(status) (\(data.count) bytes)")
                return
            }
            done(file)
        }
    }

    private func runInstaller(_ file: URL) {
        print("Cra: updates: running \(file.path)")
        guard Self.run(file.path, arguments: WindowsUpdate.installerArguments.joined(separator: " ")) else {
            tell("Cra couldn’t start the update", "Run \(file.lastPathComponent) from your temporary folder to update.")
            return
        }
        // The installer waits for Cra to close, copies the new version and opens it again.
        PostQuitMessage(0)
    }

    private func tell(_ title: String, _ message: String) {
        guard let window = windows?.windowInUse else { return }
        AppDialog(title: title, message: message, actions: [DialogAction(L10n.tr("OK"))]).present(over: window.window) { _ in }
    }

    /// ShellExecuteW's "open": true when Windows started it (its result is above 32).
    private static func run(_ path: String, arguments: String) -> Bool {
        "open".withCString(encodedAs: UTF16.self) { verb in
            path.withCString(encodedAs: UTF16.self) { file in
                arguments.withCString(encodedAs: UTF16.self) { args in
                    Int(bitPattern: UnsafeRawPointer(ShellExecuteW(nil, verb, file, args, nil, SW_SHOWNORMAL))) > 32
                }
            }
        }
    }
}
