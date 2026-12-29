import CraCore
import Testing

struct WindowsTooltipCapTests {
    @Test func fullWidthBracketsAndNotes() {
        #expect(ArcTooltipRules.split("コピー（Ctrl+Shift+C）") == ("コピー", ["Ctrl", "Shift", "C"]))
        #expect(ArcTooltipRules.split("拷贝网址（⇧⌘C）") == ("拷贝网址", ["⇧", "⌘", "C"]))
        #expect(ArcTooltipRules.split("削除 （Ctrl+Backspace）") == ("削除", ["Ctrl", "Backspace"]))
        #expect(ArcTooltipRules.split("再生（2件）") == ("再生（2件）", []))
    }

    @Test func capsFollowHeldModifiersAndRequireTheWholeShortcut() {
        let keys = ["Ctrl", "Shift", "C"]
        let held = ArcTooltipRules.keyCaps(keys, virtualKey: 0x11, control: true, alt: false, shift: false, win: false)
        #expect(held.pressed == 1 && !held.dismiss && !held.fired)
        let exact = ArcTooltipRules.keyCaps(keys, virtualKey: 0x43, control: true, alt: false, shift: true, win: false)
        #expect(exact.pressed == 7 && exact.fired && !exact.dismiss)
        let extra = ArcTooltipRules.keyCaps(keys, virtualKey: 0x43, control: true, alt: true, shift: true, win: false)
        #expect(extra.dismiss && !extra.fired)
        #expect(ArcTooltipRules.keyCaps(["Ctrl", "+"], virtualKey: 0xBB, control: true, alt: false, shift: true, win: false).fired)
        #expect(ArcTooltipRules.keyCaps(["Esc"], virtualKey: 0x1B, control: false, alt: false, shift: false, win: false).fired)
    }

    @Test func thePointFollowsVerticalFlipsAndLeavesASidewaysButton() {
        let centre = (x: -55.0, y: 410.0)
        #expect(ArcTooltipRules.point(.corner, origin: (-47, 417), centre: centre, pointerY: 420) == .topLeading)
        #expect(ArcTooltipRules.point(.corner, origin: (-97, 390), centre: centre, pointerY: 420) == nil)
        #expect(ArcTooltipRules.point(.cursor, origin: (-140, 390), centre: centre, pointerY: 420) == .bottomLeading)
        #expect(ArcTooltipRules.point(.trailing, origin: (-40, 410), centre: centre, pointerY: 420) == nil)
    }
}
