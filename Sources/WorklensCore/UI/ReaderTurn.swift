import Foundation

/// Which way the reader moved from one page to the next (E1), so the title can slide the way you
/// travelled and the week's blocks can follow it.
///
/// Days and weeks are `YYYY-MM-DD` strings, so the older of two is the smaller one.
public enum ReaderTurn: Equatable, Sendable {
    /// Nothing to slide: the same page, a first page, or a day turning into a week.
    case none
    /// To an older day or week, the ‹ side: the old title leaves to the right, the new one comes
    /// in from the left.
    case older
    /// To a newer one, the › side: the reverse.
    case newer

    /// The turn between two pages the reader showed, by what they are of.
    public static func between(_ old: ReaderSelection?, _ new: ReaderSelection?) -> ReaderTurn {
        switch (old, new) {
        case let (.day(from)?, .day(to)?), let (.week(from)?, .week(to)?):
            return between(from, to)
        default:
            return .none
        }
    }

    /// The turn from one `YYYY-MM-DD` key to another.
    /// An empty key is a title with no page yet (nothing selected), which nothing slides away
    /// from or into.
    public static func between(_ from: String, _ to: String) -> ReaderTurn {
        guard !from.isEmpty, !to.isEmpty else { return .none }
        if to < from { return .older }
        if to > from { return .newer }
        return .none
    }

    /// Which way the page's content moves on screen: 1 is toward the trailing edge (an older
    /// page arrives from the leading side), -1 toward the leading edge, 0 not at all.
    public var sign: Double {
        switch self {
        case .none: return 0
        case .older: return 1
        case .newer: return -1
        }
    }
}

/// The reader's own motion numbers (E1), beside the seven shared `MotionToken`s: how far a turned
/// page travels and how long it takes. Under Reduce Motion every one of them becomes the shared
/// crossfade (`MotionToken.reducedDuration`) at the call site, with no slide.
public enum ReaderMotion {
    /// The serif title slides this far, in points, as it leaves and as the next one arrives…
    public static let titleSlide = 16.0
    /// …over this long, easing out.
    public static let titleDuration = 0.24

    /// A bar springs from its old height to its new one on this curve, so a day turns into the
    /// next instead of the chart dropping to zero and rising again.
    public static let barMorph = MotionCurve.spring(response: 0.45, dampingFraction: 0.86)
    /// A bar that changes app crossfades its colour this long, in seconds.
    public static let barColourFade = 0.2

    /// The week's blocks come in from this many points the way you travelled; the hour axis
    /// stays where it is…
    public static let weekSlide = 8.0
    /// …over this long.
    public static let weekDuration = 0.22

    /// A page picked in the rail rises this far, in points, as it fades in…
    public static let pageRise = 6.0
    /// …and Settings, which opens beside it rather than under it, comes in from this far right.
    public static let settingsSlide = 12.0
    /// The page being left fades out this fast, in seconds.
    public static let pageOut = 0.12

    /// The page being left dims only once its successor has been building this long, in
    /// seconds: a page already built, or one that builds faster, swaps with no dim at all.
    public static let turningDelay = 0.15
}
