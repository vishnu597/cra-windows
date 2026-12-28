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

    private init() {
        library = BoostLibrary(saved: file.load(or: { [] }), off: Set(offFile.load(or: { [] })))
    }

    var boosts: [Boost] { library.boosts }
    func boost(_ id: UUID) -> Boost? { library.boost(id) }

    func newBoost(for url: String) -> Boost? {
        let b = library.newBoost(for: url)
        if let b { save(b.id) }
        return b
    }

    func setEnabled(_ id: UUID, _ on: Bool) { if library.setEnabled(id, on) != nil { save(id) } }
    func editorClosed(_ id: UUID) { if library.editorClosed(id) != nil { save(id) } }
    func update(_ boost: Boost) { if library.update(boost) != nil { save(boost.id) } }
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
