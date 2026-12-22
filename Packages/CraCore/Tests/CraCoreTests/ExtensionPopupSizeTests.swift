import CraCore
import Foundation
import Testing

/// An extension's popup takes its page's size (PC test, 22 Dec 2026: uBlock Origin Lite's had an empty band).
struct ExtensionPopupSizeTests {
    @Test func aSizeCountsOnceTwoAnswersAgree() {
        var size = ExtensionPopupSize(shown: ExtensionPopupSize.unknown)
        let first = size.measured(CGSize(width: 300, height: 100))
        let growing = size.measured(CGSize(width: 300, height: 410))
        #expect(first == nil && growing == nil && !size.isMeasured)
        let settled = size.measured(CGSize(width: 300, height: 410))
        #expect(settled == CGSize(width: 300, height: 410))
        #expect(size.isMeasured && size.shown == CGSize(width: 300, height: 410))
        let again = size.measured(CGSize(width: 300, height: 410))
        #expect(again == nil, "the window has it already")
    }

    @Test func aPopupThatChangesIsFollowed() {
        var size = ExtensionPopupSize(shown: CGSize(width: 300, height: 410))
        _ = size.measured(CGSize(width: 300, height: 200))
        let shrunk = size.measured(CGSize(width: 300, height: 200))
        #expect(shrunk == CGSize(width: 300, height: 200))
    }

    @Test func theSizeStaysWithinChromesAndTheScreens() {
        let roomy = ExtensionPopupSize.limit(visible: CGSize(width: 1920, height: 1040), chrome: 10)
        #expect(roomy == CGSize(width: 800, height: 600))
        #expect(ExtensionPopupSize.limit(visible: CGSize(width: 640, height: 480), chrome: 10) == CGSize(width: 632, height: 462))
        #expect(ExtensionPopupSize.fitted(CGSize(width: 2000, height: 5), limit: roomy) == CGSize(width: 800, height: 25))
        #expect(ExtensionPopupSize.fitted(CGSize(width: 312, height: 418), limit: roomy) == CGSize(width: 312, height: 418))
    }

    @Test func theAnswerIsRead() {
        #expect(ExtensionPopupSize.size(reply: #"{"result":{"type":"object","value":[312,418]}}"#) == CGSize(width: 312, height: 418))
        for reply in [nil, "", #"{"result":{"type":"object","subtype":"null","value":null}}"#, #"{"result":{"value":[312]}}"#,
                      #"{"result":{"value":[0,418]}}"#, #"{"result":{"value":["a","b"]}}"#] {
            #expect(ExtensionPopupSize.size(reply: reply) == nil, "\(reply ?? "nil")")
        }
    }

    @Test func theQuestionIsValidJSONWithTheWidthLimit() throws {
        let params = ExtensionPopupSize.evaluateParams(maxWidth: 632)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(params.utf8)) as? [String: Any])
        #expect(object["returnByValue"] as? Bool == true)
        #expect((object["expression"] as? String)?.contains("Math.max(25, w), 632)") == true)
    }
}
