import Foundation

/// Arc's question before Delete Space… (the Mac's AppDelegate.confirmDeleteSpace): the last space
/// can't go, one with tabs or folders asks first because they are archived, and an empty one goes at once.
public struct SpaceDeleteConfirmation: Equatable, Sendable {
    public var title: String
    public var message: String?
    /// False for the last space: the dialog only says so, with no Delete.
    public var canDelete: Bool

    public init(title: String, message: String?, canDelete: Bool) {
        self.title = title
        self.message = message
        self.canDelete = canDelete
    }

    /// The dialog's buttons: Delete (red) and Cancel, or only OK for the last space.
    public var actions: [DialogAction] {
        canDelete ? [DialogAction(L10n.tr("Delete"), role: .destructive), .cancel] : [DialogAction(L10n.tr("OK"))]
    }

    /// Whether the button picked (its index in `actions`, nil for none) deletes the space.
    public func deletes(picked: Int?) -> Bool { canDelete && picked == 0 }

    /// What to ask before deleting space `id` of `store`; nil when it goes without asking, being empty (SpaceDeletion,
    /// #1944).
    @MainActor
    public static func prompt(deleting id: UUID, in store: SidebarStore) -> SpaceDeleteConfirmation? {
        guard let space = store.space(id) else { return nil }
        if store.spaceOrder.count > 1 {
            let count = { (container: UUID) in store.item(container)?.children.count ?? 0 }
            guard SpaceDeletion.asksFirst(pinned: count(space.pinnedContainerID), today: count(space.todayContainerID),
                                          favorites: count(space.favoritesContainerID),
                                          sharedFavorites: store.settings.sharedFavorites) else { return nil }
        }
        return prompt(title: space.title, spaceCount: store.spaceOrder.count)
    }

    /// What to ask before deleting the space named `title`, with `spaceCount` spaces in all.
    public static func prompt(title: String, spaceCount: Int) -> SpaceDeleteConfirmation {
        guard spaceCount > 1 else { return .init(title: "You need at least one space.", message: nil, canDelete: false) }
        return .init(title: "Delete your “\(title)” Space?", message: "This will archive all the tabs and folders inside it.", canDelete: true)
    }
}
