import AppKit

// Firefox (and Zen's bookmarks and favicons, see ZenImporter): bookmarks from places.sqlite and
// open tabs from the session store (mozLz4), read by CraCore's FirefoxImport. Saved logins come in only through
// Firefox's own export (about:logins ▸ Export Passwords…), read with
// PasswordCSV like Safari's exported Passwords.csv.

enum FirefoxImporter {
    /// The default profile from profiles.ini (CraCore's FirefoxImport, shared with Windows).
    static func defaultProfile(root: URL) -> URL? { FirefoxImport.defaultProfile(root: root) }

    static func plan(browser: String, root: URL) throws -> ImportPlan {
        guard let profile = defaultProfile(root: root) else { throw ImportError.notFound(browser) }
        var skipped: [ImportSkip] = []
        let marks = bookmarks(profile: profile, skip: { skipped.append($0) })
        let tabs = FirefoxImport.session(profile: profile, skip: { skipped.append($0) })
            .map { FirefoxImport.openTabs(session: $0, skip: { skipped.append($0) }) } ?? []
        var plan = FirefoxImport.plan(browser: browser, bookmarks: marks, openTabs: tabs, skipped: skipped)
        ImportFavicons.attach(to: &plan, folder: "cra-firefox-favicons", from: ImportSource.Kind.firefox.iconStores(dataDir: root))
        return plan
    }

    /// The toolbar's bookmarks, then the menu and unsorted bookmarks as folders. `skip` hears of each
    /// bookmark left out.
    static func bookmarks(profile: URL, skip: (ImportSkip) -> Void = { _ in }) -> [ImportedItem] {
        SQLiteSnapshot(copying: profile.appendingPathComponent("places.sqlite"))
            .map { FirefoxImport.bookmarks(rows: $0.rows(FirefoxImport.bookmarksQuery), skip: skip) } ?? []
    }

    /// The current tab of every open window (CraCore's FirefoxImport). `skip` hears of each tab left out,
    /// or of a session store that could not be read.
    static func openTabs(profile: URL, skip: (ImportSkip) -> Void = { _ in }) -> [ImportedItem] {
        FirefoxImport.session(profile: profile, skip: skip).map { FirefoxImport.openTabs(session: $0, skip: skip) } ?? []
    }

    /// The largest icon per host from favicons.sqlite, read in one pass over its pages, which have no
    /// index on page_url.
    static func favicons(root: URL, hosts: [String]) -> [String: Data] {
        guard let profile = defaultProfile(root: root),
              let db = SQLiteSnapshot(copying: profile.appendingPathComponent("favicons.sqlite")) else { return [:] }
        return FirefoxFavicons.read(hosts: hosts, bitmapsOnly: false, rows: db.rows)
    }

    /// The addresses typed in the default profile's address bar, most typed first (#1341), and the pages visited in
    /// it, visited last first (#1761); none when it has no places.sqlite or one Cra can't read.
    static func history(root: URL) -> (typed: [ImportedTypedHistory.Row], visited: [ImportedTypedHistory.Row]) {
        guard let profile = defaultProfile(root: root),
              let db = SQLiteSnapshot(copying: profile.appendingPathComponent("places.sqlite")),
              db.columns(of: "moz_places").isSuperset(of: ["id", "url", "title", "visit_count", "hidden", "typed", "last_visit_date"]),
              db.columns(of: "moz_historyvisits").isSuperset(of: ["place_id", "visit_type"]) else { return ([], []) }
        return (db.rows(ImportedTypedHistory.firefoxQuery).compactMap(ImportedTypedHistory.firefoxRow),
                db.rows(ImportedVisitHistory.firefoxQuery).compactMap(ImportedTypedHistory.firefoxRow))
    }

    /// Every page visited in the default profile, from a copy of its places.sqlite, into `file` (WholeHistoryImport, #1726).
    static func copyWholeHistory(root: URL, to file: URL) -> Bool {
        guard let profile = defaultProfile(root: root),
              let db = SQLiteSnapshot(copying: profile.appendingPathComponent("places.sqlite")),
              db.columns(of: "moz_places").isSuperset(of: ["id", "url", "title", "visit_count", "hidden", "last_visit_date"]),
              db.columns(of: "moz_historyvisits").isSuperset(of: ["place_id", "visit_type"]) else { return false }
        return db.copy(into: file, WholeHistoryImport.copyFirefox(into:))
    }

    static func topSites(root: URL, limit: Int) -> [TopSite] {
        guard let profile = defaultProfile(root: root),
              let db = SQLiteSnapshot(copying: profile.appendingPathComponent("places.sqlite")) else { return [] }
        var byHost: [String: TopSite] = [:]
        for r in db.rows("SELECT url, title, visit_count FROM moz_places WHERE hidden = 0 AND visit_count > 0 ORDER BY frecency DESC LIMIT 400") {
            guard let u = r["url"] as? String, let site = TopSite(url: u, title: r["title"] as? String ?? "", visits: Int(r["visit_count"] as? Int64 ?? 0)) else { continue }
            byHost[site.host, default: TopSite(host: site.host, url: site.url, title: site.title, visits: 0)].visits += site.visits
        }
        return Array(byHost.values.sorted { $0.visits > $1.visits }.prefix(limit))
    }
}

/// Exported password files: Firefox (url, username, password, httpRealm, …) and Safari
/// (Title, URL, Username, Password, Notes, OTPAuth). Columns are found by name.
enum PasswordCSV {
    static func logins(in text: String) -> [ImportedLogin] {
        var rows = parse(text)
        guard !rows.isEmpty else { return [] }
        let header = rows.removeFirst().map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        guard let urlCol = header.firstIndex(where: { $0 == "url" || $0 == "origin" }),
              let userCol = header.firstIndex(where: { $0 == "username" || $0 == "login" }),
              let passCol = header.firstIndex(of: "password") else { return [] }
        // Firefox's: filled for a password that belongs to the browser's own sign-in box (#2492).
        let realmCol = header.firstIndex(of: "httprealm")
        return rows.compactMap { r in
            guard r.count > max(urlCol, userCol, passCol) else { return nil }
            let realm = realmCol.flatMap { $0 < r.count ? r[$0] : nil } ?? ""
            return ImportedLogin(url: r[urlCol], username: r[userCol], password: r[passCol], httpRealm: realm)
        }
    }

    /// RFC 4180: quoted fields may hold commas, quotes ("") and newlines.
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false
        var it = Array(text.unicodeScalars).makeIterator()
        var pending: Unicode.Scalar?
        while let c = pending ?? it.next() {
            pending = nil
            if quoted {
                if c == "\"" {
                    if let n = it.next() { if n == "\"" { field.unicodeScalars.append("\"") } else { quoted = false; pending = n } }
                    else { quoted = false }
                } else { field.unicodeScalars.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," { row.append(field); field = "" }
            else if c == "\n" || c == "\r" {
                if c == "\r", let n = it.next(), n != "\n" { pending = n }
                row.append(field); field = ""
                if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
                row = []
            } else { field.unicodeScalars.append(c) }
        }
        row.append(field)
        if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
        return rows
    }
}
