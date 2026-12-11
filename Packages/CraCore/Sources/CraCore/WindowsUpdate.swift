import Foundation

/// Cra's updater on Windows (the Mac's SoftwareUpdater, which Sparkle runs): the same Sparkle feed format
/// (`AppcastRelease.parse`), read from the Windows fork's latest GitHub release, whose enclosure is the installer
/// (Windows/installer/Cra.iss). A release is made by pushing a `windows-v<version>` tag (the release-windows job in
/// .github/workflows/windows.yml); until there is one the feed isn't there and nothing is offered. The installer runs without
/// its wizard, closes Cra, and opens it again.
public enum WindowsUpdate {
    /// The feed every installed Cra for Windows reads.
    public static let feedURL = "https://github.com/vishnu597/cra-windows/releases/latest/download/appcast-windows.xml"
    /// How often a running Cra looks again, as Sparkle does on the Mac (8 hours).
    public static let checkInterval: TimeInterval = 8 * 60 * 60
    /// The first look after launch waits this long, so it doesn't compete with the windows coming back.
    public static let firstCheckDelay: TimeInterval = 30
    /// Beside Cra.exe: the version the installer was built as (Windows/scripts/installer.ps1).
    public static let versionFileName = "version.txt"
    /// The installer's switches: no wizard, no message boxes, Cra closed for the copy and opened again after
    /// (`relaunch`, read by Cra.iss).
    public static let installerArguments = ["/SILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/CLOSEAPPLICATIONS", "/relaunch=1"]

    /// The version of the running Cra from its version file; nil for a build that isn't a release, which never
    /// updates: no file, an empty one, or a 0.0.x build (CI's test builds, numbered by run).
    public static func installedVersion(_ text: String?) -> String? {
        guard let version = text?.trimmingCharacters(in: .whitespacesAndNewlines), !version.isEmpty else { return nil }
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return nil }
        if parts[0] == "0", parts[1] == "0" { return nil }
        return version
    }

    /// The newest release in the feed when it is newer than `version` (numbered parts compared as numbers, so 0.1.10
    /// is after 0.1.9); nil when Cra is up to date.
    public static func available(in releases: [AppcastRelease], installed version: String) -> AppcastRelease? {
        let newest = releases.max { $0.build.compare($1.build, options: .numeric) == .orderedAscending }
        guard let newest, version.compare(newest.build, options: .numeric) == .orderedAscending else { return nil }
        return newest
    }

    /// Whether a look is due: never looked, or `checkInterval` has passed (a clock set back counts as due).
    public static func isDue(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        let elapsed = now.timeIntervalSince(lastCheck)
        return elapsed < 0 || elapsed >= checkInterval
    }

    /// The feed a channel reads (the Mac's `UpdateChannel`, #476): New takes every release, Stable the one promoted
    /// to it (.github/workflows/windows-promote.yml), from `appcast-stable-windows.xml` beside the New feed.
    public static func feedURL(for channel: UpdateChannel) -> String { channel.feedURL(from: feedURL) }

    /// Where Cra keeps, under HKCU\Software\Cra, the channel (the Mac's defaults key) and the version that ran last.
    public static let channelKey = "updateChannel"
    public static let lastRunKey = "lastRunVersion"

    /// The first launch after an update: the version to say "Cra updated!" for (Arc's `updateSummary` card), when
    /// this release is newer than the one that ran last. Nothing on a first install or a release build run again.
    public static func updatedTo(installed: String?, lastRun: String?) -> String? {
        guard let installed, let lastRun, lastRun.compare(installed, options: .numeric) == .orderedAscending else { return nil }
        return installed
    }

    /// The installer's name in the temporary folder.
    public static func installerFileName(version: String) -> String { "Cra-\(version)-Setup.exe" }

    /// What the update card says.
    public static func prompt(installed: String, available: String) -> (title: String, message: String) {
        ("Cra \(available) is available",
         "You have Cra \(installed). Cra closes, updates and opens again with your windows and tabs as they are.")
    }
}
