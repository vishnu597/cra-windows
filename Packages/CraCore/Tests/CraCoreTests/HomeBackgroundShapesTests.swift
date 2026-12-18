import CraCore
import Foundation
import Testing

/// #1684 as Windows draws it: Cra's pictures as a gradient and the C, and the means the page's look is read by.
struct HomeBackgroundShapesTests {
    @Test func onlyCrasOwnPicturesAreDrawn() {
        for kind in HomeBackground.Kind.allCases {
            #expect((HomeBackgroundShapes.layers(kind, palette: []) != nil) == kind.isDrawn)
        }
        #expect(HomeBackgroundShapes.layers(.sand, palette: [])?.ribbonColors.isEmpty == true)
        #expect(HomeBackgroundShapes.layers(.ribbons, palette: [])?.ribbonColors.count == 4)
        #expect(HomeBackgroundShapes.layers(.dusk, palette: [])?.glow == true)
    }

    /// The C sits in the bottom right corner, cropped by the page's edges, as large as the page's shorter side allows.
    @Test func theCSitsInTheBottomRightCorner() {
        let c = HomeBackgroundShapes.c(width: 1000, height: 800)
        #expect(c.radius == 200)
        #expect(c.centerX == 970 && c.centerY == 740)
        #expect(c.lineWidth == 120)
        let tall = HomeBackgroundShapes.c(width: 600, height: 2000)
        #expect(tall.radius == 120)
        // Each ribbon runs along the circle from its angle to its angle.
        for i in HomeBackgroundShapes.ribbons.indices {
            let points = HomeBackgroundShapes.ribbonPoints(i, c: c, steps: 12)
            #expect(points.count == 13)
            for p in points {
                let r = ((p.x - c.centerX) * (p.x - c.centerX) + (p.y - c.centerY) * (p.y - c.centerY)).squareRoot()
                #expect(abs(r - c.radius) < 0.001)
            }
        }
    }

    /// Space Colors: one colour becomes four ribbons, each a step deeper; four colours are taken as they are.
    @Test func spaceColorsMakesFourRibbonsFromAnyPalette() throws {
        let red = RGB(1, 0, 0)
        let one = try #require(HomeBackgroundShapes.layers(.spaceColors, palette: [red]))
        #expect(one.ribbonColors.count == 4)
        #expect(one.ribbonColors[0] == red)
        #expect(one.ribbonColors[3].r < one.ribbonColors[1].r)
        #expect(abs(one.gradient[0].g - 0.82) < 0.0001)
        let four = [RGB(1, 0, 0), RGB(0, 1, 0), RGB(0, 0, 1), RGB(1, 1, 0)]
        #expect(try #require(HomeBackgroundShapes.layers(.spaceColors, palette: four)).ribbonColors == four)
        // No colours: a grey stand-in.
        #expect(try #require(HomeBackgroundShapes.layers(.spaceColors, palette: [])).ribbonColors[0] == RGB(0.5, 0.5, 0.5))
    }

    @Test func gradientRunsThroughItsColoursInOrder() {
        let colors = [RGB(0, 0, 0), RGB(1, 1, 1), RGB(0, 0, 0)]
        #expect(HomeBackgroundShapes.gradientColor(colors, at: 0) == RGB(0, 0, 0))
        #expect(HomeBackgroundShapes.gradientColor(colors, at: 0.5) == RGB(1, 1, 1))
        #expect(HomeBackgroundShapes.gradientColor(colors, at: 1) == RGB(0, 0, 0))
        #expect(HomeBackgroundShapes.gradientColor(colors, at: -3) == RGB(0, 0, 0))
        #expect(abs(HomeBackgroundShapes.gradientColor(colors, at: 0.25).r - 0.5) < 0.0001)
    }

    /// Sand reads with dark text and a light veil; Dusk with white text and a dark one (HomeBackground.look).
    @Test func sandIsLightAndDuskIsDark() throws {
        let sand = try #require(HomeBackgroundShapes.mean(.sand, palette: [], width: 1200, height: 800))
        #expect(sand.r <= HomeBackgroundShapes.sandLight.r + 0.001 && sand.r >= HomeBackgroundShapes.sandDeep.r - 0.001)
        #expect(HomeBackground.look(mean: sand).light)
        let dusk = try #require(HomeBackgroundShapes.mean(.dusk, palette: [], width: 1200, height: 800))
        #expect(!HomeBackground.look(mean: dusk).light)
        #expect(HomeBackgroundShapes.mean(.wallpaper, palette: [], width: 1200, height: 800) == nil)
        // The C's ribbons pull Ribbons' mean away from bare sand.
        let ribbons = try #require(HomeBackgroundShapes.mean(.ribbons, palette: [], width: 1200, height: 800))
        #expect(ribbons != sand)
    }

    /// A ribbon's colour shows on the circle, the ground off it.
    @Test func ribbonsCoverTheirArc() throws {
        let layers = try #require(HomeBackgroundShapes.layers(.ribbons, palette: []))
        let c = HomeBackgroundShapes.c(width: 1000, height: 800)
        // The blue ribbon's middle (275°), drawn last.
        let a = 275 * Double.pi / 180
        let on = HomeBackgroundShapes.color(layers, x: c.centerX + c.radius * cos(a), y: c.centerY + c.radius * sin(a), width: 1000, height: 800)
        #expect(on.b > on.r)
        let off = HomeBackgroundShapes.color(layers, x: 10, y: 10, width: 1000, height: 800)
        #expect(abs(off.r - HomeBackgroundShapes.sandLight.r) < 0.01 && abs(off.b - HomeBackgroundShapes.sandLight.b) < 0.01)
    }

    /// A picture's mean: see-through parts count as white, as on the Mac.
    @Test func pictureMeanCountsSeeThroughAsWhite() throws {
        let black: [UInt8] = [0, 0, 0, 255, 0, 0, 0, 255]
        let m = try #require(HomeBackgroundShapes.mean(bgra: black, width: 2, height: 1))
        #expect(m.r == 0 && m.g == 0 && m.b == 0)
        let clear: [UInt8] = [0, 0, 0, 0]
        let w = try #require(HomeBackgroundShapes.mean(bgra: clear, width: 1, height: 1))
        #expect(w.r == 1 && w.g == 1 && w.b == 1)
        // Blue and red premultiplied, opaque: purple on average.
        let two: [UInt8] = [255, 0, 0, 255, 0, 0, 255, 255]
        let p = try #require(HomeBackgroundShapes.mean(bgra: two, width: 2, height: 1))
        #expect(p.r == 0.5 && p.b == 0.5 && p.g == 0)
        #expect(HomeBackgroundShapes.mean(bgra: [1, 2], width: 1, height: 1) == nil)
    }
}
