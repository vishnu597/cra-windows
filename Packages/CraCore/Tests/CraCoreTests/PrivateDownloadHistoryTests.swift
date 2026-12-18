import CraCore
import Foundation
import Testing

/// The shared history seam used by Windows callbacks, watchdog, tray and Library (#899).
@MainActor
struct PrivateDownloadHistoryTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/899"))
    func mixedDownloadStatesStayInTheirSessionListsAndProgress() {
        let history = DownloadHistory(file: nil, fileExists: { _ in true })
        for incognito in [false, true] {
            let prefix = incognito ? "private" : "normal"
            let base: UInt32 = incognito ? 10 : 0
            for offset in 1...4 {
                history.report(id: base + UInt32(offset), name: "\(prefix)-\(offset).bin", path: "/d/\(prefix)-\(offset).bin",
                               received: incognito ? 80 : 20, total: 100, percent: incognito ? 80 : 20,
                               complete: false, cancelled: offset == 4, failed: offset == 3, paused: offset == 2,
                               incognito: incognito, now: t0.addingTimeInterval(Double(offset)))
            }
            history.report(id: base + 5, name: "\(prefix)-5.bin", path: "/d/\(prefix)-5.bin", received: 100,
                           total: 100, percent: 100, complete: true, cancelled: false, failed: false,
                           incognito: incognito, now: t0.addingTimeInterval(5))
            history.add(path: "/d/\(prefix)-5.bin", incognito: incognito, now: t0.addingTimeInterval(5))
            let expected = (1...5).map { "\(prefix)-\($0).bin" }
            // The tray lists DownloadsTrayPlacement.rows (4 since upstream sync #47), the newest ones.
            #expect(history.recent(incognito: incognito).map(\.name) == Array(expected.suffix(DownloadHistory.listLimit)))
            #expect(history.library(query: "", incognito: incognito).map(\.name) == Array(expected.reversed()))
            #expect(history.library(query: "other-session", incognito: incognito).isEmpty)
        }
        #expect(history.live.count == 8)
        #expect(history.recent == history.recent(incognito: false))
        #expect(history.progress == 0.2)
        #expect(history.progress(incognito: true) == 0.8, "paused progress belongs only to its original privacy context")
        #expect(history.hasRunningDownloads, "quit protection still covers both privacy contexts")
        #expect(history.library(query: "private", incognito: false).isEmpty)
        #expect(history.library(query: "normal", incognito: true).isEmpty)
        let privateLive = history.live.filter { $0.incognito }
        var normalBadge = DownloadBadge(), privateBadge = DownloadBadge()
        normalBadge.update(history.live.filter { !$0.incognito }, now: t0.addingTimeInterval(5))
        privateBadge.update(privateLive, now: t0.addingTimeInterval(5))
        #expect(normalBadge.look == .running(0.2))
        #expect(privateBadge.look == .running(0.8))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/899"))
    func aWatchdogRetainsTheSourcePrivacyAfterTheTabIsGone() throws {
        let history = DownloadHistory(file: nil, fileExists: { _ in true })
        for (id, incognito) in [(UInt32(1), false), (2, true), (3, true)] {
            history.report(id: id, name: "\(id).bin", path: "/d/\(id).bin", received: 20, total: 100, percent: 20,
                           complete: false, cancelled: false, failed: false, incognito: incognito, now: t0)
        }
        let settled = history.settledStalled(among: [1, 2, 3], now: t0.addingTimeInterval(6),
                                             fileSize: { $0 == "/d/3.bin" ? nil : 100 }, partialExists: { _ in false })
        #expect(settled.map { $0.live.incognito } == [false, true, true])
        for (live, outcome) in settled {
            let complete = outcome == .complete(size: 100)
            history.report(id: live.id, name: live.name, path: live.path, received: complete ? 100 : 0,
                           total: live.total, percent: complete ? 100 : live.percent, complete: complete,
                           cancelled: !complete, failed: false, incognito: live.incognito, now: t0.addingTimeInterval(6))
            if complete { history.add(path: live.path, incognito: live.incognito, now: t0.addingTimeInterval(6)) }
        }
        #expect(history.recent.map(\.name) == ["1.bin"])
        #expect(Set(history.recent(incognito: true).map(\.name)) == ["2.bin", "3.bin"])
        let cancelled = try #require(history.live.first)
        #expect(cancelled.id == 3 && cancelled.incognito && cancelled.cancelled)
        #expect(!history.hasRunningDownloads)
        #expect(history.progress == nil && history.progress(incognito: true) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/899"))
    func privateRowsNeverReachJSONOrBackupAndRelaunchLeavesTheirFiles() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("cra-download-context-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let store = JSONStore<[DownloadHistory.Entry]>("downloads.json", in: dir)
        let history = DownloadHistory(file: store)
        let normal = dir.appendingPathComponent("normal.bin").path
        let secret = dir.appendingPathComponent("private-secret.bin").path
        let hidden = dir.appendingPathComponent("private-hidden.bin").path
        for path in [normal, secret, hidden] { try Data([1, 2, 3]).write(to: URL(fileURLWithPath: path)) }
        func flushAndInspect() throws {
            store.flush()
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            for url in [store.url, store.url.appendingPathExtension("bak")] where fm.fileExists(atPath: url.path) {
                let data = try Data(contentsOf: url)
                #expect(!String(decoding: data, as: UTF8.self).contains("private-"), "private paths must never reach JSON or its backup")
                #expect(try decoder.decode([DownloadHistory.Entry].self, from: data).allSatisfy { !$0.path.contains("private-") })
            }
        }
        let normalEntry = history.add(path: normal, now: t0)
        try flushAndInspect()
        let privateEntry = history.add(path: secret, incognito: true, now: t0)
        try flushAndInspect()
        let hiddenEntry = history.add(path: hidden, incognito: true, now: t0)
        try flushAndInspect()
        history.hide(.finished(hiddenEntry))
        try flushAndInspect()
        let movedSecret = dir.appendingPathComponent("private-renamed.bin").path
        try fm.moveItem(atPath: secret, toPath: movedSecret)
        history.move(from: secret, to: movedSecret, id: privateEntry.id)
        try flushAndInspect()
        let movedNormal = dir.appendingPathComponent("normal-renamed.bin").path
        try fm.moveItem(atPath: normal, toPath: movedNormal)
        history.move(from: normal, to: movedNormal, id: normalEntry.id)
        try flushAndInspect()
        history.report(id: 90, name: "private-running.bin", path: "", received: 1, total: 10, percent: 10,
                       complete: false, cancelled: false, failed: false, incognito: true, now: t0)
        #expect(history.library(query: "", incognito: true).count == 2, "private rows are session-wide in the shared history")
        #expect(fm.fileExists(atPath: store.url.appendingPathExtension("bak").path))
        let relaunched = DownloadHistory(file: JSONStore("downloads.json", in: dir))
        #expect(relaunched.entries.map(\.path) == [movedNormal])
        #expect(relaunched.library(query: "", incognito: true).isEmpty && relaunched.live.isEmpty)
        #expect(fm.fileExists(atPath: movedSecret) && fm.fileExists(atPath: hidden), "hiding or relaunching leaves downloaded files on disk")
    }
}
