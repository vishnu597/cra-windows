import CraCore
import Foundation
import Testing

/// Reader on Windows (#1202): the window asks the page through DevTools and shows the article over it.
struct WindowsReaderTests {
    /// Only web pages are read: Cra's own pages, chrome:// and extension pages are not.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1202"))
    func onlyWebPagesAreRead() {
        for url in ["https://example.com/a", "http://news.test/", "file:///C:/page.html"] { #expect(ReaderArticle.readable(url: url)) }
        for url in ["chrome://settings", "chrome-extension://abc/popup.html", "cra://debug", "about:blank", "", "data:text/html,x"] {
            #expect(!ReaderArticle.readable(url: url))
        }
    }

    /// DevTools' answer carries `jsonScript`'s string; an exception or a page with no article opens nothing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1202"))
    func theArticleComesBackFromDevTools() throws {
        let fields = ["title": "A title", "byline": "By A", "site": "Site", "html": "<p>Text</p>", "text": "Text"]
        let value = String(decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
        let reply = String(decoding: try JSONSerialization.data(withJSONObject: ["result": ["type": "string", "value": value]]), as: UTF8.self)
        let article = try #require(ReaderArticle(devToolsReply: reply))
        #expect(article == ReaderArticle(title: "A title", byline: "By A", site: "Site", html: "<p>Text</p>", text: "Text"))
        #expect(ReaderArticle(devToolsReply: nil) == nil)
        #expect(ReaderArticle(devToolsReply: #"{"result":{"type":"string","value":"null"}}"#) == nil)
        #expect(ReaderArticle(devToolsReply: #"{"result":{"type":"object"},"exceptionDetails":{"text":"x"}}"#) == nil)
        #expect(ReaderArticle(devToolsReply: #"{"result":{"type":"string","value":"{\"text\":\" \",\"html\":\"\"}"}}"#) == nil)
    }

    /// The params ask for the value itself, so the article comes back as text.
    @Test func theParamsReturnTheValue() throws {
        let params = ReaderArticle.evaluateParams(ReaderArticle.jsonScript)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(params.utf8)) as? [String: Any])
        #expect((object["returnByValue"] as? NSNumber)?.boolValue == true)
        #expect(object["expression"] as? String == ReaderArticle.jsonScript)
    }

    /// Ctrl+Alt+R shows Reader on Windows, as ⌥⌘R does on the Mac, and the command bar lists it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1202"))
    func ctrlAltRShowsReader() throws {
        let action = try #require(KeyBindingDefaults.windows.first { $0.id == "readerMode" })
        #expect(action.shortcuts.map(\.windowsDisplay) == ["Ctrl+Alt+R"])
        #expect(action.inCommandBar)
    }
}
