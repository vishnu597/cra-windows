import Foundation
import Testing
@testable import CraCore

/// The plugin pipe protocol Windows' QuickJS host speaks (LiveFolderPluginTransport), with the Mac's checks.
struct LiveFolderPluginTransportTests {
    private func transport() throws -> LiveFolderPluginTransport {
        LiveFolderPluginTransport(origins: [try LiveFolderSessionOrigin("https://github.com")])
    }

    private func line(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    private func fetchLine(_ request: [String: Any]) throws -> Data {
        let json = String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
        return try line(["type": "fetch", "request": json])
    }

    @Test func theInvocationIsOneLineWithTheScriptMethodAndInput() throws {
        let data = try LiveFolderPluginTransport.invocation(script: "return {}", method: "refresh", input: Data(#"{"n":1}"#.utf8))
        #expect(data.last == 10)
        #expect(data.dropLast().contains(10) == false)
        let object = try #require(try JSONSerialization.jsonObject(with: data.dropLast()) as? [String: Any])
        #expect(object["script"] as? String == "return {}")
        #expect(object["method"] as? String == "refresh")
        #expect((object["input"] as? [String: Any])?["n"] as? Int == 1)
    }

    @Test func aResultIsTheMethodsJSON() throws {
        var t = try transport()
        guard case .result(let data) = t.read(line: try line(["type": "result", "json": #"{"items":[]}"#])) else {
            Issue.record("not a result"); return
        }
        #expect(String(decoding: data, as: UTF8.self) == #"{"items":[]}"#)
        guard case .failed = t.read(line: try line(["type": "result", "json": "not json"])) else {
            Issue.record("bad JSON taken"); return
        }
    }

    @Test func anErrorKeepsItsMessageAndStringState() throws {
        var t = try transport()
        let step = t.read(line: try line(["type": "error", "message": "Error: notSignedIn", "state": ["sso": "https://x"]]))
        guard case .failed(let error) = step else { Issue.record("not failed"); return }
        #expect(error == .pluginFailed("Error: notSignedIn", ["sso": "https://x"]))
    }

    @Test func aRequestInsideTheOriginsIsFetched() throws {
        var t = try transport()
        guard case .fetch(let request) = t.read(line: try fetchLine(["url": "https://github.com/pulls", "headers": ["Accept": "text/html"]])) else {
            Issue.record("not a fetch"); return
        }
        #expect(request.url == "https://github.com/pulls")
        #expect(request.headers == ["Accept": "text/html"])
    }

    @Test func aRequestOutsideTheOriginsOrWithASessionHeaderFails() throws {
        var t = try transport()
        guard case .failed(.executionFailed(let outside)) = t.read(line: try fetchLine(["url": "https://evil.example/"])) else {
            Issue.record("outside origin fetched"); return
        }
        #expect(outside == "Plugin requested an origin without permission")
        for header in ["Cookie", "authorization", "Host", "Origin", "Referer", "Proxy-Authorization"] {
            guard case .failed = t.read(line: try fetchLine(["url": "https://github.com/", "headers": [header: "x"]])) else {
                Issue.record("\(header) allowed"); return
            }
        }
        guard case .failed = t.read(line: try fetchLine(["url": "https://github.com/", "headers": ["X-A": "b\r\nCookie: c"]])) else {
            Issue.record("header line break allowed"); return
        }
    }

    @Test func the201stRequestFails() throws {
        var t = try transport()
        for _ in 0..<LiveFolderPluginTransport.maxRequests {
            guard case .fetch = t.read(line: try fetchLine(["url": "https://github.com/"])) else { Issue.record("refused early"); return }
        }
        guard case .failed = t.read(line: try fetchLine(["url": "https://github.com/"])) else { Issue.record("201st fetched"); return }
    }

    @Test func unknownOrBrokenLinesFail() throws {
        var t = try transport()
        for bad in [Data("nope".utf8), try line(["type": "launch"]), try line(["no": "type"]), try line(["type": "fetch", "request": "{"])] {
            guard case .failed = t.read(line: bad) else { Issue.record("accepted \(String(decoding: bad, as: UTF8.self))"); return }
        }
        guard case .failed = t.read(line: Data(repeating: 32, count: LiveFolderPluginTransport.maxLineBytes + 1)) else {
            Issue.record("oversized line accepted"); return
        }
    }

    @Test func aReplyMustEndInsideTheOriginsAndStayUnder4MiB() throws {
        let t = try transport()
        let data = try t.reply(LiveFolderPluginResponse(status: 200, url: "https://github.com/a", body: "ok"))
        #expect(data.last == 10)
        let back = try JSONDecoder().decode(LiveFolderPluginResponse.self, from: data.dropLast())
        #expect(back.status == 200 && back.body == "ok")
        #expect(throws: LiveFolderPluginError.self) {
            try t.reply(LiveFolderPluginResponse(status: 200, url: "https://evil.example/", body: ""))
        }
        #expect(throws: LiveFolderPluginError.self) {
            try t.reply(LiveFolderPluginResponse(status: 200, url: "https://github.com/",
                                                 body: String(repeating: "a", count: LiveFolderPluginTransport.maxResponseBytes + 1)))
        }
    }

    @Test func aRedirectResolvesAgainstTheAddressThatAnswered() {
        #expect(LiveFolderPluginTransport.redirect(from: "https://github.com/a/b", location: "/login") == "https://github.com/login")
        #expect(LiveFolderPluginTransport.redirect(from: "https://github.com/a", location: "https://sso.example/x") == "https://sso.example/x")
        #expect(LiveFolderPluginTransport.redirect(from: "https://github.com/a", location: nil) == nil)
        #expect(LiveFolderPluginTransport.redirect(from: "https://github.com/a", location: "") == nil)
    }
}
