import CraCore
import Foundation
import WinSDK

/// The app's one key binding registry: Windows' table (KeyBindingDefaults.windows) with the
/// user's keys from keybindings.json in the data folder. Shortcuts, the command bar's rows and
/// Settings ▸ Shortcuts all read it.
@MainActor
enum WinKeyBindings {
    static let shared = KeyBindingRegistry(defaults: KeyBindingDefaults.windows,
                                           file: JSONStore("keybindings.json", in: WinPaths.supportDir))
}

/// Who gets a shortcut's press while a page has the keyboard (Settings ▸ Shortcuts' Prefer Cra, Use
/// Both, Prefer Websites, #374): one router for every window, as the Mac's AppDelegate keeps one.
@MainActor
enum WinShortcutRouting {
    static var router = ShortcutRouter()

    /// Seconds since Windows started: the presses' clock.
    static var now: TimeInterval { Double(GetTickCount64()) / 1000 }

    /// The action a press is the shortcut of, unless it types a character on the layout (AltGr).
    static func action(for key: KeyPress, browser: BrowserWindow? = nil, editingText: Bool = false) -> KeyAction? {
        let windows = GetKeyState(0x5B) < 0 || GetKeyState(0x5C) < 0
        guard let chord = KeyChord(windowsVirtualKey: key.keyCode, control: key.control, shift: key.shift, alt: key.alt,
                                   windows: windows), !WinKeyboard.typesCharacter(chord) else { return nil }
        let bindings = WinKeyBindings.shared
        guard let browser else { return bindings.action(matching: chord) }
        return bindings.action(matching: chord, in: browser.store, window: browser.windowID, editingText: editingText)
    }

    /// A press of Arc's Exit (#1512, CraCore ExitShortcut): Esc unless Settings ▸ Shortcuts gave it other keys or none.
    /// Its keys are read where they act (a Peek, the window's full screen), never looked up as a command's.
    static func isExit(_ key: KeyPress) -> Bool {
        ExitShortcut.matches(windowsVirtualKey: key.keyCode, control: key.control, shift: key.shift, alt: key.alt, chords: exitChords)
    }

    static var exitChords: [KeyChord] { WinKeyBindings.shared.action(ExitShortcut.id)?.shortcuts ?? [] }

    /// Exit's keys as the full-screen toasts show them: "⎋" for plain Esc, as before; nil when it has none.
    static var exitKeys: String? {
        guard let first = exitChords.first else { return nil }
        return first.key == KeyChord.escape && first.keys.intersection(.held).isEmpty ? WindowFullscreenEscape.againKeys : first.windowsDisplay
    }

    /// Before the page: the action Cra runs now, nil when the page gets the press. `watch` runs for a
    /// Use Both first press, to be called back `UseBothPresses.answerTime` later.
    static func beforePage(_ key: KeyPress, browser: BrowserWindow? = nil, watch: (KeyAction, TimeInterval) -> Void) -> KeyAction? {
        guard let action = action(for: key, browser: browser) else { return nil }
        let at = now
        switch router.beforePage(action.id, priority: WinKeyBindings.shared.priority(of: action.id), at: at, isRepeat: key.isRepeat) {
        case .take: return action
        case .pass: return nil
        case .passAndWatch:
            watch(action, at)
            return nil
        }
    }

    /// The page handed the press back: its action, which Cra runs now.
    static func pageLeft(_ key: KeyPress, browser: BrowserWindow? = nil) -> KeyAction? {
        guard let action = action(for: key, browser: browser) else { return nil }
        router.pageLeft(action.id)
        return action
    }

    /// A watched Use Both press the page kept: the toast's text, and the next press is Cra's while it shows.
    static func keptText(_ action: KeyAction, pressedAt: TimeInterval) -> String? {
        guard router.pageKept(action.id, pressedAt: pressedAt, now: now, offerTime: ToastStyle.visibleFor) else { return nil }
        let keys = WinKeyBindings.shared.action(action.id)?.primary?.windowsDisplay ?? ""
        return ShortcutRouter.againText(keys: keys, actionName: action.name)
    }
}
