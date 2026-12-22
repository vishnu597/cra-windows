import CraCore
import Foundation
import WinSDK

/// Reads a page's toolbar colour off its pixels (CraCore ToolbarSample: the top right corner, as Arc does, #629): the
/// Mac's ToolbarSampler. No `clip`, which would have Chromium emulate it on the live page.
@MainActor
enum WinToolbarSampler {
    /// The canvas a page shows before its first frame (DefaultWhiteBackground in CraCEFWin.cpp).
    private nonisolated static let canvas = "#FFFFFF"

    /// `completion` gets "#RRGGBB", or nil when nothing could be read (no page, a failed capture, a page that went on
    /// loading), so its caller can read again. A reading of only the canvas is taken again a few times
    /// (ToolbarSample.readsOnlyTheCanvas); of a page Cra darkens, whatever background its styles name.
    static func sample(_ page: WebPage, scale: Double, darkened: @escaping @MainActor () -> Bool, attempt: Int = 0,
                       completion: @escaping @MainActor (String?) -> Void) {
        let scrollbar = Double(GetSystemMetrics(2 /* SM_CXVSCROLL */)) / Double(max(GetDpiForSystem(), 96)) * 96
        page.captureScreenshot(params: #"{"format":"png","optimizeForSpeed":true}"#) { [weak page] shot, _ in
            guard let shot else { return completion(nil) }
            Task {
                let read = await Task.detached(priority: .utility) { decode(shot, scale: scale, scrollbarWidth: scrollbar) }.value
                guard let read else { return completion(nil) }
                guard let page, !page.isClosed else { return completion(nil) }
                guard attempt < ToolbarSample.canvasRetries,
                      ToolbarSample.readsOnlyTheCanvas(reading: read.hex, canvas: canvas, background: darkened() ? nil : page.backgroundColor,
                                                       painted: read.painted) else { return completion(read.hex) }
                try? await Task.sleep(for: .seconds(ToolbarSample.canvasRetryDelay))
                // A page that has gone on to load something else is read again by the caller.
                guard !page.isClosed, !page.isLoading else { return completion(nil) }
                sample(page, scale: scale, darkened: darkened, attempt: attempt + 1, completion: completion)
            }
        }
    }

    /// The corner's colour, and whether the capture holds anything besides the canvas.
    private nonisolated static func decode(_ shot: String, scale: Double, scrollbarWidth: Double) -> (hex: String, painted: Bool)? {
        guard let png = PageCapture.png(screenshot: shot), let pixels = Pixels.decode(png, fitting: 8192) else { return nil }
        let rgba = pixels.rgba
        guard let hex = ToolbarSample.hex(rgba: rgba, width: pixels.width, height: pixels.height, scale: scale,
                                          scrollbarWidth: scrollbarWidth) else { return nil }
        let blank = hex.caseInsensitiveCompare(canvas) == .orderedSame && ToolbarSample.onlyCanvas(rgba: rgba, canvas: canvas)
        return (hex, !blank)
    }
}
