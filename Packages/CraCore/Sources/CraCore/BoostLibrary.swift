import Foundation

/// Every Boost as a store keeps them, and what each change does (the Mac's BoostStore, for any platform's store to
/// hold): the user's own, then Cra's built-in ones (BuiltInBoosts), whose switches alone are kept. A site may have
/// several Boosts of its own, one on at a time (#1857). Each change returns the host whose pages get their boost
/// again, nil when nothing changed; the store saves `saved` and `builtInsOff` after it.
public struct BoostLibrary: Equatable, Sendable {
    public private(set) var boosts: [Boost]

    /// The Boost New Boost made and the site's Boosts it turned off, until its editor closes.
    private var fresh: Fresh?
    private struct Fresh: Equatable, Sendable {
        let id: UUID
        let turnedOff: [UUID]
    }

    /// `saved`: the user's own Boosts as stored; `off`: the built-ins turned off.
    public init(saved: [Boost], off: Set<UUID>) {
        boosts = BuiltInBoosts.merged(saved, off: off)
    }

    /// What the store writes: the user's own Boosts whole, and the built-ins' switches.
    public var saved: [Boost] { BuiltInBoosts.saved(boosts) }
    public var builtInsOff: [UUID] { BuiltInBoosts.off(in: boosts) }

    public func boost(_ id: UUID) -> Boost? { boosts.first { $0.id == id } }

    /// Whether a page can have a boost: a website.
    public static func canBoost(_ url: String) -> Bool { URL(string: url)?.host != nil && url.hasPrefix("http") }

    /// Cra's own Boosts, which keep their switch when another on their site goes on (#1857).
    private static let builtInIDs = Set(BuiltInBoosts.all.map(\.id))

    /// New Boost: a Boost of its own for the site, the one on, named "My Boost", then "My Boost 2"… (#1857). The
    /// site's Boosts it turns off come back on if its editor closes with nothing set (`editorClosed`).
    public mutating func newBoost(for url: String) -> Boost? {
        guard Self.canBoost(url), let host = URL(string: url)?.host else { return nil }
        let b = Boost(host: host, name: Boost.newName(forHost: host, in: boosts))
        let wasOn = boosts.filter { $0.host == b.host && $0.enabled && !BuiltInBoosts.isBuiltIn($0.id) }.map(\.id)
        boosts = Boost.turningOn(b.id, in: boosts + [b], keeping: Self.builtInIDs)
        fresh = Fresh(id: b.id, turnedOff: wasOn)
        return b
    }

    /// A switch (the Site Control Center's row, Library ▸ Boosts): on turns the site's other Boosts off (#1857).
    public mutating func setEnabled(_ id: UUID, _ on: Bool) -> String? {
        guard var b = boost(id) else { return nil }
        if on {
            boosts = Boost.turningOn(id, in: boosts, keeping: Self.builtInIDs)
            return b.host
        }
        b.enabled = false
        return update(b)
    }

    /// The editor closed on `id`: the Boost New Boost made goes again if nothing was set in it, and the site's Boosts
    /// it turned off come back on.
    public mutating func editorClosed(_ id: UUID) -> String? {
        guard let f = fresh, f.id == id else { return nil }
        fresh = nil
        let host = boost(id)?.host
        let kept = Boost.droppingUntouched(id, restoring: f.turnedOff, in: boosts)
        guard kept != boosts else { return nil }
        boosts = kept
        return host
    }

    public mutating func update(_ boost: Boost) -> String? {
        guard let i = boosts.firstIndex(where: { $0.id == boost.id }) else { return nil }
        boosts[i] = boost
        return boost.host
    }

    /// Import once, preserving local edits. Arc scripts stay disabled until explicitly enabled.
    @discardableResult
    public mutating func adopt(_ imported: [Boost]) -> Int {
        let all = ArcBoostsImport.adding(imported, to: boosts)
        let count = all.count - boosts.count
        if count > 0 { boosts = all }
        return count
    }

    /// A Boost from a link or an import: added, or put in place of the one with its id; on, it is the site's one on.
    public mutating func add(_ boost: Boost) -> String {
        if let i = boosts.firstIndex(where: { $0.id == boost.id }) { boosts[i] = boost } else { boosts.append(boost) }
        if boost.enabled && !BuiltInBoosts.isBuiltIn(boost.id) { boosts = Boost.turningOn(boost.id, in: boosts, keeping: Self.builtInIDs) }
        return boost.host
    }

    /// A built-in Boost isn't deleted: Library ▸ Boosts offers Turn Off for it.
    public mutating func delete(_ id: UUID) -> String? {
        let kept = BuiltInBoosts.deleting(id, from: boosts)
        guard kept.count != boosts.count else { return nil }
        let host = boost(id)?.host
        boosts = kept
        return host
    }

    public func menu(for boost: Boost) -> BoostMenu.Actions {
        BoostMenu.actions(for: boost, isNew: fresh?.id == boost.id)
    }

    /// CEF uses the page's real site zoom, while keeping the colour filters in CSS. Previewing a
    /// disabled Boost shows its appearance without changing its saved switch or running its script.
    public func pageStyle(for url: String, previewing: UUID? = nil, zoomsSite: Bool = false) -> (css: String, js: String)? {
        guard let page = Boost.onPage(at: url, from: boosts, previewing: previewing, engineTints: false, zoomsSite: zoomsSite) else { return nil }
        return (page.css, page.js)
    }

    public func siteSize(for url: String, previewing: UUID?) -> Double? {
        BoostZooms.size(of: Boost.showing(on: url, from: boosts, previewing: previewing))
    }
}
