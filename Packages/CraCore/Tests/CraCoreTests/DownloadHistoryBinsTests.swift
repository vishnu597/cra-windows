import CraCore
import Foundation
import Testing

/// Upstream's DownloadHistory changes after bfba9bc7, in the fork's CraCore copy: the bins over the Library buttons
/// wait on one shared check, a paused download holds them, and Hide from Cra keeps a Downloads file off the folder's rows.
@MainActor
struct DownloadHistoryBinsTests {
    private func pause(_ h: DownloadHistory, _ paused: Bool, at now: Date) {
        h.report(id: 1, name: "a", path: "", received: 1, total: 5, percent: 20,
                 complete: false, cancelled: false, failed: false, paused: paused, now: now)
    }

    @Test
    func pausedDownloadsHoldEveryBinWithoutPolling() {
        let clock = ManualScheduler(now: Date(timeIntervalSince1970: 1_800_000_000))
        let h = DownloadHistory(clock: clock)
        var hidden = 0
        pause(h, true, at: clock.now)
        let closed = UUID()
        h.whenBinCanHide(window: closed) { hidden += 1 }
        h.whenBinCanHide(window: UUID()) { hidden += 1 }
        h.cancelBin(window: closed)
        clock.advance(by: 60)
        #expect(hidden == 0 && clock.pendingCount == 0)
        pause(h, false, at: clock.now)
        #expect(clock.pendingCount == 1, "the bins wait on one check")
        h.removedByChrome(id: 1, now: clock.now)
        clock.advance(by: 31)
        #expect(hidden == 1, "only the window still open hides its bin")
    }

    @Test
    func hidingADownloadInDownloadsKeepsItOffTheFolderRows() {
        let h = DownloadHistory(file: nil, fileExists: { _ in true })
        var hiddenPaths: [String] = []
        h.hideFile = { hiddenPaths.append($0) }
        h.downloadsFolder = { "/Users/me/Downloads" }
        let inside = h.add(path: "/Users/me/Downloads/a.zip")
        let elsewhere = h.add(path: "/Users/me/Desktop/b.zip")
        let privately = h.add(path: "/Users/me/Downloads/c.zip", incognito: true)
        h.hide(.finished(inside))
        h.hide(.finished(elsewhere))
        h.hide(.finished(privately))
        #expect(hiddenPaths == ["/Users/me/Downloads/a.zip"])
        #expect(h.entries.isEmpty)
        // The incognito one stays off the folder's rows for this run only.
        h.folder = [DownloadList.Entry(path: "/Users/me/Downloads/c.zip", date: Date())]
        #expect(h.recent().isEmpty)
    }

    @Test
    func aTrashedFolderFileLeavesOnlyItsRow() {
        let h = DownloadHistory(file: nil, fileExists: { _ in true })
        let file = DownloadList.Entry(path: "/Users/me/Downloads/d.pdf", date: Date())
        h.folder = [file]
        #expect(h.isFolderFile(file))
        h.fileTrashed(file)
        #expect(h.folder.isEmpty)
    }
}
