import Foundation

/// On Windows the engine is stock CEF, without the Mac's cra-paint-holding.patch: Cra itself lays a picture of the page
/// left over the page's window as the next one commits, and takes it away once that one has drawn (#2070).
public extension PageHandover {
    /// `Runtime.evaluate` params that answer true once the page has drawn its content (its first contentful paint): the
    /// page says so itself, so the picture goes at once and not at the next `paintCheckInterval`. A document that isn't
    /// HTML (a PDF, a picture) may never report a paint, and answers true straight away.
    static let paintParams = paintParams(blankCounts: false)

    /// The same, for the page a navigation leaves to: a blank one draws nothing and answers true straight away, or the
    /// page left stayed on screen until `holdLimit` (about:blank typed over a page, PC test 22 Dec 2026).
    static let handoverParams = paintParams(blankCounts: true)

    private static func paintParams(blankCounts: Bool) -> String {
        let blank = blankCounts ? "if(/^about:blank/i.test(location.href))return true;" : ""
        let script = """
        (function(){var n='first-contentful-paint';\(blank)\
        if(!/html/.test(document.contentType)||performance.getEntriesByName(n).length)return true;\
        return new Promise(function(done){try{new PerformanceObserver(function(list,o){\
        if(list.getEntriesByName(n).length){o.disconnect();done(true);}}).observe({type:'paint',buffered:true});}\
        catch(e){done(true);}});})()
        """
        let params: [String: Any] = ["expression": script, "awaitPromise": true, "returnByValue": true]
        return (try? JSONSerialization.data(withJSONObject: params)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// Whether the page's answer to `paintParams` says it has drawn. False for no answer, which on Windows means the
    /// document that was asked is gone (the page went on): ask again after `paintCheckInterval`.
    static func painted(reply: String?) -> Bool {
        guard let reply, let object = (try? JSONSerialization.jsonObject(with: Data(reply.utf8))) as? [String: Any],
              let result = object["result"] as? [String: Any] else { return false }
        return result["value"] as? Bool == true
    }

    /// A colour of `colour(after:leaving:)` as 0xRRGGBB, for a gap no picture could be taken for; nil without one.
    static func rgb(_ colour: String?) -> UInt32? {
        colour.flatMap(normalized).flatMap { UInt32($0.dropFirst(), radix: 16) }
    }

    /// Whether a page that loaded `url` leaves something to keep on screen: a tab's first page follows nothing, and a
    /// spare's blank start is not a page.
    static func leavesPage(loaded url: String) -> Bool { !url.isEmpty && !url.lowercased().hasPrefix("about:blank") }
}
