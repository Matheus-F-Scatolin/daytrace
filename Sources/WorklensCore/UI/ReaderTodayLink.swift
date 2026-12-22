import Foundation

/// The way back to today from anywhere in the reader (E3): the word above the date that says
/// which day it is, the Back to today capsule, and where T lands.
public enum ReaderTodayLink {
    /// `Today` or `Yesterday` above the date, or nil for any other day: the date says the rest.
    public static func eyebrow(day: String, today: String, timeZone: TimeZone = .current) -> String? {
        if day == today { return ReaderShellCopy.today }
        if day == DayBoundaries.shift(day: today, by: -1, timeZone: timeZone) {
            return ReaderShellCopy.yesterday
        }
        return nil
    }

    /// Whether the Today page offers Back to today: you are on another day, and today has
    /// something to go back to. (With nothing recorded today the rail's Today lands on the
    /// newest day, which is not what the capsule promises.)
    public static func offersBackToToday(day: String?, today: String, days: [String]) -> Bool {
        guard let day, day != today else { return false }
        return days.contains(today)
    }

    /// The week T lands on from Weeks: this week when it has days, else the newest week there
    /// is, else this week empty. `mondays` is newest first, as the reader lists them.
    public static func thisWeek(
        today: String, mondays: [String], timeZone: TimeZone = .current
    ) -> String? {
        let current = ISOWeek.containing(dayString: today, timeZone: timeZone)?.start
        if let current, mondays.contains(current) { return current }
        return mondays.first ?? current
    }

    /// Whether Weeks on `monday` offers Back to this week: another week is on screen, and this
    /// one has days to go back to.
    public static func offersBackToThisWeek(
        monday: String?, today: String, mondays: [String], timeZone: TimeZone = .current
    ) -> Bool {
        guard let monday, let current = ISOWeek.containing(dayString: today, timeZone: timeZone)?.start
        else { return false }
        return monday != current && mondays.contains(current)
    }

    /// The week the rail's Weeks lands on. Coming out of Settings it is the week you were
    /// reading; pressed while Weeks is already up it is this week; from Today it is the week
    /// `around` the day.
    public static func weeksLanding(
        from selection: ReaderSelection?, onWeeks: Bool, leavingSettings: Bool,
        thisWeek: String?, around: String?
    ) -> String? {
        guard onWeeks, case let .week(monday)? = selection else { return around }
        return leavingSettings ? monday : thisWeek ?? monday
    }

    // MARK: Back to week

    /// Where Back to week returns to: the week on Weeks that a click opened a day from.
    public struct WeekReturn: Equatable, Sendable {
        public let monday: String

        public init(monday: String) { self.monday = monday }

        /// Whether `day` is one of that week's days.
        func holds(_ day: String, timeZone: TimeZone) -> Bool {
            ISOWeek.containing(dayString: day, timeZone: timeZone)?.start == monday
        }
    }

    /// The way back for a click on Weeks: the week that was on screen, or nil when Weeks was not
    /// showing a week.
    public static func weekReturn(from selection: ReaderSelection?) -> WeekReturn? {
        guard case let .week(monday)? = selection else { return nil }
        return WeekReturn(monday: monday)
    }

    /// The way back once the reader's selection has changed: kept while you step through days of
    /// that same week, dropped as soon as you leave it.
    public static func keeping(
        _ back: WeekReturn?, after selection: ReaderSelection?, timeZone: TimeZone = .current
    ) -> WeekReturn? {
        guard let back, case let .day(day)? = selection, back.holds(day, timeZone: timeZone) else { return nil }
        return back
    }

    /// Whether the day page on `day` offers Back to week. While it does, it is the page's one way
    /// back, so Back to today waits.
    public static func offersBackToWeek(
        _ back: WeekReturn?, day: String?, timeZone: TimeZone = .current
    ) -> Bool {
        guard let back, let day else { return false }
        return back.holds(day, timeZone: timeZone)
    }
}
