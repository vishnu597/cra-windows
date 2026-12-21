import Foundation

/// What opening a shared boost's link does (SharedBoost: the gallery's Open in Cra button and Share Boost… links), for
/// an app that shows it: the question to ask, and the boost to add on a yes. The words are the Mac's BoostInstall's.
/// Nothing is added without that yes, and a link that doesn't read or has problems only says so.
public struct BoostOffer: Equatable, Sendable {
    public var prompt: DialogPrompt
    /// What the first button adds; nil when the link only has a message to show.
    public var boost: Boost?

    /// Whether `url` is a boost to install. It is then dealt with here, and must not load or open.
    public static func isLink(_ url: String) -> Bool {
        url.lowercased().hasPrefix(SharedBoost.installScheme + ":")
    }

    /// `boosts` are the ones there now: one of the user's own by the same name on the same site is replaced. `enabled`
    /// is Settings' Boosts switch, which adding one turns on.
    public init(link: String, boosts: [Boost], enabled: Bool) {
        guard let shared = SharedBoost.from(link: link) else {
            prompt = DialogPrompt(title: "This Boost Link Doesn’t Work", message: "It may have been cut short when it was copied.")
            return
        }
        let problems = shared.problems
        guard problems.isEmpty else {
            prompt = DialogPrompt(title: "Cra Can’t Add “\(shared.name)”", message: problems.joined(separator: "\n"))
            return
        }
        // A built-in keeps its place: a link that shares its name is added beside it.
        let existing = boosts.first { $0.host == shared.host && $0.name == shared.name && !BuiltInBoosts.isBuiltIn($0.id) }
        var message = shared.about.map { $0 + "\n\n" } ?? ""
        message += "It changes how \(shared.host) looks. No code runs."
        if !enabled { message += " Boosts are turned off; adding this turns them on." }
        if existing != nil { message += "\n\nYou already have a Boost by this name for \(shared.host); this replaces it." }
        prompt = DialogPrompt(title: "Add the “\(shared.name)” Boost to \(shared.host)?", message: message,
                              actions: [DialogAction(existing == nil ? "Add Boost" : "Replace Boost"), .cancel])
        var boost = shared.boost()
        if let existing { boost.id = existing.id }
        self.boost = boost
    }

    /// Share Boost…: the link to copy, nil when there is none, and the toast that says which. A boost's JavaScript never
    /// travels, and the toast says so.
    public static func share(_ boost: Boost) -> (link: String?, toast: String) {
        let shared = SharedBoost(boost)
        guard let link = shared.link else {
            return (nil, shared.isEmpty ? "This Boost Doesn’t Change Anything Yet" : "This Boost Can’t Be Shared")
        }
        return (link, boost.js.isEmpty ? "Copied Boost URL" : "Copied Boost URL, Without Its JavaScript")
    }
}
