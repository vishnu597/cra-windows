import CraCore
import Foundation
import Testing

/// Windows' Library ▸ Downloads keeps its rows through a running download's progress, so the
/// hovered row's speed tip shows (#1172), as the Mac's LibraryView does.
struct LibraryDownloadRefreshTests {
    private func live(_ id: UInt32, received: Int64, speed: Double?) -> DownloadList.Live {
        var l = DownloadList.Live(id: id, name: "big.zip", path: "C:\\big.zip", started: Date(timeIntervalSince1970: 1_000),
                                  received: received, total: 10_000_000, percent: Int(received / 100_000), updated: Date(timeIntervalSince1970: 1_000))
        l.bytesPerSecond = speed
        return l
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1172"))
    func progressKeepsTheRowsAndTheSpeedShows() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let before = LibraryList.downloads([.live(live(7, received: 1_000_000, speed: 2_000_000))], now: now)
        let after = LibraryList.downloads([.live(live(7, received: 3_000_000, speed: 3_000_000))], now: now)
        let old = LibraryDownloadRefresh.keys(before), new = LibraryDownloadRefresh.keys(after)
        #expect(new.count == 2 && new.last == "d:live-7")
        #expect(ListRefresh.inPlace(old: old, new: new), "a progress report refreshes the row in place")

        let row = try #require(after.first?.items.first)
        #expect(LibraryDownloadRefresh.speedTip(row) == DownloadRow.speedText(3_000_000))
        #expect(LibraryDownloadRefresh.speedTip(row)?.hasSuffix("/s") == true)

        var paused = live(7, received: 3_000_000, speed: 3_000_000)
        paused.paused = true
        #expect(LibraryDownloadRefresh.speedTip(.live(paused)) == nil)
        #expect(LibraryDownloadRefresh.speedTip(.live(live(8, received: 0, speed: nil))) == nil, "no speed before a second report")

        let another = LibraryList.downloads([.live(live(7, received: 3_000_000, speed: nil)), .live(live(9, received: 0, speed: nil))], now: now)
        #expect(!ListRefresh.inPlace(old: new, new: LibraryDownloadRefresh.keys(another)), "a new download rebuilds the list")
    }
}
