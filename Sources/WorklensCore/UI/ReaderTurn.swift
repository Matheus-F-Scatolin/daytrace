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
    /// A title this long at rest is the page you stopped on: VoiceOver says it.
    public static let titleRest = 0.3

    /// The chart's first rise after the window opens: each bar on `timingCurve(0.2, 0.7, 0.2, 1)`
    /// over this long…
    public static let riseDuration = 0.42
    /// …each this long after the one before it…
    public static let riseStagger = 0.04
    /// …the first this long after the chart arrives.
    public static let riseDelay = 0.03
    /// A bar Weeks asked for opens its card this long after its day is drawn.
    public static let pinDelay = 0.15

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

/// Whether a turned title slides. Only a turn from rest does: one that arrives while the last is
/// still sliding swaps the words in place, so holding an arrow reads as dates counting past
/// rather than a slide restarted at every step.
public struct ReaderTurnPace: Equatable, Sendable {
    private var last: Date?

    public init() {}

    /// Records a turn at `now` and says whether it slides. Every turn restarts the clock.
    public mutating func slides(at now: Date) -> Bool {
        defer { last = now }
        guard let last else { return true }
        return now.timeIntervalSince(last) >= ReaderMotion.titleDuration
    }
}

/// The page following today. A page that held today when it was last looked at moves on with the
/// calendar: a reopened window lands on the new day, and an open one rolls over at midnight or
/// after a night asleep. A past day you chose yourself is left where it is.
public struct ReaderFollow: Equatable, Sendable {
    /// The day it was when the page on screen last held today.
    private var heldOn: String?

    public init() {}

    /// Notes what is on screen. A page still waiting to roll over (it held yesterday's today, and
    /// the new day has nothing recorded yet) stays noted until it can.
    public mutating func look(at open: ReaderSelection?, today: String, timeZone: TimeZone = .current) {
        guard let open else { return heldOn = nil }
        if ReaderTick.holdsToday(open, today: today, timeZone: timeZone) {
            heldOn = today
        } else if let day = heldOn, !ReaderTick.holdsToday(open, today: day, timeZone: timeZone) {
            heldOn = nil
        }
    }

    /// Today was asked for with nothing recorded yet, and `day`, the newest there is, is shown in
    /// its place: the page turns to today as soon as it can.
    public mutating func stand(in day: String) {
        heldOn = day
    }

    /// The page to turn to, or nil to stay: today for a day, this week for a week.
    public func next(
        from open: ReaderSelection?, today: String, timeZone: TimeZone = .current
    ) -> ReaderSelection? {
        guard let open, let heldOn, heldOn < today,
              ReaderTick.holdsToday(open, today: heldOn, timeZone: timeZone),
              !ReaderTick.holdsToday(open, today: today, timeZone: timeZone) else { return nil }
        switch open {
        case .day:
            return .day(today)
        case .week:
            return ISOWeek.containing(dayString: today, timeZone: timeZone).map { .week($0.start) }
        }
    }
}

/// How tall the two pages' charts are: they take the room the window gives them.
public enum ReaderLayout {
    /// Today's plot, between the shortest it was ever drawn and a height past which a few bars
    /// only get taller, not clearer.
    public static let plotRange = 300.0...420.0
    /// Everything on Today that is not the plot, at rest: what is above it, the gap under it, the
    /// labels and the page's foot.
    static let aroundPlot = abovePlot + 10 + 45 + 36
    static let abovePlot = 160.0

    /// Today's plot in a page `page` points tall (the title bar left out).
    public static func plotHeight(page: Double) -> Double {
        min(plotRange.upperBound, max(plotRange.lowerBound, (page - aroundPlot).rounded(.down)))
    }

    /// How far under Today's plot the page shows at rest, for a card that hangs below its bar.
    public static func roomUnderPlot(page: Double) -> Double {
        max(0, page - abovePlot - plotHeight(page: page))
    }

    /// Weeks' title and its line, above everything that scrolls or pins.
    public static let weekHeader = 116.0
    /// Weeks' hours: never under twelve hours at forty points.
    public static let shortestGrid = 480.0
    /// The legend, the day headers, the room under the last line and the page's foot.
    static let aroundGrid = 40.0 + 44 + 8 + 36

    /// Weeks' hours in a scrolling area `page` points tall.
    public static func gridHeight(page: Double) -> Double {
        max(shortestGrid, (page - aroundGrid).rounded(.down))
    }
}
