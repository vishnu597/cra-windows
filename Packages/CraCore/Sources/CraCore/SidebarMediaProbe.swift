import Foundation

/// Controls for a Chromium tab that supplies media elements, without requiring a
/// modified engine or a page-world hook into its media session.
public struct SidebarMediaProbe: Equatable, Sendable {
    public let media: NowPlayingMedia
    public let volume: Double?
    public let muted: Bool
    public let pictureInPicture: Bool
    public var canSeek: Bool { NowPlayingIsland.canSeek(media) }
    public var cover: String? {
        guard let url = media.artworkURL(forPixels: 96), url.utf8.count <= 4096 else { return nil }
        if url.hasPrefix("data:image/") { return url }
        guard let parts = URLComponents(string: url), let host = parts.host, !host.isEmpty,
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              parts.user == nil, parts.password == nil else { return nil }
        return url
    }

    public enum Action: Sendable {
        case read, back, ahead, mute, volume(Double), seek(Double)

        fileprivate var command: String {
            switch self {
            case .read: return ""
            case .back: return "skip(-\(NowPlayingIsland.skipSeconds))"
            case .ahead: return "skip(\(NowPlayingIsland.skipSeconds))"
            case .mute: return "if (m) m.muted = !m.muted"
            case .volume(let value):
                guard value.isFinite else { return "" }
                return "if (m) { m.volume = \(min(1, max(0, value))); if (m.volume > 0) m.muted = false; }"
            case .seek(let value):
                guard value.isFinite else { return "" }
                return "if (seekable) m.currentTime = m.duration * \(min(1, max(0, value)))"
            }
        }
    }

    /// Only a click is a user gesture. Read title and time from the frame with
    /// the active player. Bound metadata before transporting it to the app.
    public static func params(_ action: Action, artwork: Bool) -> String {
        let command = action.command
        let source = """
        (() => {
          const docs = [document];
          for (const f of document.querySelectorAll('iframe,frame')) {
            try { if (f.contentDocument) docs.push(f.contentDocument); } catch {}
          }
          const ar = docs.flatMap(d => [...d.querySelectorAll('audio,video')]);
          const m = ar[\(NowPlayingMedia.choose)(ar)];
          const d = m?.ownerDocument || document;
          const md = d.defaultView?.navigator.mediaSession?.metadata;
          const live = d.querySelector('.ytp-live-badge')?.getClientRects().length > 0;
          const seekable = !!m && !live && Number.isFinite(m.duration) && m.duration > 0;
          function skip(delta) {
            if (seekable) m.currentTime = Math.max(0, Math.min(m.duration, m.currentTime + delta));
          }
          \(command)
          const artwork = [];
          if (\(artwork)) {
            const add = (src, sizes) => {
              if (src && src.length <= 4096) {
                try { artwork.push({src: new URL(src, d.baseURI).href, sizes: (sizes || '').slice(0, 128)}); } catch {}
              }
            };
            const items = md?.artwork || [];
            for (let i = 0; i < Math.min(16, items.length); i++) add(items[i].src, items[i].sizes);
            if (!artwork.length) add(d.querySelector('meta[property="og:image"]')?.content, '');
          }
          return JSON.stringify({
            title: String(md?.title || '').slice(0, 512), artist: String(md?.artist || '').slice(0, 512), artwork,
            volume: m?.volume, muted: !!m?.muted, paused: !m || m.paused || m.ended,
            duration: seekable ? m.duration : (live || m?.duration === Infinity ? -1 : null),
            position: m?.currentTime, rate: m?.playbackRate,
            pip: docs.some(x => !!x.pictureInPictureElement || !!x.defaultView?.documentPictureInPicture?.window)
          });
        })()
        """
        let args: [String: Any] = ["expression": source, "returnByValue": true, "userGesture": !command.isEmpty]
        return String(decoding: (try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }

    public init?(reply: String?) {
        guard let reply, reply.utf8.count <= 512 * 1024,
              let result = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any],
              result["exceptionDetails"] == nil, let payload = result["result"] as? [String: Any],
              let text = payload["value"] as? String,
              let data = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let pip = data["pip"] as? Bool, let media = NowPlayingMedia.parse(text) else { return nil }
        self.media = media
        volume = (data["volume"] as? Double).map { min(max(0, $0), 1) }
        muted = data["muted"] as? Bool ?? false
        pictureInPicture = pip
    }
}
