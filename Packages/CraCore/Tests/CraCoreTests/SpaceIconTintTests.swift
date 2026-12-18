import CraCore
import Foundation
import Testing

/// A space's own picture can take the theme's ink.
struct SpaceIconTintTests {
    private func px(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> [UInt8] {
        // Premultiplied, as a bitmap holds it.
        [UInt8(Int(r) * Int(a) / 255), UInt8(Int(g) * Int(a) / 255), UInt8(Int(b) * Int(a) / 255), a]
    }

    @Test func aOneColourPictureWithSoftEdgesIsOneColour() {
        let logo = px(200, 30, 30, 255) + px(200, 30, 30, 120) + px(0, 0, 0, 0) + px(255, 255, 255, 10)
        #expect(SpaceIconTint.isOneColor(rgba: logo))
        #expect(!SpaceIconTint.isOneColor(rgba: px(200, 30, 30, 255) + px(30, 30, 200, 255)))
        #expect(!SpaceIconTint.isOneColor(rgba: px(0, 0, 0, 0)))
    }

    /// Windows draws a tinted picture in the theme's ink itself (#1847): every pixel the ink's colour at its own coverage.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1847"))
    func aTintedPictureTakesTheInkAtItsCoverage() {
        let logo = px(200, 30, 30, 255) + px(10, 200, 30, 128) + px(0, 0, 0, 0)
        let white = SpaceIconTint.tinted(logo, ink: (1, 1, 1))
        #expect(white == [255, 255, 255, 255, 128, 128, 128, 128, 0, 0, 0, 0])
        let ink = SpaceIconTint.tinted(logo, ink: (0.2, 0.1, 0))
        #expect(Array(ink.prefix(4)) == [51, 26, 0, 255])
        #expect(ink[7] == 128 && ink[4] == 26, "the soft pixel keeps its coverage")
    }

    @Test func anotherPictureClearsTheTint() throws {
        var space = Space(id: UUID(), title: "S", emoji: "", theme: SpaceTheme(colors: ["#D1D1D6"], intensity: 0, noise: 0, appearance: "light"), favoritesContainerID: UUID(), pinnedContainerID: UUID(),
                          todayContainerID: UUID(), createdAt: Date())
        space.icon = SpaceIcon.image(Data([1]))
        space.iconImageTinted = true
        #expect(space.tintsIconImage)
        let saved = try JSONDecoder().decode(Space.self, from: JSONEncoder().encode(space))
        #expect(saved.tintsIconImage)
        space.icon = SpaceIcon.image(Data([2]))
        #expect(!space.tintsIconImage)
        space.iconImageTinted = true
        space.icon = SpaceIcon.symbol("star")
        #expect(!space.tintsIconImage)
    }
}
