import CraCore
import Foundation
import Testing

struct SidebarMediaProbeTests {
    private func answer(_ object: [String: Any]) throws -> SidebarMediaProbe? {
        let inner = try JSONSerialization.data(withJSONObject: object)
        let outer = try JSONSerialization.data(withJSONObject: ["result": ["value": String(decoding: inner, as: UTF8.self)]])
        return SidebarMediaProbe(reply: String(decoding: outer, as: UTF8.self))
    }

    @Test func mutedPlayingVideoCanSeekAndLeavesTheTrayWhenFloating() throws {
        let got = try #require(try answer(["title": "Song", "artist": "Band", "duration": 93, "position": 70,
                                      "volume": 0.75, "muted": true, "paused": false, "pip": true,
                                      "artwork": [["src": "https://music.example/a", "sizes": "48x48"],
                                                  ["src": "https://music.example/b", "sizes": "100x100"]]]))
        #expect(got.volume == 0.75 && got.muted && !got.media.paused)
        #expect(got.cover == "https://music.example/b")
        #expect(got.canSeek && got.pictureInPicture)
        #expect(got.media.artist == "Band")
    }

    @Test func rejectsMalformedRepliesAndUnsafeArtwork() throws {
        #expect(SidebarMediaProbe(reply: nil) == nil)
        #expect(SidebarMediaProbe(reply: "{}") == nil)
        #expect(SidebarMediaProbe(reply: String(repeating: "x", count: 524289)) == nil)
        for src in ["file:///private.png", "data:text/html,hello", "javascript:void(0)", "https://name:pw@site.example/icon"] {
            let got = try #require(try answer(["pip": false, "artwork": [["src": src]]]))
            #expect(got.cover == nil)
        }
    }

    @Test func aLiveStreamHasNoSeeksAndOnlyControlsUseGestures() throws {
        let live = try #require(try answer(["duration": -1, "position": 300, "volume": 2, "pip": false]))
        #expect(!live.canSeek && live.volume == 1)
        for (action, gesture) in [(SidebarMediaProbe.Action.read, false), (.volume(.nan), false), (.seek(.infinity), false),
                                  (.volume(0.8), true), (.mute, true), (.ahead, true), (.back, true), (.seek(0.3), true)] {
            let params = SidebarMediaProbe.params(action, artwork: false)
            let args = try #require(try JSONSerialization.jsonObject(with: Data(params.utf8)) as? [String: Any])
            #expect(args["userGesture"] as? Bool == gesture)
        }
    }
}
