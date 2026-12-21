import CraCore
import Foundation
import Testing

/// Windows keeps a picture of the page left over the next one until that one draws (upstream #2070).
struct PageHandoverWindowsTests {
    @Test func thePageIsAskedToAnswerWhenItDraws() throws {
        let params = try #require(try JSONSerialization.jsonObject(with: Data(PageHandover.paintParams.utf8)) as? [String: Any])
        #expect(params["awaitPromise"] as? Bool == true)
        #expect((params["expression"] as? String)?.contains("first-contentful-paint") == true)
    }

    @Test func onlyAYesTakesThePictureAway() {
        #expect(PageHandover.painted(reply: #"{"result":{"type":"boolean","value":true}}"#))
        #expect(!PageHandover.painted(reply: #"{"result":{"type":"boolean","value":false}}"#))
        // The document asked went away before it drew: the next one is asked, the picture stays.
        #expect(!PageHandover.painted(reply: nil))
        #expect(!PageHandover.painted(reply: #"{"result":{"type":"undefined"}}"#))
    }

    @Test func theGapsColourIsReadAsTheBridgeTakesIt() {
        #expect(PageHandover.rgb("#0d1117") == 0x0D1117)
        #expect(PageHandover.rgb("clear") == nil)
        #expect(PageHandover.rgb(nil) == nil)
    }

    @Test func aBlankStartLeavesNothing() {
        #expect(PageHandover.leavesPage(loaded: "https://example.com/"))
        #expect(!PageHandover.leavesPage(loaded: "about:blank"))
        #expect(!PageHandover.leavesPage(loaded: ""))
    }
}
