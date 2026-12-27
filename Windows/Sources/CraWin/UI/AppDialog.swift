import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinSDK
import WinUI

/// Arc's dialog sheet for a confirmation (the Mac's AppDialog, upstream bc47470, #224): one navy
/// card, 450 DIPs wide, over the middle of its window: the title, the message under it, and the
/// buttons along the bottom, the default one Arc's blue (red to delete) with ↩ on it and Cancel
/// with ESC. Which button Return and Escape press, and the buttons' order, are CraCore's
/// `DialogActions`; their colours `DialogButtonColors`. The card sits in a window of its own over
/// the page (FloatingWindow), as the import card does; the window under it stays usable. A sheet
/// can also carry the Mac's text field (Rename your Profile, its default button waiting for text)
/// and its "Don’t ask again" box, and hang from any of Cra's windows (Settings too).
@MainActor
final class AppDialog {
    let title: String
    let message: String
    let actions: DialogActions
    let width: Double
    /// From the message to the buttons (38 DIPs; the Mac's rename sheet 30).
    let buttonSpacing: Double
    /// How far the buttons reach past the text's edges (10.5 DIPs; the rename sheet 0).
    let buttonOutset: Double
    /// The text field's text, nil for a sheet without one.
    private(set) var input: String?
    let placeholder: String
    /// A second field over the first (the home page's Add Website…: Name over URL), nil for none.
    private(set) var nameInput: String?
    let namePlaceholder: String
    let requiresInput: Bool
    let suppressionTitle: String?
    /// Arc's violet envelope over the title (the share link's sheet).
    let envelope: Bool
    /// From the card's edges to the text (38.5 DIPs; Arc's older share sheet 48.5).
    let inset: Double
    /// The "Don’t ask again" box, ticked.
    private(set) var isSuppressed = false
    private let root = Grid()
    private var window: FloatingWindow?
    private var ownerWindow: AppWindow?
    private var ownerKey: UInt64?
    private var completion: ((Int?) -> Void)?
    /// Puts the default button's look in step with the field (dimmed while it waits for text).
    private var refreshDefault: () -> Void = {}
    /// The buttons' parts, kept: a WinRT control built from Swift is only a wrapper, gone once
    /// nothing in Swift holds it, and its handlers would find nothing.
    private var kept: [AnyObject] = []
    /// The dialog on screen over each window, so a second one doesn't stack on it.
    private static var showing: [UInt64: AppDialog] = [:]

    init(title: String, message: String = "", actions: [DialogAction] = [DialogAction(L10n.tr("OK"))],
         input: String? = nil, placeholder: String = "", requiresInput: Bool = false, suppressionTitle: String? = nil,
         nameInput: String? = nil, namePlaceholder: String = "",
         width: Double = 450, buttonSpacing: Double = 38, buttonOutset: Double = 10.5, envelope: Bool = false, inset: Double = 38.5) {
        self.envelope = envelope
        self.inset = inset
        self.nameInput = nameInput
        self.namePlaceholder = namePlaceholder
        self.title = title
        self.message = message
        self.actions = DialogActions(actions)
        self.input = input
        self.placeholder = placeholder
        self.requiresInput = requiresInput
        self.suppressionTitle = suppressionTitle
        self.width = width
        self.buttonSpacing = buttonSpacing
        self.buttonOutset = buttonOutset
    }

    /// A sheet in CraCore's words (`DialogPrompt`), shared with the Mac.
    convenience init(_ prompt: DialogPrompt, width: Double = 450, buttonSpacing: Double = 38, buttonOutset: Double = 10.5,
                     envelope: Bool = false, inset: Double = 38.5) {
        self.init(title: prompt.title, message: prompt.message, actions: prompt.actions, input: prompt.input,
                  placeholder: prompt.placeholder, requiresInput: prompt.requiresInput, suppressionTitle: prompt.suppressionTitle,
                  width: width, buttonSpacing: buttonSpacing, buttonOutset: buttonOutset, envelope: envelope, inset: inset)
    }

    /// Arc's warning before a share link is made (the Mac's AppDialog.shareLink), in its older, wider card.
    static func shareLink(kind: String) -> AppDialog {
        AppDialog(ShareLinkPrompt.warning(kind: kind), width: 560, buttonSpacing: 32, buttonOutset: 21, envelope: true, inset: 48.5)
    }

    /// Whether a card is up over `owner` now (the Mac's `attachedSheet != nil`).
    static func isShowing(over owner: HostWindow) -> Bool { showing[owner.appWindow.id.value] != nil }

    /// Shows the card over `owner`; `completion` gets the picked button's index in `actions`, or
    /// nil when it went without one (Alt+F4, or another dialog was already up there).
    func present(over owner: HostWindow, completion: @escaping (Int?) -> Void) {
        present(over: owner.appWindow, completion: completion)
    }

    /// Shows the card over any of Cra's windows (Settings is an AppWindow of its own).
    func present(over owner: AppWindow, completion: @escaping (Int?) -> Void) {
        let key = owner.id.value
        guard Self.showing[key] == nil else { return completion(nil) }
        ownerWindow = owner
        ownerKey = key
        self.completion = completion
        build()
        do {
            let window = try FloatingWindow(owner: owner, content: root)
            window.onClose = { [weak self] in self?.finish(nil) }
            self.window = window
        } catch {
            print("Cra: the dialog's window could not be made: \(error)")
            return completion(nil)
        }
        Self.showing[key] = self
        place()
        window?.show { [weak self] in
            guard let self else { return }
            if let field = self.field {
                _ = try? field.focus(.programmatic)
                try? field.selectAll()
            } else {
                _ = try? self.root.focus(.programmatic)
            }
        }
    }

    /// Picks button `index` as a click on it does; the default one waits for text when the sheet
    /// requires it.
    func select(_ index: Int) {
        guard actions.buttons.indices.contains(index),
              actions.isEnabled(at: index, input: input, requiresInput: requiresInput) else { return }
        finish(index)
    }

    private var field: TextBox?

    private func finish(_ index: Int?) {
        guard let done = completion else { return }
        completion = nil
        if let ownerKey { Self.showing[ownerKey] = nil }
        ownerWindow = nil
        // After the click's event: the XAML that delivered it goes with the window.
        let window = self.window
        self.window = nil
        _ = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.tryEnqueue { window?.destroy() }
        window?.hide()
        kept = []
        field = nil
        refreshDefault = {}
        done(index)
    }

    private func place() {
        guard let window, let owner = ownerWindow else { return }
        try? root.measure(WindowsFoundation.Size(width: Float(self.width), height: .infinity))
        let dpi = GetDpiForWindow(HWND(bitPattern: UInt(owner.id.value)))
        let scale = dpi > 0 ? Double(dpi) / 96 : 1
        let width = (self.width * scale).rounded(), height = (Double(root.desiredSize.height) * scale).rounded(.up)
        let position = owner.position, size = owner.size
        let left = Double(position.x) + (Double(size.width) - width) / 2
        let top = Double(position.y) + max(0, (Double(size.height) - height) / 2)
        window.place(origin: PointInt32(x: Int32(left.rounded()), y: Int32(top.rounded())),
                     size: SizeInt32(width: Int32(width), height: Int32(height)))
    }

    // MARK: The card

    private func build() {
        root.children.clear()
        root.background = UI.brush(DialogButtonColors.card)
        root.requestedTheme = .dark
        root.isTabStop = true
        root.padding = Thickness(left: inset, top: envelope ? 44.5 : inset, right: inset, bottom: 28)
        try? AutomationProperties.setName(root, title)
        let stack = StackPanel()
        stack.orientation = .vertical
        if envelope { stack.children.append(Self.envelopeIcon()) }
        let heading = UI.text(title, size: 17.5, color: UI.brush(255, 255, 255), trimmed: false)
        heading.fontWeight = UWP.FontWeight(weight: 600)
        heading.textWrapping = .wrap
        stack.children.append(heading)
        if !message.isEmpty {
            let body = UI.text(message, size: 14, color: UI.brush(DialogButtonColors.body), trimmed: false)
            body.textWrapping = .wrap
            body.margin = Thickness(left: 0, top: 16, right: 0, bottom: 0)
            stack.children.append(body)
        }
        if let nameInput {
            let name = Self.field(nameInput, placeholder: namePlaceholder, title: title)
            name.textChanged.addHandler { [weak self, weak name] _, _ in
                guard let self, let name else { return }
                self.nameInput = name.text
            }
            stack.children.append(name)
            kept.append(name)
        }
        if let input {
            // The Mac's field: 37 DIPs, #383E4F with a #737884 rim and 6 DIP corners, 18 under the message.
            let field = TextBox()
            field.text = input
            field.placeholderText = placeholder
            field.fontSize = 14
            field.minHeight = 37
            field.foreground = UI.brush(255, 255, 255)
            field.background = UI.brush("#383E4F")
            field.borderBrush = UI.brush("#737884")
            field.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
            field.cornerRadius = CornerRadius(topLeft: 6, topRight: 6, bottomRight: 6, bottomLeft: 6)
            field.verticalContentAlignment = .center
            field.margin = Thickness(left: 0, top: 18, right: 0, bottom: 0)
            try? AutomationProperties.setName(field, placeholder.isEmpty ? title : placeholder)
            field.textChanged.addHandler { [weak self, weak field] _, _ in
                guard let self, let field else { return }
                self.input = field.text
                self.refreshDefault()
            }
            stack.children.append(field)
            self.field = field
            kept.append(field)
        }
        if let suppressionTitle {
            let box = CheckBox()
            let label = UI.text(suppressionTitle, size: 13, color: UI.brush(DialogButtonColors.body), trimmed: false)
            label.textWrapping = .wrap
            box.content = label
            box.isChecked = isSuppressed
            box.margin = Thickness(left: 0, top: 18, right: 0, bottom: 0)
            box.click.addHandler { [weak self, weak box] _, _ in
                guard let self, let box else { return }
                self.isSuppressed = box.isChecked == true
            }
            stack.children.append(box)
            kept.append(box)
        }
        // Arc's extra choice ("Quit, and don’t ask again") at the card's left edge, the rest at its right.
        let row = Grid()
        row.margin = Thickness(left: -buttonOutset, top: buttonSpacing, right: -buttonOutset, bottom: 0)
        row.columnDefinitions.append(UI.column(UI.auto))
        row.columnDefinitions.append(UI.column(UI.star))
        row.columnDefinitions.append(UI.column(UI.auto))
        let leading = buttons(actions.leadingOrder), trailing = buttons(actions.trailingOrder)
        row.children.append(leading)
        row.children.append(trailing)
        try? Grid.setColumn(trailing, 2)
        stack.children.append(row)
        root.children.append(stack)
        root.keyDown.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            switch Int32(truncatingIfNeeded: args.key.rawValue) {
            case 0x1B:  // Escape
                if let i = self.actions.cancelIndex { args.handled = true; self.select(i) }
            case 0x0D:  // Return
                if let i = self.actions.defaultIndex { args.handled = true; self.select(i) }
            default: break
            }
        }
    }

    /// The Mac's ShareEnvelopeIcon: 62 × 49.5 DIPs, a violet card with its flap and a postmark (its Display P3 colours in sRGB).
    private static func envelopeIcon() -> UIElement {
        let ink = UI.brush("#6362A8")
        let icon = Canvas()
        icon.width = 62
        icon.height = 49.5
        icon.horizontalAlignment = .left
        icon.margin = Thickness(left: 0, top: 0, right: 0, bottom: 23.5)
        let card = Border()
        card.width = 62
        card.height = 49.5
        card.cornerRadius = CornerRadius(topLeft: 5.5, topRight: 5.5, bottomRight: 5.5, bottomLeft: 5.5)
        card.background = UI.brush("#302F5F")
        card.borderBrush = ink
        card.borderThickness = Thickness(left: 4, top: 4, right: 4, bottom: 4)
        icon.children.append(card)
        icon.children.append(stroke([(8.25, 9.5), (30.75, 22), (53.25, 9.5)], ink, width: 4))
        let stamp = Border()
        stamp.width = 15
        stamp.height = 15
        stamp.cornerRadius = CornerRadius(topLeft: 7.5, topRight: 7.5, bottomRight: 7.5, bottomLeft: 7.5)
        stamp.background = UI.brush("#6D6C99")
        try? Canvas.setLeft(stamp, 40)
        try? Canvas.setTop(stamp, 27.75)
        icon.children.append(stamp)
        for dy in [0.0, 3.75] {
            // The Mac's curve from (24.75, 28.5) to (43, 32.25), in eight steps, then straight on.
            var points = (0...8).map { i -> (Double, Double) in
                let t = Double(i) / 8, u = 1 - t
                let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                return (a * 24.75 + b * 34 + c * 37 + d * 43, a * 28.5 + b * 27.75 + c * 32 + d * 32.25 + dy)
            }
            points.append((50.75, 32.25 + dy))
            icon.children.append(stroke(points, UI.brush(255, 255, 255, alpha: 77), width: 1.25))
        }
        return icon
    }

    private static func stroke(_ points: [(Double, Double)], _ brush: SolidColorBrush, width: Double) -> WinUI.Path {
        let at = points.map { WindowsFoundation.Point(x: Float($0.0), y: Float($0.1)) }
        let figure = PathFigure()
        figure.startPoint = at[0]
        figure.isFilled = false
        let segments = PathSegmentCollection()
        for p in at.dropFirst() {
            let s = LineSegment()
            s.point = p
            segments.append(s)
        }
        figure.segments = segments
        let figures = PathFigureCollection()
        figures.append(figure)
        let shape = PathGeometry()
        shape.figures = figures
        let path = WinUI.Path()
        path.data = shape
        path.stroke = brush
        path.strokeThickness = width
        path.strokeStartLineCap = .round
        path.strokeEndLineCap = .round
        path.strokeLineJoin = .round
        return path
    }

    /// A field in the Mac's look, for the second one (`nameInput`).
    private static func field(_ text: String, placeholder: String, title: String) -> TextBox {
        let field = TextBox()
        field.text = text
        field.placeholderText = placeholder
        field.fontSize = 14
        field.minHeight = 37
        field.foreground = UI.brush(255, 255, 255)
        field.background = UI.brush("#383E4F")
        field.borderBrush = UI.brush("#737884")
        field.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        field.cornerRadius = CornerRadius(topLeft: 6, topRight: 6, bottomRight: 6, bottomLeft: 6)
        field.verticalContentAlignment = .center
        field.margin = Thickness(left: 0, top: 18, right: 0, bottom: 0)
        try? AutomationProperties.setName(field, placeholder.isEmpty ? title : placeholder)
        return field
    }

    private func buttons(_ order: [Int]) -> StackPanel {
        let panel = StackPanel()
        panel.orientation = .horizontal
        panel.spacing = 7
        for index in order { panel.children.append(button(index)) }
        return panel
    }

    /// One of Arc's sheet buttons: 37 DIPs tall, 8 DIP corners, the key it answers to in a badge
    /// after the title, a darker lip under the default one and a 10 % tint under the pointer.
    private func button(_ index: Int) -> UIElement {
        let action = actions.buttons[index]
        let style = DialogButtonColors.style(for: action.role)
        let colors = DialogButtonColors(style)
        let key = actions.key(at: index)

        let face = Border()
        face.height = 37
        face.cornerRadius = CornerRadius(topLeft: 8, topRight: 8, bottomRight: 8, bottomLeft: 8)
        face.background = UI.brush(colors.fill)
        if let rim = colors.rim {
            face.borderBrush = UI.brush(rim)
            face.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
        }
        face.padding = Thickness(left: 12.5, top: 0, right: 12, bottom: 0)
        let content = StackPanel()
        content.orientation = .horizontal
        content.spacing = 9
        content.verticalAlignment = .center
        let label = UI.text(action.title, size: 13, color: UI.brush(colors.title), trimmed: false)
        label.fontWeight = UWP.FontWeight(weight: 500)
        label.verticalAlignment = .center
        content.children.append(label)
        var keyBadge: Border?, keyText: TextBlock?
        if !key.isEmpty {
            let badge = Border()
            badge.minWidth = 27
            badge.height = 19
            badge.cornerRadius = CornerRadius(topLeft: 5, topRight: 5, bottomRight: 5, bottomLeft: 5)
            badge.background = UI.brush(colors.badgeFill)
            if let rim = colors.badgeRim {
                badge.borderBrush = UI.brush(rim)
                badge.borderThickness = Thickness(left: 1, top: 1, right: 1, bottom: 1)
            }
            badge.padding = Thickness(left: 2, top: 0, right: 2, bottom: 0)
            badge.verticalAlignment = .center
            let text = UI.text(key, size: key == "↩" ? 13 : 11, color: UI.brush(colors.badgeText), trimmed: false)
            text.fontWeight = UWP.FontWeight(weight: 700)
            text.horizontalAlignment = .center
            text.verticalAlignment = .center
            badge.child = text
            content.children.append(badge)
            (keyBadge, keyText) = (badge, text)
        }
        let hover = Border()
        hover.cornerRadius = face.cornerRadius
        hover.background = colors.hoverIsWhite ? UI.brush(255, 255, 255, alpha: 26) : UI.brush(0, 0, 0, alpha: 26)
        hover.opacity = 0
        hover.isHitTestVisible = false
        let inner = Grid()
        inner.children.append(content)
        face.child = inner

        let shell = Grid()
        shell.background = UI.clear
        var lipBorder: Border?
        if let lip = colors.lip {
            let under = Border()
            under.cornerRadius = face.cornerRadius
            under.background = UI.brush(lip)
            under.margin = Thickness(left: 0, top: 1.5, right: 0, bottom: -1.5)
            shell.children.append(under)
            lipBorder = under
        }
        shell.children.append(face)
        shell.children.append(hover)
        try? AutomationProperties.setName(shell, action.title)
        shell.pointerEntered.addHandler { _, _ in hover.opacity = 1 }
        shell.pointerExited.addHandler { _, _ in hover.opacity = 0 }
        shell.tapped.addHandler { [weak self] _, args in
            args?.handled = true
            self?.select(index)
        }
        if index == actions.defaultIndex, requiresInput {
            // Dimmed, as the Mac's DialogButton draws a disabled one, while the field is blank.
            let (badge, badgeText, lipFill) = (keyBadge, keyText, lipBorder)
            refreshDefault = { [weak self] in
                guard let self else { return }
                let on = self.actions.isEnabled(at: index, input: self.input, requiresInput: self.requiresInput)
                let c = DialogButtonColors(style, enabled: on)
                let none = Thickness(left: 0, top: 0, right: 0, bottom: 0), hairline = Thickness(left: 1, top: 1, right: 1, bottom: 1)
                face.background = UI.brush(c.fill)
                if let rim = c.rim { face.borderBrush = UI.brush(rim) }
                face.borderThickness = c.rim == nil ? none : hairline
                label.foreground = UI.brush(c.title)
                badge?.background = UI.brush(c.badgeFill)
                if let rim = c.badgeRim { badge?.borderBrush = UI.brush(rim) }
                badge?.borderThickness = c.badgeRim == nil ? none : hairline
                badgeText?.foreground = UI.brush(c.badgeText)
                if let lip = c.lip { lipFill?.background = UI.brush(lip) }
            }
            refreshDefault()
        }
        kept += [shell, hover, face]
        return shell
    }
}
