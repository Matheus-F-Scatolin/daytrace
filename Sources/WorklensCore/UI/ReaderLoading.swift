import Foundation

/// A page still building (E7): a skeleton in the page's own shape instead of a bare spinner,
/// shown only once the build is slow enough to be seen.
public enum ReaderLoading {
    /// The skeleton waits this long, in seconds, before it shows: a page from the cache or a
    /// quick build never flashes it.
    public static let skeletonDelay = 0.12
    /// It fades in over this long once it does…
    public static let skeletonFadeIn = 0.18
    /// …and the page crossfades in over it this long when the build is done.
    public static let contentFade = 0.25
    /// One sweep of the shimmer across the skeleton, in seconds. None under Reduce Motion.
    public static let shimmerPeriod = 1.3

    /// Whether a page shows its skeleton: only while the page being built is not the one on
    /// screen. The minute's rebuild of the open day keeps what is up (a waiting line, an empty
    /// day's sentence) rather than blinking it out for a build of the same page.
    public static func showsSkeleton(
        loading: Bool, onScreen: ReaderSelection?, selected: ReaderSelection?
    ) -> Bool {
        loading && onScreen != selected
    }

    /// Where the shimmer's band is, from 0 (just off the leading edge) to 1 (just off the
    /// trailing edge), `seconds` into the sweep.
    public static func shimmerPhase(at seconds: Double) -> Double {
        let period = shimmerPeriod
        let into = seconds.truncatingRemainder(dividingBy: period)
        return (into < 0 ? into + period : into) / period
    }
}

/// The one-time hint that ← and → change the day (E7). It floats over the Today page the first
/// time the reader shows a day, fades out on its own or at the first arrow, and never comes
/// back: that it was shown is one date in `app_state`, nothing about the day.
public enum ReaderArrowHint {
    public static let key = "reader_arrow_hint_shown"
    public static let text = L10n.string("← → to change day")

    /// The hint waits this long after the page appears, in seconds…
    public static let delay = 0.7
    /// …stays this long…
    public static let visible = 3.0
    /// …and fades in and out over these.
    public static let fadeIn = 0.28
    public static let fadeOut = 0.26

    /// True until the hint has been shown once.
    public static func isDue(in store: AppStateStore) -> Bool {
        ((try? store.getDate(key)) ?? nil) == nil
    }

    public static func record(in store: AppStateStore, at date: Date = Date()) throws {
        try store.setDate(key, date)
    }
}
