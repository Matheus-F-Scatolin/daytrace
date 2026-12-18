import Foundation

/// How the tour's card, its progress and the menu-bar panel move (G7), as numbers a test can
/// hold.
///
/// The cut-out and the card travel together on the `entrance` spring, and the card's height
/// follows it, so nothing lands a frame late. The words fade through inside the card as it
/// travels: the old ones out fast, the new ones in at once after the swap, so they arrive with
/// the card and nothing is left drawn where it was. Under Reduce Motion the cut-out jumps and the
/// words fade out and back in place.
public enum TourMotion {
    /// The old words fading out inside the moving card, in seconds…
    public static let contentFadeOut = 0.12
    /// …and the new ones fading in, starting at the swap while the card still travels.
    public static let contentFadeIn = 0.24

    /// The scrim fading in over the reader when the tour starts, in seconds.
    public static let scrimFade = 0.3
    /// The menu-bar panel fading in, in seconds, as it drops into place…
    public static let panelFade = 0.2
    /// …from this many points higher, toward the ring.
    public static let panelDrop = 6.0

    /// The progress bar in place of "3 of 5": one segment per stop, filled up to and including
    /// the one on screen.
    public static func segments(index: Int, count: Int) -> [Bool] {
        (0..<max(count, 0)).map { $0 <= index }
    }
}
