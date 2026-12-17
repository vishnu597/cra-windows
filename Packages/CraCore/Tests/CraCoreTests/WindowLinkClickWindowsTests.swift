import CraCore
import Testing

/// Windows' clicks in a Peek or a Little Window (#1771): Ctrl is ⌘, Alt is ⌥, and the tab Chromium asks for after a
/// click goes where the click's keys say.
struct WindowLinkClickWindowsTests {
    static let link = "https://example.com/next"
    static let shift = 1, ctrl = 2, alt = 4, middle = WindowLinkClick.windowsMiddleButton

    static func newTab(_ bits: Int, background: Bool, age: Double = 0.2, url: String = link,
                       in place: WindowLinkClick.Place, littleWindowSwitch: Bool = true) -> WindowLinkClick.Outcome? {
        WindowLinkClick.windowsNewTab(url, inBackground: background, clickModifiers: WindowLinkClick.modifiers(windowsKeys: bits),
                                      clickAge: age, in: place, littleWindowSwitch: littleWindowSwitch)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func windowsKeysReadAsTheMacsClickKeys() {
        typealias M = KeyChord.Modifiers
        #expect(WindowLinkClick.modifiers(windowsKeys: 0) == 0)
        #expect(WindowLinkClick.modifiers(windowsKeys: Self.shift) == M.shift.rawValue)
        #expect(WindowLinkClick.modifiers(windowsKeys: Self.ctrl) == M.command.rawValue)
        #expect(WindowLinkClick.modifiers(windowsKeys: Self.alt) == M.option.rawValue)
        #expect(WindowLinkClick.modifiers(windowsKeys: Self.ctrl | Self.alt) == M([.option, .command]).rawValue)
        #expect(WindowLinkClick.modifiers(windowsKeys: Self.middle) == 0)
        #expect(WindowLinkClick.modifiers(windowsKeys: Self.middle | Self.shift) == M.shift.rawValue)
    }

    /// Shift-click in a Peek or a Little Window opens a new window; Alt-click in a Peek closes it into Split View with
    /// its tab; Ctrl+Alt-click opens a Little Window with the switch on (Split View off). In a Little Window, Alt loads
    /// in it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func theClicksKeysDecideOnWindows() {
        func outcome(_ bits: Int, _ place: WindowLinkClick.Place, switchOn: Bool = true) -> WindowLinkClick.Outcome? {
            WindowLinkClick.outcome(of: Self.link, clickModifiers: WindowLinkClick.modifiers(windowsKeys: bits), clickAge: 0.3,
                                    in: place, littleWindowSwitch: switchOn)
        }
        #expect(outcome(Self.shift, .peek) == .newWindow)
        #expect(outcome(Self.shift, .littleWindow) == .newWindow)
        #expect(outcome(Self.alt, .peek) == .splitWithTab)
        #expect(outcome(Self.alt, .littleWindow) == .loadsHere)
        #expect(outcome(Self.ctrl | Self.alt, .peek) == .littleWindow)
        #expect(outcome(Self.ctrl | Self.alt, .peek, switchOn: false) == .splitWithTab)
        #expect(outcome(Self.ctrl | Self.alt, .littleWindow) == .littleWindow)
        #expect(outcome(Self.ctrl | Self.alt, .littleWindow, switchOn: false) == .loadsHere)
        // A plain Ctrl-click is Chromium's tab behind: the keys alone don't say.
        #expect(outcome(Self.ctrl, .peek) == nil)
    }

    /// A Ctrl-click or a middle click in a Little Window loads the link in it, and so does Ctrl+Shift-click, as in Arc
    /// 1.178; Cra opened one more Little Window each time. A Peek's stay tabs in its window.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aLittleWindowsTabClicksLoadInIt() {
        #expect(Self.newTab(Self.ctrl, background: true, in: .littleWindow) == .loadsHere)
        #expect(Self.newTab(Self.middle, background: true, in: .littleWindow) == .loadsHere)
        #expect(Self.newTab(Self.ctrl | Self.shift, background: false, in: .littleWindow) == .loadsHere)
        #expect(Self.newTab(Self.ctrl, background: true, in: .peek) == nil)
        #expect(Self.newTab(Self.ctrl | Self.shift, background: false, in: .peek) == nil)
    }

    /// Ctrl+Alt-click, Chromium's split view, comes as a tab where a Peek or a Little Window offers no split: it opens
    /// a Little Window with the switch on, else the Peek's Split View or the Little Window's own page.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aCtrlAltClicksTabOpensALittleWindow() {
        #expect(Self.newTab(Self.ctrl | Self.alt, background: false, in: .peek) == .littleWindow)
        #expect(Self.newTab(Self.ctrl | Self.alt, background: false, in: .peek, littleWindowSwitch: false) == .splitWithTab)
        #expect(Self.newTab(Self.ctrl | Self.alt, background: false, in: .littleWindow) == .littleWindow)
        #expect(Self.newTab(Self.ctrl | Self.alt, background: false, in: .littleWindow, littleWindowSwitch: false) == .loadsHere)
    }

    /// The page menu's Open Link in New Tab asks with no click of the page's (the menu took it): as before, so a Little
    /// Window's opens another one. A click long ago, or a page that isn't one a window opens, too.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func withoutAFreshClickATabGoesAsBefore() {
        #expect(Self.newTab(0, background: true, age: -1, in: .littleWindow) == nil)
        #expect(Self.newTab(Self.ctrl, background: true, age: 5, in: .littleWindow) == nil)
        #expect(Self.newTab(Self.ctrl, background: true, url: "about:blank", in: .littleWindow) == nil)
        #expect(Self.newTab(Self.ctrl, background: true, url: "mailto:a@example.com", in: .littleWindow) == nil)
    }
}
