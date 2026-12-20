import Foundation
import Testing
@testable import CraCore

/// The Boost editor reacts to the pointer and moves like Arc's (GitHub #1045).
struct BoostEditorLookTests {
    /// PC test, 18 Dec 2026: the 588 DIP panel at 215 ran 22 DIPs past a window with a 781 DIP client area.
    @Test func windowsPanelStaysInsideTheWindow() {
        #expect(BoostEditorLook.windowsTop(clientHeight: 1000, panelHeight: 588) == 215)
        let top = BoostEditorLook.windowsTop(clientHeight: 781, panelHeight: 588)
        #expect(top == 183)
        #expect(top + 588 <= 781 - 10)
        #expect(BoostEditorLook.windowsTop(clientHeight: 400, panelHeight: 588) == 10)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1045"))
    func buttonsDarkenUnderThePointerAsArcs() {
        #expect(BoostEditorLook.buttonFill(hovered: false) == .init(235, 235, 237))
        #expect(BoostEditorLook.buttonFill(hovered: true) == .init(223, 223, 224))
        #expect(BoostEditorLook.done == .init(171, 171, 172) && BoostEditorLook.doneHover == .init(147, 147, 148))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1045"))
    func aFontCellShowsADiscPickedOrUnderThePointer() {
        #expect(BoostEditorLook.fontDisc(picked: false, hovered: false) == nil)
        #expect(BoostEditorLook.fontDisc(picked: false, hovered: true) == .init(236, 236, 236))
        #expect(BoostEditorLook.fontDisc(picked: true, hovered: true) == .init(217, 217, 217), "the picked disc stays under the pointer")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1045"))
    func thePanelMovesByItsBackgroundAndOpensInItsPlace() {
        #expect(BoostEditorLook.movableByBackground && !BoostEditorLook.remembersPosition)
        #expect(BoostEditorLook.panel == .init(253, 253, 255) && BoostEditorLook.header == .init(245, 245, 247))
    }
}
