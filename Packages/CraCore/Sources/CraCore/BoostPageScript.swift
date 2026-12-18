import Foundation

/// A page's boost stylesheet as one script, for an engine that runs scripts but can't adopt a stylesheet from Cra's
/// own world or draw a Boost's tint (Windows on stock CEF): the Mac's PageStyle.applyBoost and its Canvas fallback
/// (#846, #1741) in the page. The sheet is adopted under `window.__craBoost`, so a second run on the same document
/// replaces it and an empty one takes it off. A boost with a CSS filter on `html` also needs the page's background
/// inside the filtered subtree when the page has none of its own: whether it has one is read once per document,
/// once the page has loaded (a site's own stylesheet may come late) or after five seconds, before Cra's Canvas
/// background is put on, which would read as the page's own. Turned off or left without a filter before the read,
/// the boost leaves no Canvas behind (#1741).
public enum BoostPageScript {
    /// Cra's Canvas background for a filtered page without one of its own.
    public static let canvasCSS = "html { background-color: Canvas !important; }"

    public static func script(css: String) -> String {
        let literal = String(data: (try? JSONSerialization.data(withJSONObject: [css, canvasCSS])) ?? Data("[\"\",\"\"]".utf8),
                             encoding: .utf8) ?? "[\"\",\"\"]"
        return "(()=>{const [css,canvas]=\(literal);const w=window;"
            + "const sheet=n=>{let s=w[n];if(!s){s=w[n]=new CSSStyleSheet();document.adoptedStyleSheets=[...document.adoptedStyleSheets,s];}return s;};"
            + "sheet('__craBoost').replaceSync(css);"
            + "w.__craBoostWant=/filter\\s*:/.test(css);"
            + "const put=()=>{if(w.__craBoostWant||w.__craBoostCanvas)sheet('__craBoostCanvas').replaceSync(w.__craBoostWant&&w.__craBoostCanvasNeeds?canvas:'');};"
            + "if(!w.__craBoostWant||w.__craBoostCanvasNeeds!==undefined)return put();"
            + "if(w.__craBoostReading)return;w.__craBoostReading=true;"
            + "const read=()=>{const clear=v=>!v||v==='transparent'||v==='rgba(0, 0, 0, 0)';"
            + "if(w.__craBoostCanvasNeeds===undefined)w.__craBoostCanvasNeeds=clear(getComputedStyle(document.documentElement).backgroundColor)"
            + "&&clear(getComputedStyle(document.body||document.documentElement).backgroundColor);put();};"
            + "if(document.readyState==='complete')read();"
            + "else{const t=setTimeout(read,5000);addEventListener('load',()=>{clearTimeout(t);read();},{once:true});}})()"
    }
}
