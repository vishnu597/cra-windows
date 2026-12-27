import Foundation

public extension PageElsewhere {
    /// What a window does with a tab it shows, for a shell that moves one live page between its windows (Windows): the
    /// card over a blurred stand-in, the page taken from the window that holds it, or its own page (kept, or made when
    /// no window has one).
    enum Part: Equatable, Sendable {
        case standIn
        case take(from: UUID)
        case own
    }

    static func part(in window: UUID, windows: [Window], activeWindow: UUID?) -> Part {
        if blurs(in: window, windows: windows, activeWindow: activeWindow) { return .standIn }
        if windows.contains(where: { $0.id == window && $0.holdsPage }) { return .own }
        return windows.first(where: { $0.id != window && $0.holdsPage }).map { .take(from: $0.id) } ?? .own
    }

    /// The stand-in's card, as the Mac's (ElsewhereStandIn, #1499).
    static var cardTitle: String { L10n.tr("Open in another window") }
    static var cardMessage: String { L10n.tr("A page shows in one window at a time. Click here to see it in this window.") }
    static var cardButton: String { L10n.tr("Show Here") }
}
