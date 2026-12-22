/// The first launch card's button colours on Windows, at rest and under the pointer (ImportColors, PrimaryButton and
/// PinCard on the Mac, whose dark half the card follows). XAML's own hover colours are for its grey buttons: they turned
/// the light Continue dark and took a picked site's fill and ring away.
public enum OnboardingTones {
    public static let card = "#161C2F"
    /// Get Started, Continue and Start browsing, with the card's colour as their ink in every state.
    public static let primary = "#E0E0E0"
    public static let primaryHover = "#EBEBEB"
    /// A site to pin.
    public static let row = "#222A43"
    public static let picked = "#33406A"
    /// 60 % of the way from `row` to `picked`, as the Mac's card has it.
    static let rowHover = "#2C375A"

    public struct Tile: Equatable, Sendable {
        public let fill: String
        public let hoverFill: String
        /// The white ring round it, whether or not the pointer is over it.
        public let ringed: Bool
    }

    /// A site's tile: a picked one looks the same under the pointer, another one lifts part of the way.
    public static func tile(picked on: Bool) -> Tile {
        on ? Tile(fill: picked, hoverFill: picked, ringed: true) : Tile(fill: row, hoverFill: rowHover, ringed: false)
    }
}
