import Foundation

public struct DialogAction: Equatable, Sendable {
    public enum Role: Sendable { case primary, secondary, destructive, cancel }

    public let title: String
    public let role: Role

    public init(_ title: String, role: Role = .primary) {
        self.title = title
        self.role = role
    }

    public static let cancel = DialogAction(L10n.tr("Cancel"), role: .cancel)
}

public struct DialogActions: Equatable, Sendable {
    public let buttons: [DialogAction]

    /// Return presses nothing: the default action takes a click. For a question that comes up on its own while the user
    /// may be typing, and whose yes gives a lot away (a tool asking to debug Cra, #2427).
    public let needsClick: Bool

    public init(_ buttons: [DialogAction], needsClick: Bool = false) {
        precondition(!buttons.isEmpty, "A dialog needs at least one button")
        self.buttons = buttons
        self.needsClick = needsClick
    }

    public var defaultIndex: Int? {
        buttons.firstIndex { $0.role == .primary || $0.role == .destructive }
    }

    public var cancelIndex: Int? {
        buttons.firstIndex { $0.role == .cancel } ?? (buttons.count == 1 ? 0 : nil)
    }

    public var displayOrder: [Int] {
        let others = buttons.indices.reversed().filter { $0 != defaultIndex }
        return others + (defaultIndex.map { [$0] } ?? [])
    }

    /// Buttons at the card's left edge: secondary choices such as Arc's "Quit, and don’t ask again".
    public var leadingOrder: [Int] { displayOrder.filter { buttons[$0].role == .secondary } }

    /// Buttons at the card's right edge, the default last.
    public var trailingOrder: [Int] { displayOrder.filter { buttons[$0].role != .secondary } }

    public func key(at index: Int) -> String {
        if index == defaultIndex { return needsClick ? "" : "↩" }
        return index == cancelIndex ? "ESC" : ""
    }

    public enum KeyOutcome: Equatable, Sendable {
        /// The button at this index is pressed.
        case press(Int)
        /// The key is the dialog's, but it has no button for it.
        case swallow
    }

    /// What a key press does before the dialog's field sees it: Return or Enter presses the default button and Esc
    /// the cancel button, with none of ⇧⌃⌥⌘ held. `hasMarkedText`: the field holds an input method's unfinished
    /// text (a word in kana before it is converted). That Return commits the word and that Esc cancels it, as in
    /// any text field, so the dialog leaves the key to the field. nil: the key goes on to the field.
    public func keyOutcome(keyCode: UInt16, modifiers: UInt, hasMarkedText: Bool) -> KeyOutcome? {
        guard !hasMarkedText, KeyChord.Modifiers(rawValue: modifiers).isDisjoint(with: [.shift, .control, .option, .command]) else { return nil }
        switch keyCode {
        case 36, 76: return needsClick ? .swallow : defaultIndex.map(KeyOutcome.press) ?? .swallow
        case 53: return cancelIndex.map(KeyOutcome.press) ?? .swallow
        default: return nil
        }
    }

    /// `held`: the default action is off for now, as Add Extension is for the install sheet's first half second (#998).
    public func isEnabled(at index: Int, input: String?, requiresInput: Bool, held: Bool = false) -> Bool {
        index != defaultIndex || !held && (!requiresInput || !(input ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}

/// The colours of Arc's dialog-sheet buttons (the Mac's DialogButton, captured from Arc 1.172.1's
/// Quit and Delete Space sheets), as hex for an app without SwiftUI to draw: Windows' card.
public struct DialogButtonColors: Equatable, Sendable {
    public enum Style: Equatable, Sendable { case secondary, primary, accent, destructive }

    public let fill: String
    /// The 1 pt rim, nil for none.
    public let rim: String?
    public let title: String
    public let badgeFill: String
    public let badgeRim: String?
    public let badgeText: String
    /// The darker lip 1.5 pt under a default button, nil for none.
    public let lip: String?
    /// Under the pointer: white for the plain buttons, black for the coloured ones, at 10 %.
    public let hoverIsWhite: Bool

    /// The style a button of `role` takes: the default one is Arc's blue, Delete red.
    public static func style(for role: DialogAction.Role) -> Style {
        switch role {
        case .primary: .accent
        case .destructive: .destructive
        case .secondary, .cancel: .secondary
        }
    }

    public init(_ style: Style, enabled: Bool = true) {
        let accent = style == .accent && enabled, destructive = style == .destructive && enabled
        let primary = style != .secondary
        fill = destructive ? "#F53516" : accent ? "#3239FB" : primary ? (enabled ? "#3B3C8F" : "#1C1D4C") : "#302F60"
        rim = destructive ? "#F53516" : accent ? "#5B61FD" : primary ? (enabled ? "#6362A9" : nil) : "#6362A9"
        title = accent || destructive ? "#FFFFFF" : enabled ? "#EBEBEF" : "#5B5C7F"
        badgeFill = destructive ? "#F74C31" : accent ? "#464DFB" : primary ? (enabled ? "#4E4C9A" : "#222469") : "#4E4C77"
        badgeRim = destructive ? "#FA624C" : accent ? "#6B71FE" : nil
        badgeText = destructive ? "#FFFFFF" : accent ? "#EDEDFF" : enabled ? "#B7B7DD" : "#5F6193"
        lip = style == .accent ? (enabled ? "#2C3475" : "#1D2259") : destructive ? "#41232A" : nil
        hoverIsWhite = style == .secondary
    }

    /// The card under the buttons and its body text.
    public static let card = "#161C2F"
    public static let body = "#B8B9C4"
}
