import CraCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The requests behind a site's icon (WinSiteIconLoader), the Mac's SiteIconLoader on FoundationNetworking:
/// without cookies, each cut off at its limit, and every address and redirect checked by name
/// (SiteIcon.mayFetch) and by where it resolves to (mayConnect), so a public page's icons don't reach the
/// local network. `resolve` blocks, so it runs off the main thread and off Swift's cooperative pool.
final class WinSiteIconFetch: Sendable {
    private let resolve: @Sendable (String) -> [String]

    init(resolve: @escaping @Sendable (String) -> [String]) {
        self.resolve = resolve
    }

    private static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 10
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/156.0.0.0 Safari/537.36"]
        return c
    }

    /// The site's icon as `read` decodes it, or nil once `deadline` has passed.
    func icon(at origin: URL, deadline: Duration, read: @escaping @Sendable (Data) -> Data?) async -> Data? {
        await withTaskGroup(of: Data?.self) { group in
            group.addTask {
                await SiteIcon.first(at: origin, get: { url, limit in try await self.get(url, for: origin, limit: limit) }, read: read)
            }
            group.addTask { try? await Task.sleep(for: deadline); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// A 2xx response's body, cut off past `limit` bytes, and the address it came from after redirects; nil for
    /// another status or a redirect `origin`'s site may not follow. Throws when the site can't be reached
    /// or `url` may not be fetched.
    func get(_ url: URL, for origin: URL, limit: Int) async throws -> (data: Data, url: URL)? {
        guard SiteIcon.mayFetch(url, for: origin) else { throw URLError(.cancelled) }
        let reachable = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async { done.resume(returning: self.mayConnect(url, for: origin)) }
        }
        guard reachable else { throw URLError(.cancelled) }
        let body = Body(limit: limit) { [self] to, answer in
            guard SiteIcon.mayFetch(to, for: origin) else { answer(false); return }
            DispatchQueue.global(qos: .utility).async { answer(self.mayConnect(to, for: origin)) }
        }
        // A session of its own: FoundationNetworking tells a task's own delegate nothing about its body or its end.
        let session = URLSession(configuration: Self.configuration(), delegate: body, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { body.start(task, $0) }
        } onCancel: { task.cancel() }
    }

    private func mayConnect(_ url: URL, for origin: URL) -> Bool {
        guard let host = url.host else { return false }
        return SiteIcon.mayConnect(to: resolve(host), for: origin)
    }

    /// A response's body, collected in the chunks URLSession delivers; the download stops past `limit` bytes, and a
    /// redirect is followed only where `follows` says so.
    private final class Body: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        typealias Page = (data: Data, url: URL)
        private let limit: Int
        private let follows: @Sendable (URL, @escaping @Sendable (Bool) -> Void) -> Void
        private let lock = NSLock()
        private var data = Data()
        private var full = false
        private var done: CheckedContinuation<Page?, Error>?

        init(limit: Int, follows: @escaping @Sendable (URL, @escaping @Sendable (Bool) -> Void) -> Void) {
            self.limit = limit
            self.follows = follows
        }

        func start(_ task: URLSessionDataTask, _ done: CheckedContinuation<Page?, Error>) {
            lock.withLock { self.done = done }
            task.resume()
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            // Refused, the redirect itself is the response, and it is no 2xx.
            guard let to = request.url else { completionHandler(nil); return }
            follows(to) { completionHandler($0 ? request : nil) }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
            let over = lock.withLock {
                data.append(chunk)
                full = data.count > limit
                return full
            }
            if over { dataTask.cancel() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let (done, body, full) = lock.withLock { () -> (CheckedContinuation<Page?, Error>?, Data, Bool) in
                defer { self.done = nil }
                return (self.done, self.data, self.full)
            }
            guard let http = task.response as? HTTPURLResponse, error == nil || full else {
                done?.resume(throwing: error ?? URLError(.badServerResponse))
                return
            }
            guard (200..<300).contains(http.statusCode), let url = http.url ?? task.originalRequest?.url else {
                done?.resume(returning: nil)
                return
            }
            done?.resume(returning: (body, url))
        }
    }
}
