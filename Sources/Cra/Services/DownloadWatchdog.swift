import Foundation

/// Only this window's unpaused downloads need stall checks. The rows themselves belong to
/// DownloadHistory: a pause still counts for quit confirmation, the progress ring and the bin.
@MainActor
final class DownloadWatchdog {
    private let history: DownloadHistory
    private let ended: (DownloadList.Live, DownloadList.Ending, Int64) -> Void
    private(set) var ids: Set<UInt32> = []
    private var stuck: Set<UInt32> = []
    private var timer: ScheduledWork?
    private var tornDown = false

    init(history: DownloadHistory, ended: @escaping (DownloadList.Live, DownloadList.Ending, Int64) -> Void) {
        self.history = history
        self.ended = ended
    }

    func tearDown() {
        tornDown = true
        stop()
    }

    private func stop() {
        timer?.cancel()
        timer = nil
    }

    func adopt(_ downloads: [UInt32], from previous: DownloadWatchdog?) {
        guard !tornDown, !downloads.isEmpty else { return }
        previous?.ids.subtract(downloads)
        previous?.refresh()
        ids.formUnion(downloads)
        refresh()
    }

    func report(_ id: UInt32, active: Bool) {
        guard !tornDown else { return }
        ids.insert(id)
        // Progress can arrive many times a second; no need to search the list on every report.
        if active == (timer == nil) { refresh() }
    }

    private func watches(_ row: DownloadList.Live) -> Bool {
        row.running && !row.paused && ids.contains(row.id)
    }

    func refresh() {
        guard !tornDown, history.live.contains(where: watches) else { stop(); return }
        guard timer == nil else { return }
        // The run loop keeps a repeating timer even if the window disappears without teardown.
        var work: ScheduledWork?
        work = history.clock!.every(2) { [weak self] in
            guard let self else { work?.cancel(); return }
            self.check()
        }
        timer = work
    }

    /// Once the tab is gone Chromium can go quiet while the download continues. Only the
    /// finished file counts: a missing file may still be "Unconfirmed <n>.crdownload" (#895).
    private func check() {
        let now = history.clock?.now ?? Date()
        let fm = FileManager.default
        var watching = false
        for t in history.live where watches(t) {
            if now.timeIntervalSince(t.moved) >= DownloadList.stuckAfter, stuck.insert(t.id).inserted {
                CraLog.note("Download \(t.id) stuck for \(Int(DownloadList.stuckAfter)) s: \(t.path.isEmpty ? "no file name yet" : "has its file name"), \(t.received) of \(t.total) bytes")
            }
            if !t.path.isEmpty, now.timeIntervalSince(t.updated) > 5,
               let size = (try? fm.attributesOfItem(atPath: t.path))?[.size] as? Int64,
               let ending = DownloadList.quietEnding(total: t.total, partialBesideIt: fm.fileExists(atPath: t.path + ".crdownload"), size: size) {
                ended(t, ending, size)
            } else {
                watching = true
            }
        }
        if !watching { stop() }
    }
}
