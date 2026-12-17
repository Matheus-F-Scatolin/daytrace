import Foundation

/// How the tour's card, its progress and the menu-bar panel move (G7), as numbers a test can
/// hold.
///
/// The cut-out and the card travel together on the `entrance` spring, and the card's height
/// follows it, so nothing lands a frame late. The old words fade out first, nudged toward the
/// next stop; the new title, sentence and buttons come in one after another once the card has
/// settled, so nobody reads text that is still moving. Under Reduce Motion the cut-out jumps and
/// the words crossfade in place.
public enum TourMotion {
    /// The old content fading out, in seconds…
    public static let contentFadeOut = 0.12
    /// …and how far, in points, it drifts toward the way the tour is going.
    public static let contentNudge = 6.0
    /// How long the card waits after the swap for its spring to settle before the words return.
    public static let settle = 0.33
    /// Each line of the new content fading in, in seconds…
    public static let contentFadeIn = 0.24
    /// …this much after the one above it…
    public static let stagger = 0.04
    /// …rising this many points into place.
    public static let contentRise = 4.0

    /// The scrim fading in over the reader when the tour starts, in seconds.
    public static let scrimFade = 0.3
    /// The menu-bar panel fading in, in seconds, as it drops into place…
    public static let panelFade = 0.2
    /// …from this many points higher, toward the ring.
    public static let panelDrop = 6.0

    /// `1` going forward, `-1` going back, `0` for the same stop.
    public static func direction(from: Int, to: Int) -> Int {
        to == from ? 0 : (to > from ? 1 : -1)
    }

    /// When the line at `position` (0 for the title) starts fading in, after the settle.
    public static func fadeInDelay(_ position: Int) -> Double {
        Double(max(position, 0)) * stagger
    }

    /// The progress bar in place of "3 of 5": one segment per stop, filled up to and including
    /// the one on screen.
    public static func segments(index: Int, count: Int) -> [Bool] {
        (0..<max(count, 0)).map { $0 <= index }
    }
}
