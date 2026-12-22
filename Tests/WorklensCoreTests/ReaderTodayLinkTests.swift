import Foundation
import Testing

@testable import WorklensCore

/// E3: Back to today, the word above the date, and where T lands on Weeks.
@Suite("Back to today (E3)")
struct ReaderTodayLinkTests {
    private let utc = TimeZone(identifier: "UTC")!

    @Test("today and the day before are named; other days are left to the date")
    func eyebrow() {
        #expect(ReaderTodayLink.eyebrow(day: "2026-12-17", today: "2026-12-17", timeZone: utc) == "Today")
        #expect(ReaderTodayLink.eyebrow(day: "2026-12-16", today: "2026-12-17", timeZone: utc) == "Yesterday")
        #expect(ReaderTodayLink.eyebrow(day: "2026-12-15", today: "2026-12-17", timeZone: utc) == nil)
        // Across a year.
        #expect(ReaderTodayLink.eyebrow(day: "2026-12-31", today: "2027-01-01", timeZone: utc) == "Yesterday")
    }

    @Test("the capsule shows on another day, and only when today has something to go back to")
    func capsule() {
        let days = ["2026-12-17", "2026-12-16", "2026-12-12"]
        #expect(ReaderTodayLink.offersBackToToday(day: "2026-12-12", today: "2026-12-17", days: days))
        #expect(!ReaderTodayLink.offersBackToToday(day: "2026-12-17", today: "2026-12-17", days: days))
        #expect(!ReaderTodayLink.offersBackToToday(day: nil, today: "2026-12-17", days: days))
        #expect(!ReaderTodayLink.offersBackToToday(day: "2026-12-16", today: "2026-12-18", days: days))
    }

    @Test("T on Weeks lands on this week, or the newest week when this one is empty")
    func thisWeek() {
        // 2026-12-17 is a Thursday; its Monday is the 14th.
        #expect(ReaderTodayLink.thisWeek(
            today: "2026-12-17", mondays: ["2026-12-14", "2026-12-07"], timeZone: utc
        ) == "2026-12-14")
        #expect(ReaderTodayLink.thisWeek(
            today: "2026-12-17", mondays: ["2026-12-07", "2026-11-30"], timeZone: utc
        ) == "2026-12-07")
        #expect(ReaderTodayLink.thisWeek(today: "2026-12-17", mondays: [], timeZone: utc) == "2026-12-14")
    }

    @Test("Back to week: offered on that week's days, gone once you leave it")
    func backToWeek() {
        let back = ReaderTodayLink.weekReturn(from: .week("2026-12-14"))
        #expect(back == ReaderTodayLink.WeekReturn(monday: "2026-12-14"))
        // Only a click made while Weeks showed a week has a week to go back to.
        #expect(ReaderTodayLink.weekReturn(from: .day("2026-12-16")) == nil)
        #expect(ReaderTodayLink.weekReturn(from: nil) == nil)

        func offers(_ link: ReaderTodayLink.WeekReturn?, _ day: String?) -> Bool {
            ReaderTodayLink.offersBackToWeek(link, day: day, timeZone: utc)
        }
        #expect(offers(back, "2026-12-14"))
        #expect(offers(back, "2026-12-20"))
        #expect(!offers(back, "2026-12-13"))
        #expect(!offers(back, "2026-12-21"))
        #expect(!offers(back, nil))
        #expect(!offers(nil, "2026-12-16"))

        // Stepping inside the week keeps it; another week's day, a week or nothing drops it.
        func kept(_ selection: ReaderSelection?) -> ReaderTodayLink.WeekReturn? {
            ReaderTodayLink.keeping(back, after: selection, timeZone: utc)
        }
        #expect(kept(.day("2026-12-16")) == back)
        #expect(kept(.day("2026-12-15")) == back)
        #expect(kept(.day("2026-12-11")) == nil)
        #expect(kept(.week("2026-12-14")) == nil)
        #expect(kept(nil) == nil)
        #expect(ReaderTodayLink.keeping(nil, after: .day("2026-12-16"), timeZone: utc) == nil)
    }

    @Test("Back to this week: on another week, and only when this one has days")
    func backToThisWeek() {
        func offers(_ monday: String?, _ mondays: [String]) -> Bool {
            ReaderTodayLink.offersBackToThisWeek(
                monday: monday, today: "2026-12-17", mondays: mondays, timeZone: utc
            )
        }
        #expect(offers("2026-12-07", ["2026-12-14", "2026-12-07"]))
        #expect(!offers("2026-12-14", ["2026-12-14", "2026-12-07"]))
        #expect(!offers("2026-12-07", ["2026-12-07"]))
        #expect(!offers(nil, ["2026-12-14"]))
    }

    @Test("the rail's Weeks: back to the week being read from Settings, else to this week")
    func weeksLanding() {
        func lands(_ selection: ReaderSelection?, onWeeks: Bool, leavingSettings: Bool, thisWeek: String? = "2026-12-14") -> String? {
            ReaderTodayLink.weeksLanding(
                from: selection, onWeeks: onWeeks, leavingSettings: leavingSettings,
                thisWeek: thisWeek, around: "2026-11-30"
            )
        }
        #expect(lands(.week("2026-12-07"), onWeeks: true, leavingSettings: true) == "2026-12-07")
        #expect(lands(.week("2026-12-07"), onWeeks: true, leavingSettings: false) == "2026-12-14")
        #expect(lands(.week("2026-12-07"), onWeeks: true, leavingSettings: false, thisWeek: nil) == "2026-12-07")
        // From Today, and from Settings opened over Today: the week around the day.
        #expect(lands(.day("2026-12-02"), onWeeks: false, leavingSettings: false) == "2026-11-30")
        #expect(lands(.day("2026-12-02"), onWeeks: false, leavingSettings: true) == "2026-11-30")
        #expect(lands(nil, onWeeks: true, leavingSettings: false) == "2026-11-30")
    }
}
