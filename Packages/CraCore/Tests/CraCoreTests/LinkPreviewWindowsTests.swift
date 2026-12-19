import CraCore
import Testing

/// Windows' keys name the click they make there (#1771): Ctrl is the Mac's ⌘, Alt its ⌥.
struct LinkPreviewWindowsTests {
    private func words(_ keys: Int, surface: LinkPreview.Surface = .tab, littleWindow: Bool = true) -> String {
        LinkPreview.text("https://example.com/a", modifiers: LinkPreview.modifiers(windowsKeys: keys), surface: surface,
                         peekOnShiftClick: true, optionCommandOpensLittleWindow: littleWindow).string
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func windowsKeysNameTheirClicks() {
        #expect(words(0) == "example.com/a")
        #expect(words(1) == "Open https://example.com/a in Peek")
        #expect(words(2) == "Open https://example.com/a in a new tab")
        #expect(words(3) == "Open https://example.com/a in a new tab and focus it")
        #expect(words(4) == "Open https://example.com/a in Split View")
        #expect(words(1, surface: .peek) == "Open https://example.com/a in a new window")
    }

    @Test func ctrlAltNamesTheLittleWindow() {
        #expect(words(6) == "Open https://example.com/a in a Little Window")
        #expect(words(6, littleWindow: false) == "Open https://example.com/a in Split View")
    }
}
