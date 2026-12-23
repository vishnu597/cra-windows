import CraCore
import Testing

/// The page area blinked white at launch on a dark PC (third PC test, 22 Dec 2026): Arc's is black until the page draws.
struct PageCanvasTests {
    @Test func blackWhileWebsitesAreDark() {
        #expect(PageCanvas.rgb(loading: "https://example.com/", websitesDark: true) == 0x000000)
        #expect(PageCanvas.rgb(loading: "https://example.com/", websitesDark: false) == nil)
        // It would stay black: a blank page never draws.
        #expect(PageCanvas.rgb(loading: "about:blank", websitesDark: true) == nil)
        #expect(PageCanvas.rgb(loading: "", websitesDark: true) == nil)
    }

    @Test func itStaysUntilThePageDraws() {
        var canvas = PageCanvas()
        #expect(canvas.step(after: .shown) == .keep)
        #expect(canvas.step(after: .committed) == .watch)
        // A web app that draws after its load has ended.
        #expect(canvas.step(after: .loadingEnded) == .keep)
        #expect(canvas.step(after: .painted) == .end)
    }

    @Test func aPageThatGoesOnIsAskedAgain() {
        var canvas = PageCanvas()
        #expect(canvas.step(after: .committed) == .watch)
        #expect(canvas.step(after: .committed) == .watch)
    }

    @Test func aLoadWithoutAPageEndsIt() {
        var canvas = PageCanvas()
        #expect(canvas.step(after: .loadingStarted) == .wait)
        #expect(canvas.step(after: .loadingEnded) == .limit(PageHandover.paintCheckInterval))
        #expect(canvas.step(after: .limitReached(onScreen: true)) == .end)
    }

    /// A Peek, a Little Window and a link's own tab turned grey while the server was slow (fourth PC test, 22 Dec 2026).
    @Test func theEmptyStartsEndIsNotThePages() {
        var canvas = PageCanvas()
        #expect(canvas.step(after: .loadingEnded) == .limit(PageHandover.paintCheckInterval))
        #expect(canvas.step(after: .loadingStarted) == .wait)
        #expect(canvas.step(after: .committed) == .watch)
        #expect(canvas.step(after: .loadingStarted) == .keep)
    }

    @Test func theLimitCountsOnlyWhileThePageCanDraw() {
        var canvas = PageCanvas()
        _ = canvas.step(after: .committed)
        #expect(canvas.step(after: .limitReached(onScreen: false)) == .keep)
        #expect(canvas.step(after: .shown) == .limit(PageHandover.holdLimit))
        #expect(canvas.step(after: .limitReached(onScreen: true)) == .end)
    }
}
