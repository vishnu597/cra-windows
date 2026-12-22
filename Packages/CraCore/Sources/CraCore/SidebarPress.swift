import Foundation

/// What a mouse press on a Windows sidebar row does, by whether it ends as a click or becomes a drag. A press acts at once
/// and a drag takes that back, or it waits and only a release without a drag acts. One or the other: as two optional
/// closures of one call, a folder's undo was taken for its click, and every click closed the folder it had just opened.
@MainActor
public struct SidebarPress {
    private let undo: (() -> Void)?
    private let click: (() -> Void)?

    /// The press has acted already; `undo` puts that back if it becomes a drag.
    public static func acted(undo: (() -> Void)? = nil) -> SidebarPress { SidebarPress(undo: undo, click: nil) }

    /// Nothing happens until the release, and nothing at all if it becomes a drag.
    public static func waits(click: @escaping () -> Void) -> SidebarPress { SidebarPress(undo: nil, click: click) }

    /// Opens or closes a folder in `window` as it is pressed; a drag that starts there leaves it as it was.
    public static func folder(_ id: UUID, store: SidebarStore, window: UUID) -> SidebarPress {
        let open = store.isExpanded(id, window: window)
        store.setExpanded(id, FolderPeek.clickOpens(expanded: open), window: window)
        return acted { store.setExpanded(id, open, window: window) }
    }

    /// Let go without a drag, or pressed with a key.
    public func released() { click?() }

    /// The mouse moved on with the button down.
    public func becameDrag() { undo?() }
}
