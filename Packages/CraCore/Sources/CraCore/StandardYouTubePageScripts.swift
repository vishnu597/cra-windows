import Foundation

/// Standard's YouTube rules (StandardYouTubeRules) for an engine that takes page rules only as scripts: Windows' CEF
/// has one script each new page runs before its own (the scriptlets, which must run before YouTube's player reads its
/// data) and one each page runs as it commits (the element and procedural hiding). The Mac runs the same rules
/// through BlockLists and FilterPageScripts.
public struct StandardYouTubePageScripts: Equatable, Sendable, Codable {
    /// ScriptletTable.json of YouTube's rules, "" when no scriptlet runs.
    public var scriptletTable: String
    /// Each YouTube host's element hiding, as a stylesheet.
    public var css: [String: String]
    /// Each YouTube host's procedural selectors.
    public var procedural: [String: [String]]

    public init(scriptletTable: String = "", css: [String: String] = [:], procedural: [String: [String]] = [:]) {
        self.scriptletTable = scriptletTable
        self.css = css
        self.procedural = procedural
    }

    /// The hosts a page can be on to get YouTube's hiding: a host's rules are its own and its parents'.
    public static let hosts = [
        "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "tv.youtube.com",
        "youtube-nocookie.com", "www.youtube-nocookie.com", "youtubekids.com", "www.youtubekids.com",
    ]

    /// The YouTube rules of `lists` (uBlock Origin's two lists, read with DesktopHidingRules.read), each list with its
    /// own trust as on the Mac.
    public init(lists: [CachedBlocklist]) {
        var scriptlets = ScriptletTable()
        var proceduralTable = ProceduralTable()
        var hiding: [String] = []
        for list in lists {
            let rules = StandardYouTubeRules.rules(list)
            let trusted = Scriptlets.isTrusted(source: list.url)
            scriptlets.add(lines: rules, trusted: trusted)
            proceduralTable.add(lines: rules, trusted: trusted)
            hiding += rules
        }
        let sheets = DesktopHidingRules(lines: hiding)
        var css: [String: String] = [:], procedural: [String: [String]] = [:]
        for host in Self.hosts {
            let sheet = sheets.css(host: host)
            if !sheet.isEmpty { css[host] = sheet }
            let selectors = proceduralTable.selectors(for: host)
            if !selectors.isEmpty { procedural[host] = selectors }
        }
        self.init(scriptletTable: scriptlets.json(paused: []), css: css, procedural: procedural)
    }

    public var isEmpty: Bool { scriptletTable.isEmpty && css.isEmpty && procedural.isEmpty }

    /// What each new page runs before its own scripts: `scriptlets` (resources/blocklist/scriptlets.js) called with the
    /// table; "" when there is nothing to run.
    public func documentStartScript(scriptlets: String) -> String {
        guard !scriptlets.isEmpty, scriptletTable.hasPrefix("{") else { return "" }
        return ";(" + scriptlets + ")(" + scriptletTable + ", globalThis);"
    }

    /// What each page runs as it commits: on a YouTube host, its stylesheet adopted and `procedural`
    /// (resources/blocklist/procedural.js) called with its selectors; elsewhere nothing. "" when there is no hiding.
    public func commitScript(procedural runner: String) -> String {
        let runs = !runner.isEmpty && !procedural.isEmpty
        guard !css.isEmpty || runs else { return "" }
        func literal(_ value: Any) -> String {
            (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        }
        var script = "(()=>{const h=String(location.hostname||'').toLowerCase();"
        if !css.isEmpty {
            script += "const c=" + literal(css) + "[h];if(c){const s=new CSSStyleSheet();s.replaceSync(c);"
                + "document.adoptedStyleSheets=[...document.adoptedStyleSheets,s];}"
        }
        if runs {
            script += "const p=" + literal(procedural) + "[h];if(p)(" + runner + ")(p,globalThis);"
        }
        return script + "})()"
    }
}
