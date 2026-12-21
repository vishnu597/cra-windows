import CraCore
import Foundation
import UWP
import WinSDK
import WinUI

/// Find in page, top right over the page, as Arc's (FindBarLayout, #1812): glyph, field, then
/// "2/7" with ↑ ↓ while the page has matches or red "NOT FOUND" while it has none, and the ✕.
/// The Mac's FindBarView; it floats in its own window (FloatingWindow), as FindBarPanel does.
@MainActor
final class FindBarView {
    /// Arc's 300 × 32 card (FindBarLayout.size) and CraMetrics.findBarInset, in DIPs.
    static let width = Double(FindBarLayout.size.width)
    static let height = Double(FindBarLayout.size.height)
    static let inset = 10.0

    /// The query and the direction: typing searches forward, Return and the arrows step.
    var onFind: (String, Bool) -> Void = { _, _ in }
    var onClose: () -> Void = {}

    let root = Grid()
    /// What was typed; kept while the bar is hidden, as on the Mac.
    private(set) var query = ""
    private var matches: Int?
    private var active = 0
    private var dark = true

    private let glyph = FontIcon()
    private let field = TextBox()
    private let count = TextBlock()
    private let notFound = TextBlock()
    private var trailing = FindBarLayout.Trailing.nothing
    private var icons: [FontIcon] = []
    private var buttons: [Button] = []

    init() {
        build()
        apply(dark: true)
    }

    /// The field takes the keyboard, its text selected (Ctrl+F again selects it too).
    func focusField() {
        _ = try? field.focus(.programmatic)
        try? field.selectAll()
    }

    /// The field has the keyboard again, its selection and caret where they were.
    func refocusField() {
        _ = try? field.focus(.programmatic)
    }

    /// Use Selection to Find: `text` in the field. A change searches, as typing does.
    func setQuery(_ text: String) {
        guard field.text != text else { return }
        field.text = text
    }

    /// Chromium's answer; -1 leaves a value as it was (CEF reports them separately).
    func report(matches count: Int, active activeMatch: Int) {
        if count >= 0 { matches = count }
        if activeMatch >= 0 { active = activeMatch }
        showCount()
    }

    /// Hidden: the count goes until the page answers again.
    func reset() {
        matches = nil
        showCount()
    }

    func apply(dark: Bool) {
        self.dark = dark
        root.requestedTheme = dark ? .dark : .light
        root.background = dark ? UI.brush(44, 44, 48) : UI.brush(252, 252, 253)
        let ink = dark ? UI.brush(255, 255, 255) : UI.brush(20, 20, 24)
        let secondary = dark ? UI.brush(255, 255, 255, alpha: 140) : UI.brush(20, 20, 24, alpha: 140)
        field.foreground = ink
        glyph.foreground = secondary
        count.foreground = ink
        // Arc's red on a dark bar; the system's on a light one, as the Mac's.
        let red = FindBarLayout.notFoundRed
        notFound.foreground = dark ? UI.brush(UI.byte(red.r), UI.byte(red.g), UI.byte(red.b)) : UI.brush(255, 59, 48)
        for icon in icons { icon.foreground = ink }
        // Arc's faint rounded square behind the glyph while the pointer is on it (FindBarButtons).
        let fill = FindBarButtons.hoverFill(dark: dark)
        let shade = UInt8((Double(fill.white) * 255).rounded()), alpha = UInt8((Double(fill.alpha) * 255).rounded())
        for button in buttons {
            for key in ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed"] {
                _ = button.resources.insert(key, UI.brush(shade, shade, shade, alpha: alpha))
            }
            for key in ["ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed"] { _ = button.resources.insert(key, UI.clear) }
        }
    }

    private func showCount() {
        trailing = FindBarLayout.trailing(query: query, matches: matches, active: active)
        if case .matches(let text) = trailing { count.text = text } else { count.text = "" }
        count.visibility = count.text.isEmpty ? .collapsed : .visible
        notFound.visibility = trailing == .notFound ? .visible : .collapsed
        // ↑ ↓ only once the page has matches.
        for button in buttons.dropLast() { button.visibility = trailing.showsArrows ? .visible : .collapsed }
    }

    private func build() {
        // glyph, field (flexible), "1/27" or "NOT FOUND", then ↑, ↓ and ✕ in Arc's 26 DIP squares that take
        // the click and the hover, ↓ 6 DIPs before the ✕, the ✕ 3 DIPs in from the trailing edge
        // (FindBarButtons, FindBarLayout).
        for width in [UI.pixels(30), UI.star, UI.auto, UI.auto, UI.auto, UI.auto, UI.auto] { root.columnDefinitions.append(UI.column(width)) }
        root.padding = Thickness(left: 0, top: 0, right: Double(FindBarButtons.trailingInset), bottom: 0)

        glyph.glyph = "\u{E721}"
        glyph.fontSize = 13
        glyph.horizontalAlignment = .right
        glyph.verticalAlignment = .center

        field.fontSize = 13
        field.placeholderText = FindBarLayout.placeholder
        field.verticalAlignment = .center
        field.minHeight = 0
        field.padding = Thickness(left: 6, top: 4, right: 4, bottom: 4)
        field.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        field.background = UI.clear
        field.isSpellCheckEnabled = false
        field.isTextPredictionEnabled = false
        for key in ["TextControlBackgroundFocused", "TextControlBackgroundPointerOver", "TextControlBorderBrushFocused",
                    "TextControlBorderBrushPointerOver", "TextControlBackground", "TextControlBorderBrush"] {
            _ = field.resources.insert(key, UI.clear)
        }
        // Every change, typed or pasted, searches (SwiftUI's .onChange on the Mac).
        field.textChanged.addHandler { [weak self] _, _ in
            guard let self, self.field.text != self.query else { return }
            self.query = self.field.text
            self.showCount()
            self.onFind(self.query, true)
        }
        field.previewKeyDown.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            let vk = Int32(truncatingIfNeeded: args.key.rawValue)
            let shift = GetKeyState(0x10) < 0, control = GetKeyState(0x11) < 0
            switch vk {
            case 0x0D: self.onFind(self.query, !shift)  // Return, Shift+Return
            case 0x72: self.onFind(self.query, !shift)  // F3
            case 0x47 where control: self.onFind(self.query, !shift)  // Ctrl+G
            case 0x46 where control: try? self.field.selectAll()  // Ctrl+F
            case 0x1B: self.onClose()  // Escape
            // ↑ and ↓ step through the matches as the arrows do; the caret stays where it is (Arc, #1812).
            case 0x26, 0x28:
                guard let forward = FindBarLayout.step(for: vk == 0x26 ? .up : .down) else { return }
                if self.trailing.showsArrows { self.onFind(self.query, forward) }
            default: return
            }
            args.handled = true
        }

        // Arc's "1/27": bright, semibold, 12; its "NOT FOUND": red capitals, 10, spaced a little.
        let textGap = Double(FindBarLayout.textGap)
        count.fontSize = 12
        count.fontWeight = UWP.FontWeight(weight: 600)
        count.verticalAlignment = .center
        count.margin = Thickness(left: 6, top: 0, right: textGap, bottom: 0)
        notFound.text = FindBarLayout.notFound
        notFound.fontSize = 10
        notFound.fontWeight = UWP.FontWeight(weight: 500)
        notFound.characterSpacing = 60
        notFound.verticalAlignment = .center
        notFound.margin = Thickness(left: 6, top: 0, right: textGap, bottom: 0)

        let parts: [FrameworkElement] = [glyph, field, count, notFound]
        for (i, part) in parts.enumerated() {
            root.children.append(part)
            try? Grid.setColumn(part, Int32(i))
        }
        let actions: [(String, String, @MainActor () -> Void)] = [
            ("\u{E74A}", "Previous", { [weak self] in self.map { $0.onFind($0.query, false) } }),
            ("\u{E74B}", "Next", { [weak self] in self.map { $0.onFind($0.query, true) } }),
            ("\u{E711}", "Close", { [weak self] in self?.onClose() }),
        ]
        for (i, (code, tip, run)) in actions.enumerated() {
            let icon = FontIcon()
            icon.glyph = code
            icon.fontSize = 11
            icons.append(icon)
            let button = UI.button(icon, padding: Thickness(left: 0, top: 0, right: 0, bottom: 0), run)
            let side = Double(FindBarButtons.side), corner = Double(FindBarButtons.cornerRadius)
            button.width = side
            button.height = side
            button.minWidth = 0
            button.minHeight = 0
            button.horizontalContentAlignment = .center
            button.verticalContentAlignment = .center
            button.cornerRadius = CornerRadius(topLeft: corner, topRight: corner, bottomRight: corner, bottomLeft: corner)
            button.verticalAlignment = .center
            buttons.append(button)
            ArcTip.set(button, tip)
            root.children.append(button)
            if i == 1 { button.margin = Thickness(left: 0, top: 0, right: Double(FindBarLayout.closeGap), bottom: 0) }
            try? Grid.setColumn(button, Int32(4 + i))
        }
        showCount()
    }
}
