import AppKit

/// A keyboard shortcut: CraCore's KeyChord (the keybindings.json format), read from and
/// matched against AppKit key events here.
typealias Shortcut = KeyChord

extension Shortcut {
    init(_ key: String, _ mods: NSEvent.ModifierFlags) {
        self.init(key: key, modifiers: mods.intersection(.deviceIndependentFlagsMask).rawValue)
    }

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    /// The key press an event is, for CraCore's matching (KeyChord.match). Nil for anything but a
    /// key-down: charactersIgnoringModifiers throws on flagsChanged events, which Chromium
    /// forwards as raw key-downs for modifier keys.
    static func press(_ event: NSEvent) -> KeyChord.Press? {
        guard event.type == .keyDown, let chars = event.charactersIgnoringModifiers, !chars.isEmpty else { return nil }
        return KeyChord.Press(characters: chars, keyCode: event.keyCode,
                              modifiers: event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue)
    }

    @MainActor func matches(_ event: NSEvent) -> Bool {
        guard let press = Self.press(event) else { return false }
        return match(press, typable: KeyboardLayoutCharacters.types) != nil
    }

    /// Build a shortcut from a recorded key press (nil for bare letters without ⌘/⌃/⌥).
    static func from(event e: NSEvent) -> Shortcut? {
        guard let chars = press(e)?.recordedKey else { return nil }
        let flags = e.modifierFlags.intersection([.command, .shift, .option, .control])
        guard isRecordable(key: chars, modifiers: flags.rawValue) else { return nil }
        return Shortcut(chars, flags)
    }
}

extension NSEvent {
    /// Whether this press is macOS's key for the next window (NextWindowKey), read live so a changed setting applies.
    var isNextWindowKey: Bool {
        guard type == .keyDown else { return false }
        let stored = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString)
        return NextWindowKey.matches(keyCode: keyCode, modifiers: modifierFlags.rawValue, stored: stored as? [String: Any])
    }
}

/// AppKit event state for each registry. The shared registry and independent test registries
/// have separate windows and event handlers. CraCore handles chords and overrides on both platforms.
@MainActor
private final class KeyEventContext {
    static let contexts = NSMapTable<KeyBindingRegistry, KeyEventContext>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)
    var textFieldHasKey: (NSEvent) -> Bool = { _ in false }
    weak var recordingWindow: NSWindow?
    var shortcutContext: (NSEvent) -> SharedShortcut.Context = { _ in .init() }
}

/// The Mac's registry: KeyBindingDefaults.mac with keybindings.json in the data folder, matched
/// against AppKit key events here.
extension KeyBindingRegistry {
    /// The app's one registry (AppDelegate.bindings), for the context menus' shortcut glyphs.
    static let shared = KeyBindingRegistry()

    convenience init() {
        self.init(defaults: KeyBindingDefaults.mac, file: JSONStore("keybindings.json"))
    }

    private var eventContext: KeyEventContext {
        if let value = KeyEventContext.contexts.object(forKey: self) { return value }
        let value = KeyEventContext()
        KeyEventContext.contexts.setObject(value, forKey: self)
        return value
    }

    var textFieldHasKey: (NSEvent) -> Bool {
        get { eventContext.textFieldHasKey }
        set { eventContext.textFieldHasKey = newValue }
    }

    var recordingWindow: NSWindow? {
        get { eventContext.recordingWindow }
        set { eventContext.recordingWindow = newValue }
    }

    var shortcutContext: (NSEvent) -> SharedShortcut.Context {
        get { eventContext.shortcutContext }
        set { eventContext.shortcutContext = newValue }
    }

    /// Some macOS commands, including Quit and Copy, have a menu item but no KeyAction.
    func menuConflict(_ chord: Shortcut, in menu: NSMenu?) -> String? {
        for item in menu?.items ?? [] {
            if let submenu = item.submenu, let title = menuConflict(chord, in: submenu) { return title }
            if chord.matchesMenuEquivalent(item.keyEquivalent, modifiers: item.keyEquivalentModifierMask.rawValue) {
                return item.title
            }
        }
        return nil
    }

    /// A shortcut match plus whether another offered command sits ahead of it in registry order
    /// (and in AppKit's menu bar, which must be skipped so the earlier item does not claim the key).
    struct ResolvedAction {
        var action: KeyAction
        var bypassesMenuBar: Bool
    }

    /// Resolves `event` to the command it runs, disambiguating shared shortcuts by `shortcutContext` (#2368).
    func resolvedAction(for event: NSEvent) -> ResolvedAction? {
        guard let press = Shortcut.press(event) else { return nil }
        // Exit's keys are read where it acts (a Peek, the window's full screen), never as a command's (#1512).
        let matching = KeyChord.matches(in: actions,
                                        chords: { self.offers($0.id) && ExitShortcut.isLookedUpByKey($0.id) ? $0.shortcuts : [] },
                                        press: press, typable: KeyboardLayoutCharacters.types)
        guard !matching.isEmpty else { return tabAction(for: event, press: press).map { ResolvedAction(action: $0, bypassesMenuBar: false) } }
        if matching.count == 1 { return ResolvedAction(action: matching[0], bypassesMenuBar: false) }
        let ids = matching.map(\.id)
        guard let chosenID = SharedShortcut.pick(from: ids, context: shortcutContext(event)),
              let chosen = matching.first(where: { $0.id == chosenID }) else { return nil }
        return ResolvedAction(action: chosen, bypassesMenuBar: SharedShortcut.bypassesMenuBar(chosen: chosenID, matching: ids))
    }

    /// The pinned tab or favorite a key press switches to, once no command has it.
    private func tabAction(for event: NSEvent, press: KeyChord.Press) -> KeyAction? {
        guard !tabActions.isEmpty, PinnedTabShortcut.hasModifier(press.modifiers),
              let action = KeyChord.first(in: tabActions, chords: { $0.shortcuts }, press: press, typable: KeyboardLayoutCharacters.types),
              !PinnedTabShortcut.leavesKeyToEditor(press.modifiers) || !textFieldHasKey(event),
              let tab = PinnedTabShortcut.tabID(for: action.id), canSwitchToTab(tab) else { return nil }
        return action
    }

    /// The action a key press runs: the first one offered whose shortcut it types, else the first one
    /// whose key sits where the press's does (KeyChord.matches), disambiguated by `shortcutContext`
    /// when commands share a shortcut (#2368). A command not offered leaves its keys to the page and
    /// to the other commands.
    func action(for event: NSEvent) -> KeyAction? {
        resolvedAction(for: event)?.action
    }

    /// Arc's Exit (#1512): whether `event` is its keys (⎋ unless the user gave it others; none, nothing exits by key).
    func isExit(_ event: NSEvent) -> Bool {
        guard let press = Shortcut.press(event) else { return false }
        return ExitShortcut.matches(press, chords: action(ExitShortcut.id)?.shortcuts ?? [], typable: KeyboardLayoutCharacters.types)
    }

    /// The keys the full-screen toasts show for Exit, nil when it has none.
    var exitKeys: String? { ExitShortcut.keys(action(ExitShortcut.id)?.shortcuts ?? []) }
}

extension NSMenuItem {
    /// Shows a command's shortcut on the right of a context-menu row, as the menu bar does,
    /// following the user's overrides. Shortcut.key is already unshifted ("r" for ⇧⌘R), which
    /// is what keyEquivalent wants.
    @MainActor func showShortcut(of id: String) {
        guard let s = KeyBindingRegistry.shared.action(id)?.primary else { return }
        keyEquivalent = s.key
        keyEquivalentModifierMask = s.flags
    }
}

extension KeyBindingRegistry {
    /// What the command bar offers (SuggestionEngine), in menu order, with the user's shortcuts.
    var commandBarCommands: [CommandBarCommand] { barCommands(display: \.display) }
}
