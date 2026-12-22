import Foundation

/// UX 29: two fingers sideways on the trackpad turn the page, once per gesture.
///
/// Pure arithmetic over what the trackpad reports, so the thresholds are held by tests. Nothing
/// follows the fingers: a gesture either becomes one page turn or leaves the page scrolling as it
/// was. The glide after the fingers lift (momentum) never counts.
public struct SwipeTurn: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case began, changed, ended
    }

    /// This far up or down first, and the gesture is a scroll for good.
    public static let verticalWins = 12.0
    /// This far sideways turns the page…
    public static let distance = 60.0
    /// …or this far, when one movement was at least `flickSpeed`: a quick flick.
    public static let flickDistance = 28.0
    public static let flickSpeed = 14.0
    /// Sideways has to beat up-and-down by this much.
    public static let slant = 1.5

    private var x = 0.0
    private var y = 0.0
    private var decided = true

    public init() {}

    /// Feeds one movement and returns the step it makes, if it makes one, in the direction
    /// `stepReader` counts: `-1` is the newer page (fingers moving left), `1` the older one.
    /// `dx` and `dy` follow the fingers: left and up are negative.
    public mutating func feed(dx: Double, dy: Double, phase: Phase) -> Int? {
        switch phase {
        case .began:
            (x, y, decided) = (0, 0, false)
        case .changed:
            break
        case .ended:
            decided = true
            return nil
        }
        guard !decided else { return nil }
        x += dx
        y += dy
        let across = abs(x), along = abs(y)
        if along > Self.verticalWins, along > across {
            decided = true
            return nil
        }
        guard across > along * Self.slant,
              across >= Self.distance || (across >= Self.flickDistance && abs(dx) >= Self.flickSpeed)
        else { return nil }
        decided = true
        return x < 0 ? -1 : 1
    }
}
