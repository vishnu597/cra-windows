import Foundation

/// When the Windows folder preview opens and closes, by where the pointer really is. XAML's enter and exit events only start
/// the wait: a sidebar redrawn under a still pointer enters its new row and may never leave the old one, which kept a
/// preview up after the pointer had gone, and opened one after a Ctrl-click.
public struct FolderPreviewHover: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        case none
        case open(UUID)
        case close
    }

    /// The folder waiting out the open delay, since when.
    private var pending: (id: UUID, since: TimeInterval)?
    /// The folder pressed last, while the pointer stays on it: no preview until it has left, as on the Mac.
    private var quiet: UUID?
    /// Since when the pointer has been off both the open folder and its card.
    private var outsideSince: TimeInterval?

    public init() {}

    public static func == (a: Self, b: Self) -> Bool {
        a.pending?.id == b.pending?.id && a.pending?.since == b.pending?.since && a.quiet == b.quiet && a.outsideSince == b.outsideSince
    }

    /// Something to watch while no card is open.
    public var isWaiting: Bool { pending != nil || quiet != nil }

    /// The pointer came onto a closed folder's row.
    public mutating func entered(_ id: UUID, at now: TimeInterval) {
        guard id != quiet else { return }
        if pending?.id != id { pending = (id, now) }
    }

    /// A press on the folder's row, a click or a pick.
    public mutating func pressed(_ id: UUID) {
        pending = nil
        quiet = id
    }

    /// The card opened or closed. `keepingNext`: a preview another folder has on its way still comes, as the pointer moved
    /// straight there (#743).
    public mutating func reset(keepingNext: Bool = false) {
        if !keepingNext { pending = nil }
        outsideSince = nil
    }

    /// What to do now. `open` is the folder whose card is up, `over` whether the pointer is on a folder's row as drawn now,
    /// and `held` that the pointer is on the card, or typing keeps it.
    public mutating func tick(at now: TimeInterval, open: UUID?, held: Bool, over: (UUID) -> Bool) -> Step {
        if let id = quiet, !over(id) { quiet = nil }
        if let p = pending {
            if !over(p.id) {
                pending = nil
            } else if now - p.since >= FolderPreviewList.openDelay {
                pending = nil
                if p.id != open { return .open(p.id) }
            }
        }
        guard let open else { return .none }
        if held || over(open) {
            outsideSince = nil
        } else if let since = outsideSince {
            if now - since >= FolderPreviewList.closeGrace { return .close }
        } else {
            outsideSince = now
        }
        return .none
    }
}
