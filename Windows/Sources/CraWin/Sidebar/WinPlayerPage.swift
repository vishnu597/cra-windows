import CraCore
import Foundation

/// Metadata belongs to one document. A navigation drops the whole reader, so a
/// slow cover or a late volume reply never repaints a replacement tab.
@MainActor
final class WinPlayerPage {
    struct Cover {
        let id = UUID()
        let pixels: Pixels
        let colours: [RGB]

        init?(_ bytes: Data) {
            guard !bytes.isEmpty, bytes.count <= NowPlayingArtworkRoute.maxBytes,
                  let pixels = Pixels.decode(bytes, fitting: 96),
                  let sample = Pixels.decode(bytes, side: 2), sample.bgra.count == 16 else { return nil }
            self.pixels = pixels
            let a = sample.bgra
            colours = [0, 4, 12, 8].map { i in
                RGB(Double(a[i + 2]) / 255, Double(a[i + 1]) / 255, Double(a[i]) / 255)
            }
        }
    }

    private weak var page: WebPage?
    private let url: String
    private var request: UUID?
    private var coverURL: String?
    private(set) var sample: SidebarMediaProbe?
    private(set) var cover: Cover?
    private let changed: () -> Void

    init(_ page: WebPage, changed: @escaping () -> Void) {
        self.page = page
        url = page.currentURL
        self.changed = changed
    }

    func belongs(to candidate: WebPage) -> Bool { page === candidate && candidate.currentURL == url }

    func send(_ action: SidebarMediaProbe.Action, artwork: Bool) {
        guard let page, belongs(to: page), page.isCreated else { return }
        if case .read = action, request != nil { return }
        let ticket = UUID()
        request = ticket
        let params = SidebarMediaProbe.params(action, artwork: artwork)
        page.sendDevToolsMethod("Runtime.evaluate", params: params) { [weak self, weak page] reply, error in
            guard let self, self.request == ticket else { return }
            self.request = nil
            guard let page, self.belongs(to: page), error == nil, let s = SidebarMediaProbe(reply: reply) else { return }
            self.sample = s
            if artwork { self.updateCover(s.cover, page: page) }
            self.changed()
        }
    }

    private func updateCover(_ address: String?, page: WebPage) {
        guard address != coverURL else { return }
        coverURL = address
        cover = nil
        guard let address else { return }
        let origin = url
        Task { @MainActor [weak self, weak page] in
            guard let page else { return }
            let bytes = await Self.fetch(address, page: page, origin: origin)
            guard let self, self.coverURL == address, self.belongs(to: page), let bytes,
                  let image = Cover(bytes) else { return }
            self.cover = image
            self.changed()
        }
    }

    /// Use the same profile, proxy and cookie-free load as the Mac Chromium player.
    /// No separate URL session, disk cache or fallback to the system's credentials.
    private static func fetch(_ url: String, page: WebPage, origin: String) async -> Data? {
        switch NowPlayingArtworkRoute.route(for: url, pageHasDevTools: true) {
        case .decode:
            guard url.hasPrefix("data:image/"), let comma = url.firstIndex(of: ",") else { return nil }
            let body = String(url[url.index(after: comma)...])
            return url[..<comma].hasSuffix(";base64") ? Data(base64Encoded: body) : body.removingPercentEncoding.map { Data($0.utf8) }
        case .pageNetwork: break
        default: return nil
        }
        guard page.currentURL == origin,
              let tree = await call(page, "Page.getFrameTree", [:])?["frameTree"] as? [String: Any],
              let frame = (tree["frame"] as? [String: Any])?["id"] as? String, page.currentURL == origin,
              let answer = await call(page, "Network.loadNetworkResource",
                                      ["frameId": frame, "url": url, "options": ["disableCache": false, "includeCredentials": false]]),
              let resource = answer["resource"] as? [String: Any],
              let handle = resource["stream"] as? String else { return nil }
        var stream = MCPStreamReader(maxBytes: NowPlayingArtworkRoute.maxBytes)
        var complete = false
        if resource["success"] as? Bool == true {
            while page.currentURL == origin, !Task.isCancelled {
                guard let chunk = await call(page, "IO.read", ["handle": handle, "size": 65536]),
                      let eof = try? stream.append(chunk: chunk) else { break }
                if eof { complete = true; break }
            }
        }
        _ = await call(page, "IO.close", ["handle": handle])
        return complete ? stream.data : nil
    }

    private static func call(_ page: WebPage, _ method: String, _ params: [String: Any]) async -> [String: Any]? {
        guard let data = try? JSONSerialization.data(withJSONObject: params) else { return nil }
        let reply: String? = await withCheckedContinuation { done in
            page.sendDevToolsMethod(method, params: String(decoding: data, as: UTF8.self)) { text, error in
                done.resume(returning: error == nil ? text : nil)
            }
        }
        guard let reply else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any]
    }
}
