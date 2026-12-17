import Foundation

/// A step the reader could not take (D2): ‹ or ›, or ← and → on the keyboard, pressed on the
/// oldest or newest day or week. The page's title slides a few points that way and springs back,
/// so the press is answered with "there is nothing further this way" instead of nothing.
///
/// The view keys its animation on `count`, so every bump plays it once, and reads `direction`
/// for which way to slide.
public struct ReaderNudge: Equatable, Sendable {
    /// How many times the reader has been nudged; the animation's trigger.
    public private(set) var count = 0
    /// -1 toward the leading edge (the ‹ side), 1 toward the trailing edge, 0 before any bump.
    public private(set) var direction: Double = 0

    public init() {}

    /// A step of `offset` that had nowhere to go. `offset` counts the way `stepReader` and
    /// `stepWeek` do: positive is older, which is the leading ‹ and ←. Zero is not a step.
    public mutating func bump(step offset: Int) {
        guard offset != 0 else { return }
        direction = offset > 0 ? -1 : 1
        count += 1
    }
}
