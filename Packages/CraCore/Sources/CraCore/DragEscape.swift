import Foundation

/// The Escape that cancels a drag in the Windows sidebar does nothing else: the drag sees the key by polling, and the same
/// press then reaches the window as a key too, where it would let the picks go.
public struct DragEscape: Equatable, Sendable {
    /// How long after the drag saw the key its message can still come.
    public static let messageDelay: TimeInterval = 0.5
    /// The drag ended on an Escape whose key message hasn't come yet, since when.
    private var awaited: TimeInterval?
    /// The Escape now down cancelled a drag, so its repeats do nothing either.
    private var held = false

    public init() {}

    /// The drag's own polling saw Escape and cancelled it.
    public mutating func dragSawKey(at now: TimeInterval) {
        awaited = now
        held = false
    }

    /// An Escape key message: whether it is the drag's. `dragging`: a drag is under way, and this cancels it.
    public mutating func takes(isRepeat: Bool, dragging: Bool, at now: TimeInterval) -> Bool {
        if dragging {
            awaited = nil
            held = true
            return true
        }
        if let since = awaited {
            awaited = nil
            held = now - since < Self.messageDelay
            return held
        }
        if isRepeat { return held }
        held = false
        return false
    }
}
