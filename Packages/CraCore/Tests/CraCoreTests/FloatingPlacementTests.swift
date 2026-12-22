import CraCore
import Testing

/// A window that floats over the page is moved once, and only when it has somewhere to go.
struct FloatingPlacementTests {
    let card = FloatingPlacement(x: 124, y: 720, width: 288, height: 56)

    @Test func theFrameGoesAroundTheClientArea() {
        let now = FloatingPlacement(x: 0, y: 0, width: 216, height: 108)
        let frame = FloatingPlacement.move(client: card, outer: now, inner: (width: 200, height: 100))
        #expect(frame == FloatingPlacement(x: 116, y: 720, width: 304, height: 64))
    }

    /// The Little Window's download card, placed again at every report: white lines and an outline under it.
    @Test func aWindowInItsPlaceIsNotMovedAgain() {
        let now = FloatingPlacement(x: 116, y: 720, width: 304, height: 64)
        #expect(FloatingPlacement.move(client: card, outer: now, inner: (width: 288, height: 56)) == nil)
    }

    @Test func aMoveAloneKeepsTheSize() {
        let now = FloatingPlacement(x: 90, y: 700, width: 304, height: 64)
        let frame = FloatingPlacement.move(client: card, outer: now, inner: (width: 288, height: 56))
        #expect(frame == FloatingPlacement(x: 116, y: 720, width: 304, height: 64))
    }

    @Test func aBorderlessWindowIsItsClientArea() {
        let now = FloatingPlacement(x: 0, y: 0, width: 10, height: 10)
        #expect(FloatingPlacement.move(client: card, outer: now, inner: (width: 10, height: 10)) == card)
        #expect(FloatingPlacement.move(client: card, outer: card, inner: (width: 288, height: 56)) == nil)
    }
}
