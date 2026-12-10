import CraCore
import Foundation
import Testing

/// Windows' keys for the window's own full screen (#1398's toast and Esc, reached with F11 there).
struct WindowFullscreenKeyTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func f11AloneTogglesAndItsRepeatsDont() {
        #expect(WindowFullscreenKey.toggles(key: 0x7A, control: false, shift: false, alt: false, isRepeat: false))
        // Held down: one toggle, not a flicker.
        #expect(!WindowFullscreenKey.toggles(key: 0x7A, control: false, shift: false, alt: false, isRepeat: true))
        // With a modifier it is someone else's (Ctrl+F11, Shift+F11), and F10, Esc never toggle.
        #expect(!WindowFullscreenKey.toggles(key: 0x7A, control: true, shift: false, alt: false, isRepeat: false))
        #expect(!WindowFullscreenKey.toggles(key: 0x7A, control: false, shift: true, alt: false, isRepeat: false))
        #expect(!WindowFullscreenKey.toggles(key: 0x7A, control: false, shift: false, alt: true, isRepeat: false))
        #expect(!WindowFullscreenKey.toggles(key: 0x79, control: false, shift: false, alt: false, isRepeat: false))
        #expect(!WindowFullscreenKey.toggles(key: 0x1B, control: false, shift: false, alt: false, isRepeat: false))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func onlyAPlainEscCounts() {
        #expect(WindowFullscreenKey.isEscape(key: 0x1B, control: false, shift: false, alt: false))
        #expect(!WindowFullscreenKey.isEscape(key: 0x1B, control: true, shift: false, alt: false))
        #expect(!WindowFullscreenKey.isEscape(key: 0x1B, control: false, shift: true, alt: false))
        #expect(!WindowFullscreenKey.isEscape(key: 0x1B, control: false, shift: false, alt: true))
        #expect(!WindowFullscreenKey.isEscape(key: 0x7A, control: false, shift: false, alt: false))
    }

    /// Windows' toast has no key cap: the hint is one line, the Mac's cap first.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func theAgainHintReadsAsOneLine() {
        #expect(WindowFullscreenKey.againLine == "⎋ again to exit fullscreen")
    }

    /// F11 in, a press the page leaves alone offers, the next one leaves: the Mac's two presses, through Windows' keys.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func twoEscPressesLeaveTheF11FullScreen() {
        var esc = WindowFullscreenEscape()
        let full = WindowFullscreenEscape.Window(fullscreen: true, pageFullscreen: false, libraryShown: false, pageShown: true)
        let first = esc.press(at: 1, offerTime: ToastStyle.visibleFor, isRepeat: false, origin: .pageLeftIt, window: full)
        #expect(first == .offerAgain)
        let second = esc.press(at: 2, offerTime: ToastStyle.visibleFor, isRepeat: false, origin: .window, window: full)
        #expect(second == .exitFullscreen)
    }
}
