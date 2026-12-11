import CraCore
import Foundation
import Observation

/// Which tabs have a live page in some browser window (the Mac's SidebarUIState.awakeTabIDs): a tab
/// whose page was never made since launch, or was closed by tab sleeping or Unload Tab, has none. The
/// sidebar reads it for the faded rows ("Fade pinned tabs that aren’t loaded", UnloadedTabFade) and the
/// tab menu's Unload Tab (TabUnload.isEnabled). Each window reports its pages as they change.
@Observable
@MainActor
final class LoadedPages {
    static let shared = LoadedPages()

    private var byWindow: [UUID: Set<UUID>] = [:]
    /// The same, read without the sidebar observing it (a menu row's state, decided as the menu is made).
    @ObservationIgnored private var snapshot: [UUID: Set<UUID>] = [:]

    /// Window `window`'s pages are now `ids` (empty when it closes).
    func set(_ ids: Set<UUID>, window: UUID) {
        guard snapshot[window] ?? [] != ids else { return }
        snapshot[window] = ids.isEmpty ? nil : ids
        byWindow = snapshot
    }

    /// Whether tab `id` has a live page in any window; read inside the sidebar's build, it redraws when that changes.
    func isAwake(_ id: UUID) -> Bool { byWindow.values.contains { $0.contains(id) } }

    /// `isAwake` without observing.
    func isAwakeNow(_ id: UUID) -> Bool { snapshot.values.contains { $0.contains(id) } }
}
