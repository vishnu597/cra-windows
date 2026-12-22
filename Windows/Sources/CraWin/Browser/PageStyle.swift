import CraCore
import Foundation

/// What Cra puts on a page's document by the page's site: its Boosts, and Dark websites' kept-light stylesheet (the
/// Mac's PageStyle). A tab's page, a Little Window's and a Peek's all take it. What the document has now stays with the
/// page, so one that moves from a Little Window or Peek into a tab isn't styled again.
@MainActor
extension WebPage {
    /// The styles as the Boosts and Settings stand, live; read from a window's refresh, so a change is observed there.
    /// `newDocument`: the page loaded another document, which has neither yet. `runScript`: that document has loaded,
    /// so the Boosts' JavaScript runs.
    func applyStyles(_ settings: AppSettings, newDocument: Bool = false, runScript: Bool = false) {
        applyKeptLight(settings, newDocument: newDocument)
        applyBoost(settings, newDocument: newDocument, runScript: runScript)
    }

    /// Dark websites' sites kept light (#1452, BrowserManager.applyKeptLight on the Mac): a page on a listed site opts
    /// out of Chromium's force dark with KeptLightPage's stylesheet, and loses it when its site leaves the list or the
    /// switch goes off, without a reload.
    private func applyKeptLight(_ settings: AppSettings, newDocument: Bool) {
        if newDocument { keptLightCSS = "" }
        let css = settings.keptLightCSS(url: currentURL)
        guard css != keptLightCSS else { return }
        executeJavaScript(KeptLightPage.script(css))
        keptLightCSS = css
    }

    /// Arc's Boosts (BrowserManager.applyBoost on the Mac): a page on a boosted site gets its Boosts' stylesheet, live
    /// as a Boost changes or its switch flips. Stock CEF can't draw a Boost's tint, so the stylesheet keeps its filters
    /// (BoostLibrary.pageStyle) and BoostPageScript adds the Canvas background a filtered page without one needs. The
    /// JavaScript runs only where the page's own address is on the Boost's site (Boost.script, #1740).
    private func applyBoost(_ settings: AppSettings, newDocument: Bool, runScript: Bool) {
        if newDocument { boostCSS = "" }
        let url = currentURL
        let style = settings.boostsEnabled ? WinBoosts.shared.library.pageStyle(for: url) : nil
        let css = style?.css ?? ""
        if css != boostCSS {
            executeJavaScript(BoostPageScript.script(css: css))
            boostCSS = css
        }
        if runScript, let js = style?.js, !js.isEmpty { executeJavaScript(Boost.script(js, forPageAt: url)) }
    }
}
