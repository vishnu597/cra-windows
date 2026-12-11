import CraCore
import Testing

struct LiveFolderPluginIconTintTests {
    @Test func theRootTakesTheColourThatPathsWithoutOneInherit() {
        let svg = ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><circle r="1.8"/><path d="M1 1"/></svg>"##
        #expect(LiveFolderPluginIconTint.svg(svg, hex: "#FFFFFF")
            == ##"<svg fill="#FFFFFF" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><circle r="1.8"/><path d="M1 1"/></svg>"##)
    }

    @Test func everyFillAndStrokeButNoneTakesIt() {
        let svg = ##"<svg viewBox="0 0 16 16" fill="none"><g fill="black"><path stroke='#000' d="M1 1"/></g><path fill="none" d="M2 2"/></svg>"##
        #expect(LiveFolderPluginIconTint.svg(svg, hex: "#123456")
            == ##"<svg viewBox="0 0 16 16" fill="none"><g fill="#123456"><path stroke='#123456' d="M1 1"/></g><path fill="none" d="M2 2"/></svg>"##)
    }

    @Test func textWithoutAnSVGTagIsLeftAsItIs() {
        #expect(LiveFolderPluginIconTint.svg("not an icon", hex: "#000000") == "not an icon")
    }
}
