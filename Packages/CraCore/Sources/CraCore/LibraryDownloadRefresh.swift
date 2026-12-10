import Foundation

/// Library ▸ Downloads redrawn as the Mac's LibraryView does it (#1172): the rows named as
/// `ListRefresh` reads them, and the speed a running download's row shows on hover.
public enum LibraryDownloadRefresh {
    /// The list's rows in order, as `ListRefresh.inPlace` names them: a day's header by its title,
    /// a download by its id (a finished one takes its entry's id, so it is another row).
    public static func keys(_ sections: [LibraryList.Section<DownloadList.Listed>]) -> [String?] {
        sections.flatMap { section in ["h:" + section.title] + section.items.map { "d:" + $0.id } }
    }

    /// A running download's speed, Arc's tip off the row ("3 MB/s"); nil for one paused, failed,
    /// cancelled or finished, or before there is a speed to show.
    public static func speedTip(_ listed: DownloadList.Listed) -> String? {
        guard case .live(let live) = listed, case .downloading = live.row else { return nil }
        return DownloadRow.speedText(live.bytesPerSecond)
    }
}
