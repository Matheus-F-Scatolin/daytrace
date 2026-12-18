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
    @Test("Back to week: offered on the day Weeks opened, gone once you go anywhere else")
    func backToWeek() {
        let back = ReaderTodayLink.weekReturn(from: .week("2026-12-14"), opening: "2026-12-16")
        #expect(back == ReaderTodayLink.WeekReturn(monday: "2026-12-14", day: "2026-12-16"))
        // Only a click made while Weeks showed a week has a week to go back to.
        #expect(ReaderTodayLink.weekReturn(from: .day("2026-12-16"), opening: "2026-12-16") == nil)
        #expect(ReaderTodayLink.weekReturn(from: nil, opening: "2026-12-16") == nil)

        #expect(ReaderTodayLink.offersBackToWeek(back, day: "2026-12-16"))
        #expect(!ReaderTodayLink.offersBackToWeek(back, day: "2026-12-15"))
        #expect(!ReaderTodayLink.offersBackToWeek(back, day: nil))
        #expect(!ReaderTodayLink.offersBackToWeek(nil, day: "2026-12-16"))

        // The same day again (a reload) keeps it; another day, a week or nothing drops it.
        #expect(ReaderTodayLink.keeping(back, after: .day("2026-12-16")) == back)
        #expect(ReaderTodayLink.keeping(back, after: .day("2026-12-15")) == nil)
        #expect(ReaderTodayLink.keeping(back, after: .week("2026-12-14")) == nil)
        #expect(ReaderTodayLink.keeping(back, after: nil) == nil)
        #expect(ReaderTodayLink.keeping(nil, after: .day("2026-12-16")) == nil)
    }
}
