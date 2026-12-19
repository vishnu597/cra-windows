#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import CraCore
import Testing

/// A developer-mode tab's address line under its title, at every Tab height and Text size (#1174).
struct TabRowSubtitleFitTests {
    /// Line heights of the system font the rows use: 17 pt for a 14 pt title, 14 for 11 pt, and the address's 11 pt.
    private let title14: CGFloat = 17, title11: CGFloat = 14, address: CGFloat = 14

    /// At 36 pt and up both lines fit inside the ring with Arc's 14 pt title; below, the address line goes.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1174"))
    func theAddressLineFitsFrom36WithArcsTitle() {
        #expect(TabSize.fitsSubtitle(rowHeight: 40, titleLine: title14, subtitleLine: address))
        #expect(TabSize.fitsSubtitle(rowHeight: 36, titleLine: title14, subtitleLine: address))
        #expect(!TabSize.fitsSubtitle(rowHeight: 35, titleLine: title14, subtitleLine: address))
        #expect(!TabSize.fitsSubtitle(rowHeight: 28, titleLine: title14, subtitleLine: address))
    }

    /// Windows (PC test, 18 Dec 2026): wherever the address line is kept, both Segoe lines and the fill's padding fit
    /// inside the fill, at every Tab height and Text size; Arc's 40 and 14 keep it.
    @Test func windowsKeptLinesFitInsideTheFill() {
        let address = TabSize.segoeLine(11)
        #expect(TabSize.fitsSubtitle(rowHeight: CGFloat(TabSize.arcHeight), titleLine: TabSize.segoeLine(CGFloat(TabSize.arcText)), subtitleLine: address))
        for height in TabSize.heightChoices {
            for text in TabSize.textChoices {
                let size = TabSize(height: height, text: text)
                let title = TabSize.segoeLine(size.textSize)
                guard TabSize.fitsSubtitle(rowHeight: size.rowHeight, titleLine: title, subtitleLine: address) else { continue }
                let used = title + address + 2 * TabSize.fillVerticalPadding(twoLines: true)
                #expect(used <= size.rowHeight - 2 * TabSize.fillInset, "height \(height), text \(text)")
            }
        }
    }

    /// A smaller title leaves room lower down, with the same space round the lines as at 36 pt; at 28 pt even an
    /// 11 pt title has none.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1174"))
    func aSmallerTitleFitsLower() {
        #expect(TabSize.fitsSubtitle(rowHeight: 33, titleLine: title11, subtitleLine: address))
        #expect(!TabSize.fitsSubtitle(rowHeight: 32, titleLine: title11, subtitleLine: address))
        #expect(!TabSize.fitsSubtitle(rowHeight: 28, titleLine: title11, subtitleLine: address))
    }
}
