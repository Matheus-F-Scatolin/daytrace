import Foundation

/// How the welcome window moves between its four pages (G5), as numbers a test can hold.
///
/// Continue pushes the next page in from the right and the old one out to the left; Back
/// mirrors it. The heading leads the body by `bodyLag`, so the eye lands on the new title first.
/// The step dot of the current page stretches into a capsule, the finished ones fill with the
/// accent and the ones ahead stay pale. Under Reduce Motion all of it is the 0.15 s crossfade
/// every other motion collapses to (`MotionToken.reducedDuration`).
public enum SetupPageMotion {
    /// How far, in points, a page travels as it arrives or leaves.
    public static let slide = 24.0
    /// How long, in seconds, the body waits behind the heading.
    public static let bodyLag = 0.04
    /// How many dots wide the current page's capsule is: 18 pt over a 6 pt dot.
    public static let currentDotStretch = 3.0

    /// `1` when `to` comes after `from` (Continue: the new page enters from the right), `-1`
    /// when it comes before (Back: from the left), and `0` for the same page.
    public static func direction(from: SetupPage, to: SetupPage) -> Int {
        let here = from.index, there = to.index
        return there == here ? 0 : (there > here ? 1 : -1)
    }

    /// What one step dot is, seen from the page being shown.
    public enum Dot: Equatable, Sendable {
        /// A page already behind you: filled with the accent.
        case done
        /// The page you are on: the stretched capsule.
        case current
        /// A page still ahead: the pale dot.
        case ahead
    }

    /// The dot `each` draws while `current` is the page on screen.
    public static func dot(_ each: SetupPage, current: SetupPage) -> Dot {
        if each == current { return .current }
        return each.index < current.index ? .done : .ahead
    }
}
