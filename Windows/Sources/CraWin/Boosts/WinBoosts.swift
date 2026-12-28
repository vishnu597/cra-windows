import CraCore
import Foundation
import Observation

/// Every Boost (Arc's per-site restyles), the Mac's BoostStore on Windows: the user's own in
/// boosts.json in Cra's data folder, Cra's built-in ones' switches in
/// disabled-built-in-boosts.json, the same files as the Mac's. CraCore's BoostLibrary decides what
/// each change does; windows read `library` while they refresh, so a change restyles their pages.
@MainActor
@Observable
final class WinBoosts {
    static let shared = WinBoosts()

    @ObservationIgnored private let file = JSONStore<[Boost]>("boosts.json", in: WinPaths.supportDir)
    @ObservationIgnored private let offFile = JSONStore<[UUID]>("disabled-built-in-boosts.json", in: WinPaths.supportDir)
    private(set) var library: BoostLibrary
    private(set) var previewing: UUID?
    @ObservationIgnored private let zoomFile = JSONStore<BoostZooms>("boost-zooms.json", in: WinPaths.supportDir)
    @ObservationIgnored private var savedZooms = BoostZooms()
    @ObservationIgnored private var privateZooms = BoostZooms()

    private init() {
        library = BoostLibrary(saved: file.load(or: { [] }), off: Set(offFile.load(or: { [] })))
        savedZooms = zoomFile.load(or: { BoostZooms() })
    }

    var boosts: [Boost] { library.boosts }
    func boost(_ id: UUID) -> Boost? { library.boost(id) }

    func newBoost(for url: String) -> Boost? {
        let b = library.newBoost(for: url)
        if let b { save(b.id) }
        return b
    }

    func setEnabled(_ id: UUID, _ on: Bool) {
        if let previewing, library.boost(previewing)?.host == library.boost(id)?.host { self.previewing = nil }
        if library.setEnabled(id, on) != nil { save(id) }
    }

    func editorOpened(_ id: UUID) { previewing = id }

    func editorClosed(_ id: UUID) {
        if previewing == id { previewing = nil }
        if library.editorClosed(id) != nil { save(id) }
    }

    func endPrivateSession() { privateZooms = BoostZooms() }

    func removeProfile(_ name: String) {
        guard savedZooms.sizes[name] != nil else { return }
        savedZooms.forget(profile: name)
        zoomFile.save(savedZooms)
    }

    /// Chromium's zoom is shared by a site's pages. Record a change once, and never replace a
    /// zoom the person picked afterwards when turning a Boost off.
    func needsZoom(_ size: Double?, host: String, profile: String, privatePage: Bool) -> Bool {
        (privatePage ? privateZooms : savedZooms).needsChange(to: size, host: host, profile: profile)
    }

    func applyZoom(_ size: Double?, host: String, profile: String, page: WebPage) {
        guard needsZoom(size, host: host, profile: profile, privatePage: page.isIncognito) else { return }
        let level: Double?
        if page.isIncognito {
            level = privateZooms.change(to: size, host: host, profile: profile, level: page.zoomLevel)
        } else {
            level = savedZooms.change(to: size, host: host, profile: profile, level: page.zoomLevel)
            zoomFile.save(savedZooms)
        }
        if let level { page.zoomLevel = level }
    }
    func update(_ boost: Boost) {
        guard let current = library.boost(boost.id) else { return }
        var edit = boost
        edit.enabled = current.enabled
        if library.update(edit) != nil { save(edit.id) }
    }
    func adopt(_ boosts: [Boost]) -> Int {
        let count = library.adopt(boosts)
        if count > 0 { file.save(library.saved) }
        return count
    }

    func add(_ boost: Boost) { _ = library.add(boost); save(boost.id) }
    func delete(_ id: UUID) { if library.delete(id) != nil { save(id) } }

    /// A built-in's change keeps its switch only; the user's own Boosts are kept whole.
    private func save(_ id: UUID) {
        if BuiltInBoosts.isBuiltIn(id) { offFile.save(library.builtInsOff) } else { file.save(library.saved) }
    }
}
