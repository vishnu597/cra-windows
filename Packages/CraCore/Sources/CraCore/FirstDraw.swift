/// When a window that opens unseen may be seen. A window made just now is white until its content's first frame, so
/// Windows' onboarding card stays out of sight until that frame is drawn (#1877), but never for long: a card
/// that never shows would be worse than a white one.
public struct FirstDraw: Equatable, Sendable {
    /// Frames begun with the content in the window: the first draws it, and the third begins once that one was handed over.
    public static let frames = 3
    /// The longest a window stays out of sight, in seconds.
    public static let limit = 1.0

    private var begun = 0
    public private(set) var isShown = false

    public init() {}

    /// A frame begins; `loaded`: the content is in the window. True once, when the window may be seen.
    public mutating func frame(loaded: Bool) -> Bool {
        guard !isShown, loaded else { return false }
        begun += 1
        guard begun >= Self.frames else { return false }
        isShown = true
        return true
    }

    /// `limit` has passed. True when the window wasn't shown yet.
    public mutating func timeUp() -> Bool {
        guard !isShown else { return false }
        isShown = true
        return true
    }
}
