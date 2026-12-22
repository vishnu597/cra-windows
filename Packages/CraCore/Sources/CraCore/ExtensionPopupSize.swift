#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// The size of an extension's popup in a window of Cra's own: its page's, as Chrome sizes popups, from 25 × 25 to
/// 800 × 600 and within the screen. The Mac's ExtensionPageWindow measures its page the same way; Windows, which
/// opens every popup so, had one size for all of them (PC test, 22 Dec 2026: uBlock Origin Lite's had an empty band at
/// its right and bottom).
///
/// The page is asked again while the popup is open (`script`, `size(reply:)`), and a size counts once two answers in a
/// row agree, so a popup still putting itself together doesn't jump about.
public struct ExtensionPopupSize: Equatable, Sendable {
    public static let minimum = CGSize(width: 25, height: 25), maximum = CGSize(width: 800, height: 600)
    /// Before the page has said, the first time an extension's popup opens (the Mac's too).
    public static let unknown = CGSize(width: 360, height: 240)
    /// Seconds between two questions: until the page has a size, and after.
    public static let firstInterval = 0.05, interval = 0.25

    /// What the window has.
    public private(set) var shown: CGSize
    /// Whether the page has given a size yet.
    public private(set) var isMeasured = false
    private var candidate: CGSize?

    public init(shown: CGSize) { self.shown = shown }

    /// The page said `size` (fitted already). The size to give the window, or nil to leave it.
    public mutating func measured(_ size: CGSize) -> CGSize? {
        guard candidate == size else {
            candidate = size
            return nil
        }
        isMeasured = true
        guard size != shown else { return nil }
        shown = size
        return size
    }

    /// The most a popup's page may take on a screen with `visible` room, `chrome` of the height going to the popup's
    /// own arrow or title.
    public static func limit(visible: CGSize, chrome: CGFloat) -> CGSize {
        let margin = ExtensionPopover.screenMargin
        return CGSize(width: min(maximum.width, max(minimum.width, (visible.width - 2 * margin).rounded(.down))),
                      height: min(maximum.height, max(minimum.height, (visible.height - 2 * margin - chrome).rounded(.down))))
    }

    public static func fitted(_ size: CGSize, limit: CGSize) -> CGSize {
        CGSize(width: max(minimum.width, min(size.width, limit.width)), height: max(minimum.height, min(size.height, limit.height)))
    }

    /// Runtime.evaluate's parameters: the page's width with nothing holding it, then its height at the width it can have
    /// (not at the window's present one). Null until the page has loaded. Without a doctype the body
    /// is as tall as the window, which would never let it shrink, so its contents are measured there.
    public static func evaluateParams(maxWidth: CGFloat) -> String {
        let data = try? JSONSerialization.data(withJSONObject: ["expression": script(maxWidth: maxWidth), "returnByValue": true])
        return String(decoding: data ?? Data("{}".utf8), as: UTF8.self)
    }

    static func script(maxWidth: CGFloat) -> String {
        """
        (() => { const d = document.documentElement, b = document.body; if (!b || document.readyState !== 'complete') return null;
          const old = d.style.getPropertyValue('width'), priority = d.style.getPropertyPriority('width');
          let w, h;
          try {
            d.style.setProperty('width', 'max-content', 'important');
            w = Math.ceil(d.getBoundingClientRect().width);
            d.style.setProperty('width', Math.min(Math.max(\(Int(minimum.width)), w), \(Int(maxWidth))) + 'px', 'important');
            const style = getComputedStyle(b), px = v => parseFloat(v || '0');
            if (document.compatMode === 'BackCompat') {
              const inside = document.createRange();
              inside.selectNodeContents(b);
              h = Math.ceil(inside.getBoundingClientRect().bottom + px(style.paddingBottom) + px(style.marginBottom));
            } else {
              h = Math.ceil(Math.max(b.getBoundingClientRect().bottom + px(style.marginBottom), b.scrollHeight));
            }
          } finally {
            if (old) d.style.setProperty('width', old, priority);
            else d.style.removeProperty('width');
          }
          return [w, h]; })()
        """
    }

    /// The size in Runtime.evaluate's answer; nil while the page has none.
    public static func size(reply: String?) -> CGSize? {
        guard let reply, let object = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any],
              let value = (object["result"] as? [String: Any])?["value"] as? [Any], value.count == 2,
              let width = (value[0] as? NSNumber)?.doubleValue, let height = (value[1] as? NSNumber)?.doubleValue,
              width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }
}
