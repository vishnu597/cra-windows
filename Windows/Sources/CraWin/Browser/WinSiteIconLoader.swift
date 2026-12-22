import CraCEFWin
import CraCore
import Foundation

/// A site's icon for a row that shows none (Library ▸ Boosts, a site no tab has shown): the Mac's SiteIconLoader.
/// CraCore's SiteIconQueue says which sites and in what order, SiteIcon where the icon is, and
/// WinSiteIconFetch gets it; it is kept with the favicons under the site's key unless an icon got there first.
@MainActor
final class WinSiteIconLoader {
    static let shared = WinSiteIconLoader()
    private var queue = SiteIconQueue()
    private var pumpQueued = false
    private weak var favicons: Favicons?
    private let fetch = WinSiteIconFetch { host in
        guard let lines = cra_host_addresses(host) else { return [] }
        defer { cra_data_free(lines) }
        return String(cString: lines).split(separator: "\n").map(String.init)
    }

    /// Asks for the icon of the row's site when SiteIconQueue says it may, once a launch. It only queues: the fetches
    /// start on a later turn, so a view may call it while it builds its rows.
    func want(_ row: SiteIconQueue.Row, into favicons: Favicons) {
        self.favicons = favicons
        if let key = SiteIconQueue.key(for: row), favicons.has(key) { return }
        guard queue.want(row), !pumpQueued else { return }
        pumpQueued = true
        Task {
            pumpQueued = false
            pump()
        }
    }

    private func pump() {
        while let next = queue.next() {
            Task {
                let png = await fetch.icon(at: next.origin, deadline: .seconds(30), read: Self.png)
                queue.finished(next.host)
                // The engine's icon, or another source's, that arrived meanwhile stays.
                if let png, let favicons, !favicons.has(next.host) { favicons.store(png: png, forKey: next.host) }
                pump()
            }
        }
    }

    /// An icon file's bytes as a PNG at most 64 pixels on its long side (the Mac's FaviconCache.png).
    private nonisolated static let png: @Sendable (Data) -> Data? = { data in
        (SiteIcon.isSVG(data) ? Pixels.svg(data, side: 64) : Pixels.siteIcon(data, fitting: 64))?.png
    }
}
