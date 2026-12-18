import Foundation

/// Settings ▸ Tab size as pop-ups of the sliders' steps, for a shell without a slider (Windows' WinUI projection has
/// none): every whole step the Mac's slider stops on, and nothing else.
public extension TabSize {
    static var heightChoices: [Double] { Array(stride(from: heightRange.lowerBound, through: heightRange.upperBound, by: 1)) }
    static var textChoices: [Double] { Array(stride(from: textRange.lowerBound, through: textRange.upperBound, by: 1)) }
}

public extension CornerRoundness {
    static var percentChoices: [Double] {
        Array(stride(from: percentRange.lowerBound, through: percentRange.upperBound, by: percentStep))
    }
}
