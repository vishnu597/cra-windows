import Foundation

/// Zen's favicons from its favicons.sqlite, attached to an import as the Mac's ImportFavicons does
/// (`ZenImporter`): each tab's host gets the largest icon the browser kept, written as a file
/// under a temporary folder, where `SidebarStore.apply` copies it into Cra's favicon cache. The
/// Mac decodes the bytes with NSImage and redraws them as a 64 px PNG; Windows' decoder (WIC)
/// reads Firefox's PNG bytes as they are but can't draw an SVG, so it asks for bitmaps only.
public enum FirefoxFavicons {
    /// The file beside places.sqlite.
    public static let fileName = "favicons.sqlite"

    /// The width Firefox stores an SVG icon with (UINT16_MAX).
    public static let svgWidth = 65535

    /// The favicon cache's key for a page: its lowercased host.
    public static func host(_ url: String) -> String? {
        URL(string: url)?.host.flatMap { $0.isEmpty ? nil : $0.lowercased() }
    }

    /// The host itself and its www. counterpart; sibling subdomains never share an icon.
    public static func names(of host: String) -> [String] {
        [host, host.hasPrefix("www.") ? String(host.dropFirst(4)) : "www." + host]
    }

    /// HTTP and HTTPS pages share their host's icon, regardless of the port.
    public static func webHost(_ page: String) -> String? {
        guard let scheme = URL(string: page)?.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return host(page)
    }

    /// The largest icon per host, in one pass over pages (page_url has no index), then one
    /// lookup for their bytes. Only the chosen icons' bytes are loaded, as on the Mac.
    public static func read(hosts: [String], bitmapsOnly: Bool, rows: (String) -> [[String: Any]]) -> [String: Data] {
        guard !hosts.isEmpty else { return [:] }
        var wanted: [String: [String]] = [:]
        for host in hosts { for name in names(of: host) { wanted[name, default: []].append(host) } }
        var best: [String: (icon: Int64, width: Int64)] = [:]
        for row in rows("SELECT p.page_url, i.id, i.width FROM moz_pages_w_icons p JOIN moz_icons_to_pages ip ON ip.page_id = p.id JOIN moz_icons i ON i.id = ip.icon_id") {
            guard let page = row["page_url"] as? String, let icon = row["id"] as? Int64, let width = row["width"] as? Int64,
                  !bitmapsOnly || width < Int64(svgWidth), let owners = webHost(page).flatMap({ wanted[$0] }) else { continue }
            for host in owners where width > best[host]?.width ?? -1 { best[host] = (icon, width) }
        }
        guard !best.isEmpty else { return [:] }
        let ids = Set(best.values.map(\.icon)).sorted().map(String.init).joined(separator: ",")
        var images: [Int64: Data] = [:]
        for row in rows("SELECT id, data FROM moz_icons WHERE id IN (\(ids))") {
            if let id = row["id"] as? Int64, let data = row["data"] as? Data, !data.isEmpty { images[id] = data }
        }
        return best.compactMapValues { images[$0.icon] }
    }

    /// Every tab's host in the spaces (favorites, pinned and Today, inside folders too), once each, sorted.
    public static func hosts(in spaces: [ImportedSpace]) -> [String] {
        func hosts(_ items: [ImportedItem]) -> [String] {
            items.flatMap { $0.isFolder ? hosts($0.children) : [$0.url.flatMap(host)].compactMap { $0 } }
        }
        return Set(spaces.flatMap { hosts($0.favorites) + hosts($0.pinned) + hosts($0.today) }).sorted()
    }

    /// Each host's icon (the `data` of `rows(query)`) written into `folder` as it came; the files by
    /// host. Hosts without an icon are left out, and the folder is made only when one has.
    public static func write(hosts: [String], into folder: URL, bitmapsOnly: Bool,
                             rows: (String) -> [[String: Any]]) -> [String: String] {
        let icons = read(hosts: hosts, bitmapsOnly: bitmapsOnly, rows: rows)
        // Plans may coexist before apply copies their files; a later import must not overwrite one.
        let folder = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var files: [String: String] = [:]
        var madeFolder = false
        for host in hosts {
            guard let data = icons[host] else { continue }
            if !madeFolder {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                madeFolder = true
            }
            let file = folder.appendingPathComponent("\(files.count).png")
            if (try? data.write(to: file, options: .atomic)) != nil { files[host] = file.path }
        }
        return files
    }

    /// Sets each tab's `faviconPath` to its host's file, keeping the one it had when there's none.
    public static func attach(_ files: [String: String], to spaces: inout [ImportedSpace]) {
        guard !files.isEmpty else { return }
        func withIcons(_ items: [ImportedItem]) -> [ImportedItem] {
            items.map {
                var it = $0
                it.children = withIcons(it.children)
                if it.faviconPath == nil { it.faviconPath = it.url.flatMap(host).flatMap { files[$0] } }
                return it
            }
        }
        for i in spaces.indices {
            spaces[i].favorites = withIcons(spaces[i].favorites)
            spaces[i].pinned = withIcons(spaces[i].pinned)
            spaces[i].today = withIcons(spaces[i].today)
        }
    }
}
