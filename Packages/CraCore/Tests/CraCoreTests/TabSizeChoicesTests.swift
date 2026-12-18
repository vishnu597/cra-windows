import CraCore
import Testing

/// Windows' Tab size pop-ups offer the Mac sliders' stops (Discussions #637, Ideas #1755).
struct TabSizeChoicesTests {
    @Test func thePopUpsOfferEverySliderStopAndArcs() {
        #expect(TabSize.heightChoices.first == 28 && TabSize.heightChoices.last == 44 && TabSize.heightChoices.count == 17)
        #expect(TabSize.textChoices == [11, 12, 13, 14, 15, 16])
        #expect(CornerRoundness.percentChoices.count == 21)
        #expect(TabSize.heightChoices.contains(TabSize.arcHeight))
        #expect(TabSize.textChoices.contains(TabSize.arcText))
        #expect(CornerRoundness.percentChoices.contains(CornerRoundness.arcPercent))
        // Each stop is one a stored value clamps to, so the pop-up always shows a choice.
        #expect(TabSize.heightChoices.allSatisfy { TabSize.clampedHeight($0) == $0 })
        #expect(CornerRoundness.percentChoices.allSatisfy { CornerRoundness.clampedPercent($0) == $0 })
    }
}
