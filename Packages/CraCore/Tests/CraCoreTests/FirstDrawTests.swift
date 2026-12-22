import CraCore
import Testing

/// The onboarding card opened white for 0.3 s before the first launch's intro (GitHub #1877, found on a PC).
struct FirstDrawTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1877"))
    func theWindowWaitsForItsContentsFirstFrame() {
        var draw = FirstDraw()
        // Frames of Cra's other windows, before the card's content is in its window, don't count.
        for _ in 0..<10 {
            let shown = draw.frame(loaded: false)
            #expect(!shown)
        }
        let shown = (0..<5).map { _ in draw.frame(loaded: true) }
        #expect(shown == [false, false, true, false, false])
        let late = draw.timeUp()
        #expect(!late)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1877"))
    func theWindowShowsWithoutFramesToo() {
        var draw = FirstDraw()
        let first = draw.timeUp()
        #expect(first)
        #expect(draw.isShown)
        let again = draw.timeUp()
        let frames = (0..<5).map { _ in draw.frame(loaded: true) }
        #expect(!again)
        #expect(!frames.contains(true))
        #expect(FirstDraw.limit <= 1)
    }
}
