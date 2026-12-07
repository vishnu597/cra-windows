extension CommandBarSelectionKeys {
    /// The command bar takes its navigation before Windows' app shortcuts (#1102). Outside it,
    /// Ctrl+J is Downloads; Ctrl+N/P keep their Windows bindings instead of becoming row aliases.
    public enum WindowsRoute: Equatable, Sendable {
        case move(Int)
        case shortcuts
        /// A repeated app shortcut stays with the page, as before; Ctrl+Tab is the exception.
        case pass
    }

    public static func route(windowsVirtualKey: Int32, modifiers: KeyChord.Modifiers,
                             visible: Bool, isRepeat: Bool = false) -> WindowsRoute {
        let chord = KeyChord(windowsVirtualKey: windowsVirtualKey, control: modifiers.contains(.control),
                             shift: modifiers.contains(.shift), alt: modifiers.contains(.option),
                             windows: modifiers.contains(.command))
        if visible, let step = step(character: chord?.key, controlOnly: modifiers == .control) {
            return .move(step)
        }
        return !isRepeat || windowsVirtualKey == 0x09 ? .shortcuts : .pass
    }
}
