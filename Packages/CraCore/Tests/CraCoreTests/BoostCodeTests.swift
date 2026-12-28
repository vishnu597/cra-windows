import Foundation
import Testing
@testable import CraCore

struct BoostCodeTests {
    @Test func cssColors() {
        #expect(BoostCode.CSSColor("#abc")?.literal == "#aabbcc")
        #expect(BoostCode.CSSColor("#FA5B")?.literal == "#ffaa55bb")
        #expect(BoostCode.CSSColor("#8700ed")?.literal == "#8700ed")
        #expect(BoostCode.CSSColor("#5162bd00")?.literal == "#5162bd00")
        #expect(BoostCode.CSSColor("#fafaf") == nil)
        #expect(BoostCode.CSSColor("#xxxx") == nil)
        let spans = BoostCode.css.spans("#abc { color: #abc; background: #abcd; /* #abc */ }")
        #expect(spans.filter { $0.kind == .hex }.count == 2)
    }

    @Test func cssColorAtCaret() throws {
        let source = "/* ✨🎨 #abc */ #abc { color: #1234; content: '#abc' }"
        let hex = (source as NSString).range(of: "#1234")
        for pos in hex.location...NSMaxRange(hex) {
            #expect(BoostCode.css.colorRange(in: source, selection: NSRange(location: pos, length: 0)) == hex)
        }
        #expect(BoostCode.css.colorRange(in: source, selection: hex) == hex)
        #expect(BoostCode.js.colorRange(in: source, selection: hex) == nil)
        #expect(BoostCode.css.colorRange(in: source, selection: NSRange(location: hex.location, length: 6)) == nil)
        #expect(BoostCode.css.colorRange(in: source, selection: NSRange(location: NSNotFound, length: 0)) == nil)
        for range in ["#abc */", "#abc {", "#abc'"].map({ (source as NSString).range(of: $0) }) {
            #expect(BoostCode.css.colorRange(in: source, selection: NSRange(location: range.location, length: 4)) == nil)
        }
        let old = try #require(BoostCode.CSSColor((source as NSString).substring(with: hex)))
        var new = try #require(BoostCode.CSSColor(FavoriteTileColors.hex(rgb: 0x3366aa)))
        new.opacity = old.opacity
        #expect(new.literal == "#3366aa44")
    }

    @Test func important() {
        let css = BoostCode.css
        for start in ["!", "!i", "!IMP", "imp"] {
            let line = "article { display: none " + start
            #expect(css.suggestions(line) == ["!important"])
            #expect(css.prefix(line) == start)
        }
        #expect(css.suggestions("a { color: red!imp") == ["!important"])
        #expect(css.suggestions("a { color: red !important").isEmpty)
        #expect(css.suggestions("a { color: red !important !").isEmpty)
        #expect(css.suggestions("a { !im").isEmpty)
        #expect(css.suggestions("a { color: !").isEmpty)
        #expect(css.suggestions("a { /* color: red !im").isEmpty)
        #expect(css.suggestions("a { content: 'text !").isEmpty)
        #expect(css.suggestions("a { background: url(x!").isEmpty)
        #expect(css.suggestions("a { opacity: .8; color: var(--ink) !").first == "!important")
        #expect(!BoostCode.js.suggestions("if (!im").contains("!important"))
        #expect(css.spans("a { color: red !important; }").last?.kind == .keyword)
    }

    @Test func cssCompletion() {
        let css = BoostCode.css
        #expect(css.suggestions("article { bac").first == "background-color")
        #expect(css.suggestions("article { display: ").contains("flex"))
        #expect(css.suggestions("body { /* dis").isEmpty)
        #expect(css.suggestions("a { content: \"col").isEmpty)
        #expect(css.suggestions("a { color: red; dis").first == "display")
        #expect(css.suggestions("a { color: red; }").isEmpty)
    }

    @Test func javascriptCompletion() {
        #expect(BoostCode.js.suggestions("document.").contains("querySelector"))
        #expect(BoostCode.js.suggestions("console.lo") == ["log"])
        #expect(BoostCode.js.suggestions("const node = 1; no").contains("node"))
        #expect(BoostCode.js.suggestions("// document.").isEmpty)
    }

    @Test func syntax() {
        let css = "/* 🌴 */ article { color: #fed; }"
        let spans = BoostCode.css.spans(css)
        #expect(spans.map(\.kind) == [.comment, .selector, .property, .hex])
        #expect((css as NSString).substring(with: spans.last!.range) == "#fed")
        #expect(BoostCode.js.spans("const el = document.querySelector('a'); // test").map(\.kind) == [.keyword, .string, .comment])
    }
}
