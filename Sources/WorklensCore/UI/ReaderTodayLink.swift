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
}
