import CraCore
import Foundation
import UWP
import WindowsFoundation
import WinSDK
import WinUI

/// The card over a pane whose tab another window shows (PageElsewhere, #1499; the Mac's
/// ElsewhereStandIn): a page is on screen in one window at a time, and Show Here makes this
/// window the one in use, which brings the page over. It floats in a window of its own over the
/// empty pane, never taking the keyboard until clicked.
@MainActor
final class ElsewhereCard {
    static let width = 320.0
    static let height = 150.0

    private let root = Border()
    private var window: FloatingWindow?
    private let title = UI.text(PageElsewhere.cardTitle, size: 15, trimmed: false)
    private let message = UI.text(PageElsewhere.cardMessage, size: 13, trimmed: false)
    private var button: Button!
    private let buttonLabel = UI.text(PageElsewhere.cardButton, size: 13, trimmed: false)
    var onShowHere: () -> Void = {}

    init(owner: HostWindow) {
        build()
        do {
            window = try FloatingWindow(owner: owner, content: root)
            window?.onClose = { [weak self] in self?.hide() }
        } catch {
            print("The elsewhere card's window could not be made: \(error)")
        }
    }

    var isShown: Bool { window?.isVisible == true }

    /// Centred in `pane` (screen pixels: its left, top, width and height), at `scale` pixels a DIP.
    func show(pane: (left: Int32, top: Int32, width: Int32, height: Int32), scale: Double, dark: Bool) {
        guard let window else { return }
        root.requestedTheme = dark ? .dark : .light
        root.background = dark ? UI.brush(44, 44, 48) : UI.brush(252, 252, 253)
        let ink = dark ? UI.brush(255, 255, 255) : UI.brush(20, 20, 24)
        title.foreground = ink
        message.foreground = dark ? UI.brush(255, 255, 255, alpha: 170) : UI.brush(20, 20, 24, alpha: 170)
        let w = Int32((Self.width * scale).rounded()), h = Int32((Self.height * scale).rounded())
        guard pane.width > w / 2, pane.height > h / 2 else { return hide() }
        window.place(origin: PointInt32(x: pane.left + (pane.width - w) / 2, y: pane.top + (pane.height - h) / 2),
                     size: SizeInt32(width: w, height: h))
        window.showInactive()
    }

    func hide() { window?.hide() }

    func close() { window?.destroy() }

    private func build() {
        root.cornerRadius = CornerRadius(topLeft: 16, topRight: 16, bottomRight: 16, bottomLeft: 16)
        root.padding = Thickness(left: 24, top: 20, right: 24, bottom: 20)
        let stack = StackPanel()
        stack.spacing = 8
        stack.horizontalAlignment = .center
        stack.verticalAlignment = .center
        title.fontWeight = UWP.FontWeight(weight: 600)
        title.horizontalAlignment = .center
        title.textAlignment = .center
        message.textWrapping = .wrap
        message.textAlignment = .center
        message.horizontalAlignment = .center
        stack.children.append(title)
        stack.children.append(message)
        buttonLabel.foreground = UI.brush(255, 255, 255)
        button = UI.button(buttonLabel, fill: UI.brush(0, 120, 212), padding: Thickness(left: 16, top: 6, right: 16, bottom: 6)) { [weak self] in
            self?.onShowHere()
        }
        button.horizontalAlignment = .center
        button.margin = Thickness(left: 0, top: 6, right: 0, bottom: 0)
        try? AutomationProperties.setName(button, PageElsewhere.cardButton)
        stack.children.append(button)
        root.child = stack
        // A click anywhere on the card brings the page here too, as a click on the window does on the Mac.
        root.pointerPressed.addHandler { [weak self] _, _ in self?.onShowHere() }
    }
}
