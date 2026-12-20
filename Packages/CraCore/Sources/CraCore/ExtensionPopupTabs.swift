import Foundation

/// What an extension's popup sees as its "current window" where the popup can't be opened by Chrome's own action
/// button (Windows on stock CEF). Chrome hangs a popup from the window it was clicked in, so
/// `chrome.tabs.query({active: true, currentWindow: true})` gives the page the user is on. Windows opens the popup
/// page as a browser of its own, which Chrome counts as a window with one tab: the popup itself. Extensions then
/// read their own chrome-extension:// address as the page and say so ("not a website", PC test 18 Dec 2026 with
/// uBlock Origin Lite on example.com).
///
/// `script(pageURL:)` is run in the popup page before its own scripts. It points the popup's current window, and
/// its last focused one, at the window of the tab it was opened over: `tabs.query` with `currentWindow` or
/// `lastFocusedWindow` (or `windowId` WINDOW_ID_CURRENT), `windows.getCurrent`, `windows.getLastFocused` and
/// `tabs.captureVisibleTab` with no window. The tab is found among the other windows' active tabs: the one at
/// `pageURL` when the extension may read addresses, else the one used last (`lastAccessed`), which is the page
/// the popup was opened over.
public enum ExtensionPopupTabs {
    /// JavaScript for the popup page's main frame, as a context is created. Does nothing outside an extension's page.
    public static func script(pageURL: String) -> String {
        "(() => {\n"
            + "const pageURL = \(jsonString(pageURL));\n"
            + body
            + "})();\n"
    }

    /// A string as a JavaScript literal: JSON, with the line separators JSON allows and JavaScript once didn't.
    static func jsonString(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s], options: [])) ?? Data("[\"\"]".utf8)
        let array = String(decoding: data, as: UTF8.self)
        return String(array.dropFirst().dropLast())
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    private static let body = #"""
    if (location.protocol !== 'chrome-extension:' || globalThis.__craPopupTabs) return;
    globalThis.__craPopupTabs = true;
    const CURRENT = -2;
    let target = null, installed = false;
    const install = () => {
      if (installed) return true;
      const c = globalThis.chrome;
      const tabs = c && c.tabs, windows = c && c.windows;
      if (!tabs || typeof tabs.query !== 'function') return false;
      const query = tabs.query.bind(tabs);
      const getCurrent = typeof tabs.getCurrent === 'function' ? tabs.getCurrent.bind(tabs) : null;
      const capture = typeof tabs.captureVisibleTab === 'function' ? tabs.captureVisibleTab.bind(tabs) : null;
      const getWindow = windows && typeof windows.get === 'function' ? windows.get.bind(windows) : null;
      const settle = () => { try { void c.runtime.lastError; } catch (e) {} };
      // Callbacks, which every manifest version takes (MV2 has no promises), as a promise.
      const call = (fn, ...args) => new Promise(resolve => {
        try { fn(...args, v => { settle(); resolve(v); }); } catch (e) { resolve(undefined); }
      });
      const own = () => new Promise(resolve => {
        if (!getCurrent) return resolve(null);
        try { getCurrent(t => { settle(); resolve(t || null); }); } catch (e) { resolve(null); }
      });
      const all = () => new Promise(resolve => {
        try { query({ active: true }, ts => { settle(); resolve(ts || []); }); } catch (e) { resolve([]); }
      });
      const pageTab = () => target || (target = Promise.all([own(), all()]).then(([self, active]) => {
        const others = active.filter(t => (!self || (t.id !== self.id && t.windowId !== self.windowId))
          && !String(t.url || t.pendingUrl || '').startsWith(location.origin + '/'));
        const same = others.filter(t => t.url === pageURL || t.pendingUrl === pageURL);
        const pool = (same.length ? same : others).slice().sort((a, b) => (b.lastAccessed || 0) - (a.lastAccessed || 0));
        return pool[0] || null;
      }));
      const later = (promise, callback) => {
        if (typeof callback !== 'function') return promise;
        promise.then(v => callback(v), () => callback(undefined));
      };
      const mapped = (info, tab) => {
        const out = Object.assign({}, info);
        delete out.currentWindow;
        delete out.lastFocusedWindow;
        out.windowId = tab.windowId;
        return out;
      };
      const pointsHere = info => !!info && typeof info === 'object'
        && (info.currentWindow === true || info.lastFocusedWindow === true || info.windowId === CURRENT);
      const replace = (object, name, fn) => {
        try { object[name] = fn; } catch (e) {}
        if (object[name] !== fn) {
          try { Object.defineProperty(object, name, { value: fn, configurable: true, writable: true }); } catch (e) {}
        }
      };
      replace(tabs, 'query', function (info, callback) {
        if (!pointsHere(info)) return query.apply(null, arguments);
        return later(pageTab().then(tab => call(query, tab ? mapped(info, tab) : info)), callback);
      });
      if (capture) {
        replace(tabs, 'captureVisibleTab', function (windowId, options, callback) {
          if (typeof windowId === 'function') { callback = windowId; windowId = undefined; options = undefined; }
          else if (typeof options === 'function') { callback = options; options = undefined; }
          if (windowId !== undefined && windowId !== null && windowId !== CURRENT) return capture.apply(null, arguments);
          return later(pageTab().then(tab => call(capture, tab ? tab.windowId : windowId, options || {})), callback);
        });
      }
      if (getWindow) {
        const viaPage = original => function (info, callback) {
          if (typeof info === 'function') { callback = info; info = undefined; }
          return later(pageTab().then(tab => tab ? call(getWindow, tab.windowId, info || {}) : call(original, info || {})), callback);
        };
        for (const name of ['getCurrent', 'getLastFocused']) {
          if (typeof windows[name] === 'function') replace(windows, name, viaPage(windows[name].bind(windows)));
        }
      }
      installed = true;
      return true;
    };
    if (!install()) {
      queueMicrotask(install);
      document.addEventListener('readystatechange', install, { once: true });
    }

    """#
}
