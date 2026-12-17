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
}
