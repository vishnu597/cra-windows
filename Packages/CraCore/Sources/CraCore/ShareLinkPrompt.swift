import Foundation

/// Arc's warning before a share link is made (Share Folder…, Share N Items…, Share Split View…; #356, #357, #600), word
/// for word as the Mac's AppDialog.shareLink, for an app that draws the card itself.
public enum ShareLinkPrompt {
    /// The preference "Never show me this again." sets (the Mac's SidebarMenus.skipsShareWarningKey).
    public static let skipsWarningKey = "skipsShareLinkWarning"

    /// `kind` is what is shared: "Folder" (picked tabs too), "Group" on cards, or "Split View".
    public static func warning(kind: String) -> DialogPrompt {
        DialogPrompt(title: L10n.tr("Send this \(kind) to anyone, on any browser."),
                     message: L10n.tr("Anyone with this link can view your \(kind). Viewers won’t receive future updates and this permalink cannot be deleted."),
                     actions: [DialogAction(L10n.tr("Copy Link to \(kind)")), .cancel], suppressionTitle: L10n.tr("Never show me this again."))
    }

    /// The toast once the link is copied: Arc's "Copied Folder URL", also for a split; on cards "Copied Group URL".
    public static func toast(kind: String) -> String { "Copied \(kind == "Split View" ? "Folder" : kind) URL" }
}
