import CraCore
import Foundation
import WinAppSDK
import WindowsFoundation

/// Arc's Live Calendar for a Google Calendar favorite (the Mac's LiveCalendarClient): a hidden page
/// in the favorite's own profile loads the calendar's embed page, runs CalendarPreview.fetchScript
/// through DevTools' Runtime.evaluate (awaiting its promise), and closes; it gives up after 25 s.
/// The Calendar card and Join Meeting read `state(for:)`; `onChange` tells them when it moves.
/// Watched favorites are read again every 5 minutes.
@MainActor
final class LiveCalendarWin {
    static let shared = LiveCalendarWin()

    struct State: Equatable {
        var events: [CalendarPreview.Event] = []
        var signedOut = false
        var failed = false
        var fetched: Date?
    }

    private(set) var states: [String: State] = [:]
    private var running: [String: HiddenCalendarPage] = [:]
    private var waiting: [String: [() -> Void]] = [:]
    private var watched: [String: (favorite: String, profile: String?)] = [:]
    private var timer: WinAppSDK.DispatcherQueueTimer?
    private var ticks = 0
    /// Where hidden pages live: a browser window's HWND (BrowserWindow sets it).
    var parent: () -> UInt? = { nil }
    private var listeners: [UUID: @MainActor () -> Void] = [:]

    private static func key(_ embed: String, _ profile: String?) -> String { embed + "|" + (profile ?? "") }

    func state(for favorite: String, profilePath: String?) -> State? {
        CalendarPreview.embedURL(for: favorite).flatMap { states[Self.key($0, profilePath)] }
    }

    /// Runs `body` whenever a state moves (and every 30 s, as time moves under the card).
    @discardableResult
    func listen(_ body: @escaping @MainActor () -> Void) -> UUID {
        let id = UUID()
        listeners[id] = body
        return id
    }

    private func changed() { for l in listeners.values { l() } }

    /// A Calendar favorite is in a sidebar: keep its events fresh.
    func watch(favorite: String, profilePath: String?) {
        guard let embed = CalendarPreview.embedURL(for: favorite) else { return }
        let k = Self.key(embed, profilePath)
        guard watched[k] == nil else { return }
        watched[k] = (favorite, profilePath)
        refresh(favorite: favorite, profilePath: profilePath, ifOlderThan: 60)
        guard timer == nil else { return }
        timer = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer()
        timer?.interval = TimeSpan(duration: 30 * 10_000_000)
        timer?.isRepeating = true
        timer?.tick.addHandler { [weak self] _, _ in
            guard let self else { return }
            self.ticks += 1
            if self.ticks % 10 == 0 { for w in self.watched.values { self.refresh(favorite: w.favorite, profilePath: w.profile) } }
            self.changed()
        }
        try? timer?.start()
    }

    /// Arc's Join next video conference: the call on now, else the next one today, from any
    /// watched Calendar favorite.
    func nextCall(now: Date = Date()) -> CalendarPreview.Event? {
        CalendarPreview.nextCall(in: watched.keys.compactMap { states[$0]?.events }.flatMap { $0 }, now: now)
    }

    /// Reads the favorite's calendar unless it was read within `age` seconds; `then` runs once
    /// there is an answer (or none in 25 s).
    func refresh(favorite: String, profilePath: String?, ifOlderThan age: TimeInterval = 0, then: (() -> Void)? = nil) {
        guard let embed = CalendarPreview.embedURL(for: favorite), let parent = parent() else { then?(); return }
        let k = Self.key(embed, profilePath)
        if age > 0, let f = states[k]?.fetched, Date().timeIntervalSince(f) < age { then?(); return }
        if let then { waiting[k, default: []].append(then) }
        guard running[k] == nil else { return }
        let now = Date(), cal = Calendar.current
        let from = cal.startOfDay(for: now)
        let to = cal.date(byAdding: .day, value: 2, to: from) ?? now.addingTimeInterval(2 * 86400)
        print("Cra: live calendar fetch begins")
        running[k] = HiddenCalendarPage(parent: parent, url: embed, profilePath: profilePath,
                                        script: CalendarPreview.fetchScript(from: from, to: to)) { [weak self] answer in
            self?.finish(k, answer.map(CalendarPreview.parse) ?? .failed)
        }
    }

    private func finish(_ k: String, _ fetch: CalendarPreview.Fetch) {
        running[k]?.close()
        running[k] = nil
        var s = states[k] ?? State()
        switch fetch {
        case .events(let events): s = State(events: events, fetched: Date())
        case .signedOut: s.signedOut = true; s.failed = false; s.events = []; s.fetched = Date()
        case .failed: s.failed = true
        }
        states[k] = s
        print("Cra: live calendar fetch complete: \(s.signedOut ? "signed out" : s.failed ? "failed" : "\(s.events.count) events")")
        changed()
        for run in waiting.removeValue(forKey: k) ?? [] { run() }
    }
}

/// A page no one sees (the Mac's HiddenPage): made hidden in `parent`, it loads `url` in the
/// profile, runs `script` (a promise of a string) once the page has committed and stopped loading
/// (or 5 s after it committed), answers once, and is closed by its owner.
@MainActor
final class HiddenCalendarPage: WebPageDelegate {
    private var page: WebPage?
    private var answer: ((String?) -> Void)?
    private var poll: WinAppSDK.DispatcherQueueTimer?
    private var committedAt: Date?

    init(parent: UInt, url: String, profilePath: String?, script: String, answer: @escaping (String?) -> Void) {
        self.answer = answer
        let page = WebPage(spareIn: parent, frame: PixelRect(x: 0, y: 0, width: 800, height: 600), profilePath: profilePath)
        page.delegate = self
        page.loadURL(url)
        self.page = page
        let started = Date()
        poll = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer()
        poll?.interval = TimeSpan(duration: 250 * 10_000)
        poll?.isRepeating = true
        poll?.tick.addHandler { [weak self] _, _ in
            guard let self, let page = self.page else { return }
            if Date().timeIntervalSince(started) > 25 { return self.reply(nil) }
            guard page.isCreated, let committed = self.committedAt ?? (page.hasCommittedLoad ? Date() : nil) else { return }
            if self.committedAt == nil { self.committedAt = committed }
            guard !page.isLoading || Date().timeIntervalSince(committed) > 5 else { return }
            try? self.poll?.stop()
            self.poll = nil
            self.run(script, in: page)
        }
        try? poll?.start()
    }

    private func run(_ script: String, in page: WebPage) {
        let body = try? JSONSerialization.data(withJSONObject: ["expression": script, "awaitPromise": true, "returnByValue": true])
        page.sendDevToolsMethod("Runtime.evaluate", params: body.flatMap { String(data: $0, encoding: .utf8) } ?? "{}") { [weak self] result, _ in
            let value = result.flatMap { r -> String? in
                guard let json = try? JSONSerialization.jsonObject(with: Data(r.utf8)) as? [String: Any] else { return nil }
                return (json["result"] as? [String: Any])?["value"] as? String
            }
            self?.reply(value)
        }
    }

    private func reply(_ value: String?) {
        try? poll?.stop()
        poll = nil
        let a = answer
        answer = nil
        a?(value)
    }

    func close() {
        try? poll?.stop()
        poll = nil
        answer = nil
        page?.delegate = nil
        page?.close()
        page = nil
    }

    func page(_ page: WebPage, didChangeCommittedLoad committed: Bool) { committedAt = committed ? Date() : nil }
}
