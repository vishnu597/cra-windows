import CraCore
import Foundation
import Testing

struct CompactTabTitleTests {
    private func answer(_ title: String, cells: Int) -> String? {
        let key = ResponsiveTitle.Key(title: title, widthClass: cells / 2)
        return CompactTabTitle.answer(for: key) { Double($0.count * 8) }
    }

    @Test func keepsTheSubjectOnEitherSideOfAServiceName() {
        #expect(answer("Install on Windows — Documentation", cells: 18) == "Install on Windows")
        #expect(answer("Docs | Install on Windows", cells: 18) == "Install on Windows")
        #expect(answer("3 updates — Example Mail", cells: 12) == "3 updates")
        #expect(answer("GitHub | Private", cells: 10) == nil)
        #expect(answer("Already fits", cells: 20) == nil)
    }

    @Test func aMiddleOmissionPreservesEndingNumbersAndDoesNotSplitGraphemes() {
        #expect(answer("Build for the December update #740", cells: 14) == "Build … #740")
        let jp = answer("日本語のブラウザ設定を確認する方法", cells: 10)
        #expect(jp?.hasPrefix("日本") == true && jp?.hasSuffix("方法") == true)
        #expect(jp?.contains("…") == true && (jp?.count ?? 20) <= 10)
        #expect(answer("URLwithnospacesorbreaks", cells: 8) == nil)
        #expect(answer("Title\nfake suffix", cells: 10) == nil)
        #expect(answer(String(repeating: "word ", count: 512), cells: 18) == nil)
    }

    @Test func cachedBoardAnswerDoesNotLeakIntoAnotherPage() {
        let measure: (String) -> Double = { Double($0.count * 8) }
        var board = ResponsiveTitleBoard<Int>(measure: measure)
        let title = "Issue summary | Example Site"
        #expect(board.show(1, title: title, page: "a", width: 128, now: 0) == title)
        guard case .ask(let q) = board.step(now: 0) else { Issue.record("Expected an overflowing row"); return }
        board.answered(q, with: CompactTabTitle.answer(for: q.key, measure: measure))
        #expect(board.step(now: 0) == .change([1: "Issue summary"]))
        #expect(board.show(1, title: "Site B", page: "b", width: 128, now: 1) == "Site B")
        #expect(board.step(now: 1) == .wait)
    }
}
