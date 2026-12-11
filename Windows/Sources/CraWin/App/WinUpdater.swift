import CraCore
import Foundation
import WinSDK

/// Cra's updater on Windows (the Mac's SoftwareUpdater): a release build (one with a version file
/// beside Cra.exe, `WindowsUpdate.installedVersion`) reads the fork's feed half a minute after
/// launch and every 8 hours, and when there is a newer release asks over the window in use, as
/// Arc's dialog card asks. Install and Restart downloads the installer into the temporary folder,
/// runs it without its wizard (it closes Cra and opens it again, Windows/installer/Cra.iss) and
/// quits. Check for Updates… (the command bar, Settings ▸ Advanced) looks now and says when Cra is
/// up to date or the look failed. A version put off with Later isn't offered again until Cra
/// starts again.
@MainActor
final class WinUpdater {
    static let shared = WinUpdater()

    private weak var windows: WindowList?
    private var lastCheck: Date?
    private var checking = false
    private var postponed: String?
    private var work: [ScheduledWork] = []

    /// The running Cra's version, nil for a build that isn't a release.
    var installed: String? {
        let file = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent(WindowsUpdate.versionFileName)
        return WindowsUpdate.installedVersion(try? String(contentsOf: file, encoding: .utf8))
    }

    func start(windows: WindowList, clock: WinScheduler) {
        self.windows = windows
        guard installed != nil else { return print("Cra: updates: not a release build, no update checks") }
        work = [
            clock.after(WindowsUpdate.firstCheckDelay) { [weak self] in self?.check(userAsked: false) },
            // Hourly, looking only when 8 hours have passed: a PC asleep past a timer still looks.
            clock.every(60 * 60) { [weak self] in
                guard let self, WindowsUpdate.isDue(lastCheck: self.lastCheck, now: Date()) else { return }
                self.check(userAsked: false)
            },
        ]
    }

    /// Looks at the feed. `userAsked`: Check for Updates…, which answers even when there is
    /// nothing new and offers a version put off before.
    func check(userAsked: Bool) {
        guard let installed else {
            if userAsked { tell("Updates come with Cra’s installer", "This copy of Cra isn’t an installed release, so it doesn’t update itself.") }
            return
        }
        guard !checking else { return }
        checking = true
        lastCheck = Date()
        print("Cra: updates: looking at \(WindowsUpdate.feedURL)")
        WinFetch.getData(WindowsUpdate.feedURL, profilePath: nil) { [weak self] status, data in
            guard let self else { return }
            self.checking = false
            guard status == 200 else {
                print("Cra: updates: the feed answered \(status)")
                if userAsked { self.tell("Cra couldn’t check for updates", "Check your connection and try again.") }
                return
            }
            guard let release = WindowsUpdate.available(in: AppcastRelease.parse(data), installed: installed) else {
                print("Cra: updates: \(installed) is the newest")
                if userAsked { self.tell("You’re up to date", "Cra \(installed) is the newest version.") }
                return
            }
            if !userAsked, self.postponed == release.build { return }
            self.offer(release, installed: installed)
        }
    }

    private func offer(_ release: AppcastRelease, installed: String) {
        guard let window = windows?.windowInUse else { return }
        let prompt = WindowsUpdate.prompt(installed: installed, available: release.version)
        let sheet = AppDialog(title: prompt.title, message: prompt.message,
                              actions: [DialogAction("Install and Restart"), DialogAction("Later", role: .cancel)])
        sheet.present(over: window.window) { [weak self] picked in
            guard let self else { return }
            guard picked == 0 else {
                self.postponed = release.build
                return
            }
            self.install(release)
        }
    }

    private func install(_ release: AppcastRelease) {
        print("Cra: updates: downloading \(release.archiveURL)")
        windows?.windowInUse?.showToast("Downloading Cra \(release.version)…")
        WinFetch.getData(release.archiveURL, profilePath: nil) { [weak self] status, data in
            guard let self else { return }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(WindowsUpdate.installerFileName(version: release.version))
            guard status == 200, !data.isEmpty, (try? data.write(to: file, options: .atomic)) != nil else {
                print("Cra: updates: the installer download answered \(status) (\(data.count) bytes)")
                self.tell("Cra couldn’t download the update", "Check your connection and try Check for Updates… again.")
                return
            }
            print("Cra: updates: running \(file.path)")
            guard Self.run(file.path, arguments: WindowsUpdate.installerArguments.joined(separator: " ")) else {
                self.tell("Cra couldn’t start the update", "Run \(file.lastPathComponent) from your temporary folder to update.")
                return
            }
            // The installer waits for Cra to close, copies the new version and opens it again.
            PostQuitMessage(0)
        }
    }

    private func tell(_ title: String, _ message: String) {
        guard let window = windows?.windowInUse else { return }
        AppDialog(title: title, message: message, actions: [DialogAction("OK")]).present(over: window.window) { _ in }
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
