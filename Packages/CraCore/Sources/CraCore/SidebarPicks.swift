import Foundation
import Observation

/// One window's rows picked with Ctrl- or Shift-click, for the Windows sidebar (the Mac keeps them in SidebarUIState):
/// SidebarRowPicks' rules on the store's rows, and when the picks end (PicksAfterOpen, #1931).
@MainActor
@Observable
public final class SidebarPicks {
    public private(set) var ids: Set<UUID> = []
    /// Where the next Shift-click range starts.
    @ObservationIgnored public private(set) var anchor: UUID?
    /// The open tab and the space shown at the last pick.
    @ObservationIgnored private var openWhenPicked: UUID?
    @ObservationIgnored private var space: UUID?
    @ObservationIgnored private let store: SidebarStore
    @ObservationIgnored private let windowID: UUID

    public init(store: SidebarStore, windowID: UUID) {
        self.store = store
        self.windowID = windowID
    }

    /// The picks as they are, for `restore`.
    public var state: SidebarRowPicks.State { .init(picks: ids, anchor: anchor) }

    /// Ctrl-click toggles a tab or folder; Shift-click (`range`) picks the run of rows up to it.
    public func pick(_ id: UUID, range: Bool) {
        let shown = store.focusedSpaceID(window: windowID), open = store.selectedTabID(window: windowID)
        restore(SidebarRowPicks.click(id, range: range, rows: store.pickableRows(in: shown, window: windowID), state: state, open: open))
    }

    /// Puts picks back: the ones before a press that became a drag, or those Ctrl+Shift+T reopened (ReopenClosedPicks).
    public func restore(_ state: SidebarRowPicks.State) {
        if state.picks != ids { ids = state.picks }
        anchor = state.anchor
        openWhenPicked = store.selectedTabID(window: windowID)
        space = store.focusedSpaceID(window: windowID)
    }

    public func clear(anchor: UUID? = nil) {
        if !ids.isEmpty { ids = [] }
        self.anchor = anchor
    }

    /// Lets one row go (its ✕ closed it).
    public func remove(_ id: UUID) {
        if ids.contains(id) { ids.remove(id) }
    }

    /// The rows an action on this row takes: every pick in sidebar order, a row inside a picked folder going with its
    /// folder, when the row is one of several picks; otherwise just the row.
    public func group(for id: UUID) -> [UUID] {
        guard ids.count > 1, ids.contains(id) else { return [id] }
        let shown = store.spaceID(ofItem: id) ?? store.focusedSpaceID(window: windowID)
        return SidebarRowPicks.acted(ids, order: store.pickableRows(in: shown, window: windowID).map(\.id), folders: store.folderChain(of:))
    }

    /// The tab a drag of `id` puts on the page: the pressed tab alone, also when it is one of several picks, since the
    /// Mac's drag carries only that row (PageSplitDrop). None for a folder or a split.
    public func pageTab(dragging id: UUID) -> UUID? { store.item(id)?.isTab == true ? id : nil }

    /// The menu on `id` is the picks' (PickedTabsMenu).
    public func showsPickedMenu(on id: UUID) -> Bool { ids.count > 1 && ids.contains(id) }

    /// Before the sidebar draws: another tab opened since the last pick ends the picks, and so does another space, unless a
    /// drag carries them (`dragging`; resting on a space's icon shows that space and its open tab). A pick that is gone is let go.
    public func sync(dragging: Bool) {
        guard !ids.isEmpty else { return }
        if !dragging {
            let open = store.selectedTabID(window: windowID)
            if !PicksAfterOpen.stay(picks: ids, open: open, openWhenPicked: openWhenPicked) { return clear(anchor: open) }
            if space != store.focusedSpaceID(window: windowID) { return clear() }
        }
        let left = ids.filter { store.item($0) != nil }
        if left.count != ids.count { ids = left }
    }

    /// What Ctrl+W closes, the open tab last so closing it doesn't hop through tabs about to close: the picked tabs (picked
    /// folders stay, #1972), or the open tab with none picked.
    public func tabsToClose() -> [UUID] {
        let open = store.selectedTabID(window: windowID)
        let picked = store.pickableRows(in: store.focusedSpaceID(window: windowID), window: windowID).map(\.id)
            .filter { ids.contains($0) && store.item($0)?.isTab == true }
        guard !picked.isEmpty else { return open.map { [$0] } ?? [] }
        return picked.filter { $0 != open } + picked.filter { $0 == open }
    }
}
