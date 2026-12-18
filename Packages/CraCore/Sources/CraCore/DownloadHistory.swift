import Foundation
import Observation

/// Finished downloads, newest last, for the list Arc shows when you hover the Library
/// button (its downloads tray). Kept in downloads.json; files deleted since drop out.
/// Downloads still running, and ones that failed or were cancelled, are listed too (`live`,
/// not saved): Arc shows progress and failures there, not in a toast.
///
/// The app keeps one (`DownloadHistory.shared` on the Mac) and draws the list; thumbnails are
/// the app's (Quick Look on the Mac).
@MainActor
@Observable
public final class DownloadHistory {
    /// The rows' types are upstream's `DownloadList` (CraCore), which both lists read.
    public typealias Entry = DownloadList.Entry
    public typealias Live = DownloadList.Live
    public typealias Listed = DownloadList.Listed

    /// Arc lists the four newest downloads, oldest at the top (#1747).
    public static let listLimit = DownloadsTrayPlacement.rows
    /// How many finished downloads downloads.json keeps.
    public static let keep = 200

    public private(set) var entries: [Entry]
    @ObservationIgnored private let file: JSONStore<[Entry]>?
    @ObservationIgnored private let fileExists: (String) -> Bool
    @ObservationIgnored private let loadOrigins: (String) -> [String]
    @ObservationIgnored private var origins: [String: [String]] = [:]

    /// `file` nil keeps nothing on disk (tests); `fileExists` decides which finished downloads
    /// are still listed.
    public init(file: JSONStore<[Entry]>?, fileExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                whereFroms: @escaping (String) -> [String] = { _ in [] }) {
        self.file = file
        self.fileExists = fileExists
        loadOrigins = whereFroms
        entries = file?.load(or: { [] }) ?? []
    }

    public private(set) var live: [Live] = []
    /// Screenshots the system took lately, listed with the downloads in the hover list (ScreenshotWatcher).
    public var screenshots: [Entry] = []
    /// Hide from Cra on a screenshot: it stays off the list and Library ▸ Media.
    @ObservationIgnored public var hideScreenshot: (String) -> Void = { _ in }
    /// When a download last finished, failed or was cancelled, for the Library button.
    @ObservationIgnored public private(set) var lastEnded: Date?

    /// The hover list: newest downloads, oldest first: files still on disk, and running, failed
    /// or cancelled ones. A path shows once, with its newest download: Chromium reuses a name
    /// once its file is gone, and older downloads.json files can hold both.
    public var recent: [Listed] { recent(incognito: false) }

    /// Incognito downloads are shared by private windows for this process session, never saved (#899).
    public func recent(incognito: Bool = false) -> [Listed] {
        DownloadList.tray(entries: entries, live: live, screenshots: screenshots, limit: Self.listLimit, incognito: incognito, fileExists: fileExists)
    }

    /// Library ▸ Downloads: every download, newest first, running ones included (#245).
    public func library(query: String, incognito: Bool = false) -> [Listed] {
        DownloadList.library(entries: entries, live: live, query: query, incognito: incognito, fileExists: fileExists)
    }

    public var hasRunningDownloads: Bool { live.contains(where: \.running) }

    /// The running downloads' combined progress, including paused downloads.
    public var progress: Double? { progress(incognito: false) }

    public func progress(incognito: Bool = false) -> Double? { DownloadList.progress(live.filter { $0.incognito == incognito }) }

    /// Chrome dropped the download from its own list (an extension took it over, #1382): its row goes, a finished
    /// file stays (`DownloadList.removedByChrome`).
    public func removedByChrome(id: UInt32, now: Date = Date()) {
        if live.first(where: { $0.id == id })?.running == true { lastEnded = now }
        live = DownloadList.removedByChrome(id, from: live)
    }

    /// Chromium's report on a download: running ones update their row, a finished one leaves for
    /// `add(path:)`, a failed or cancelled one stays listed for this session.
    public func report(id: UInt32, name: String, path: String, received: Int64, total: Int64, percent: Int,
                       complete: Bool, cancelled: Bool, failed: Bool, paused: Bool = false, incognito: Bool = false, url: String = "",
                       now: Date = Date()) {
        if complete {
            if live.contains(where: { $0.id == id }) { lastEnded = now }
            live.removeAll { $0.id == id }
            return
        }
        if (failed || cancelled), live.first(where: { $0.id == id })?.running ?? true { lastEnded = now }
        var l = live.first { $0.id == id } ?? Live(id: id, name: name, path: path, started: now, received: received, total: total,
                                                    percent: percent, updated: now)
        l.incognito = incognito
        if let host = URL(string: url)?.host, !host.isEmpty { l.host = host }
        if l.sampleAt == .distantPast {
            (l.sampleBytes, l.sampleAt) = (received, now)
        } else if let speed = DownloadRow.speed(fromBytes: l.sampleBytes, at: l.sampleAt, toBytes: received, at: now) {
            l.bytesPerSecond = DownloadRow.smoothed(l.bytesPerSecond, speed)
            (l.sampleBytes, l.sampleAt) = (received, now)
        }
        l.updated = now
        if received != l.received || (paused && !failed && !cancelled) != l.paused { l.moved = now }
        // Chromium drops the name once a download is cancelled: the row keeps the one it had.
        if !name.isEmpty { l.name = name }
        if !path.isEmpty { l.path = path }
        l.received = received
        l.total = total
        l.percent = percent
        l.failed = failed
        l.cancelled = cancelled
        l.paused = paused && !failed && !cancelled
        // A paused download restarts its speed measurement when it resumes.
        if l.paused { (l.bytesPerSecond, l.sampleAt) = (nil, .distantPast) }
        if let i = live.firstIndex(where: { $0.id == id }) { live[i] = l } else { live.append(l) }
    }

    /// Posted with the hidden row (`object`), for the bin over each window's Library button (#1172).
    public static let hidRow = Notification.Name("CraDownloadRowHidden")

    /// Hide from Cra removes the row while leaving the downloaded file in place.
    public func hide(_ row: Listed) {
        defer { NotificationCenter.default.post(name: Self.hidRow, object: row) }
        switch row {
        case .finished(let entry) where isScreenshot(entry):
            screenshots.removeAll { $0.id == entry.id }
            hideScreenshot(entry.path)
        case .finished(let entry):
            entries.removeAll { $0.id == entry.id }
            file?.save(DownloadList.saved(entries))
        case .live(let download):
            live.removeAll { $0.id == download.id }
        }
    }

    /// A row the screenshot feed put there, not a download.
    public func isScreenshot(_ e: Entry) -> Bool { screenshots.contains { $0.id == e.id } }

    /// How a download Chromium went quiet about ended, read from the disk.
    public enum Settled: Equatable, Sendable {
        case complete(size: Int64)
        case cancelled
    }

    /// Chromium stops reporting a download once the tab that started it is gone (the download
    /// carries on, or ends, silently), which left its row "in progress" for good. A running row
    /// among `ids` that hasn't heard from Chromium for 5 s reads the file instead: gone means it
    /// ended, the full size with no .crdownload beside it means it's done. The app reports
    /// each one back as Chromium would have.
    public func settledStalled(among ids: Set<UInt32>, now: Date, fileSize: (String) -> Int64?,
                               chromiumEngine: Bool = false, partialExists: (String) -> Bool) -> [(live: Live, settled: Settled)] {
        live.compactMap { t in
            guard t.running, !t.paused, ids.contains(t.id), !t.path.isEmpty, now.timeIntervalSince(t.updated) > 5,
                  !partialExists(t.path) else { return nil }
            let size = fileSize(t.path)
            guard let ending = DownloadList.quietEnding(total: t.total, partialBesideIt: false, size: size, chromiumEngine: chromiumEngine) else { return nil }
            return ending == .complete ? (t, .complete(size: size ?? 0)) : (t, .cancelled)
        }
    }

    /// Whether any of `ids` is still running (the app's stall check keeps going while one is).
    public func isRunning(anyOf ids: Set<UInt32>) -> Bool {
        live.contains { $0.running && !$0.paused && ids.contains($0.id) }
    }

    @discardableResult
    public func add(path: String, profile: String? = nil, incognito: Bool = false, now: Date = Date()) -> Entry {
        let entry = Entry(path: path, date: now, profile: profile, incognito: incognito)
        // A path can be reused while an older rename still has a publication to reconcile by
        // ID. Keep both history entries; newestPerPath deduplicates only what the lists show.
        entries.append(entry)
        if entries.count > Self.keep { entries.removeFirst(entries.count - Self.keep) }
        origins[path] = nil
        file?.save(DownloadList.saved(entries))
        return entry
    }

    /// File-origin metadata is supplied by the shell (macOS extended attributes), cached by path.
    public func whereFroms(for path: String) -> [String] {
        if let known = origins[path] { return known }
        let read = loadOrigins(path)
        origins[path] = read
        return read
    }

    /// A renamed (or reverted) file keeps its place in the list; `id` picks the entry when two
    /// share a path (Tidy Downloads, upstream #441).
    public func move(from old: String, to new: String, id: UUID? = nil) {
        guard let i = entries.lastIndex(where: { $0.path == old && (id == nil || $0.id == id) }) else { return }
        entries[i].path = new
        file?.save(DownloadList.saved(entries))
    }
}

extension DownloadList.Entry {
    /// A new download's entry.
    public init(path: String, date: Date, profile: String? = nil, incognito: Bool = false) {
        self.init(id: UUID(), path: path, date: date, profile: profile, incognito: incognito)
    }
}

extension DownloadList.Listed {
    /// The line under the name (DownloadRow.subtitle).
    public func subtitle(now: Date) -> String {
        switch self {
        case .finished(let e): return DownloadRow.subtitle(.finished(at: e.date), now: now)
        case .live(let l): return DownloadRow.subtitle(l.row, now: now)
        }
    }
}
