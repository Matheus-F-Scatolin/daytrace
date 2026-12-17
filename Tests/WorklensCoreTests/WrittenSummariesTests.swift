import Foundation
import Testing

@testable import WorklensCore

/// I2: the written summaries reach the Weeks tooltips, and Today lists several per app.
@Suite("Written summaries on Weeks and Today")
struct WrittenSummariesTests {
    private func h(_ hour: Double, _ minute: Double = 0) -> Double { hour * 60 + minute }
    private let top = ["Claude Desktop", "Google Calendar", "Gmail"]

    @Test func aMergedBlockSaysItsLongestStretch() {
        let spans = [
            WeekCalendar.Span(app: "Claude Desktop", start: h(9), end: h(9, 20), summary: "You opened the sync screen."),
            WeekCalendar.Span(app: "Claude Desktop", start: h(9, 20), end: h(10, 30), summary: "You split the sync screen."),
            WeekCalendar.Span(app: "Claude Desktop", start: h(10, 30), end: h(11), summary: "You reviewed the split."),
        ]
        let blocks = WeekCalendar.blocks(spans: spans, meetings: [], top: top)
        #expect(blocks.count == 1)
        #expect(blocks[0].summary == "You split the sync screen.")
    }

    @Test func theBlocksOwnAppIsPreferredOverALongerOtherApp() {
        // Claude Desktop wins the slots, but its one sentence covers 8 minutes and Terminal's 10.
        let spans = [
            WeekCalendar.Span(app: "Claude Desktop", start: h(9), end: h(9, 8), summary: "You asked Claude about UPSERT."),
            WeekCalendar.Span(app: "Claude Desktop", start: h(9, 8), end: h(9, 20), summary: nil),
            WeekCalendar.Span(app: "Claude Desktop", start: h(9, 30), end: h(9, 50), summary: nil),
            WeekCalendar.Span(app: "Terminal", start: h(9, 20), end: h(9, 30), summary: "You ran the sync tests."),
            WeekCalendar.Span(app: "Terminal", start: h(9, 50), end: h(10), summary: "You ran the sync tests again."),
        ]
        let blocks = WeekCalendar.blocks(spans: spans, meetings: [], top: top)
        #expect(blocks.map(\.category) == [.app("Claude Desktop")])
        #expect(blocks[0].summary == "You asked Claude about UPSERT.")
    }

    @Test func aBlockWithNoOwnSentenceBorrowsTheLongestThere() {
        let spans = [
            WeekCalendar.Span(app: "Claude Desktop", start: h(9), end: h(9, 45)),
            WeekCalendar.Span(app: "Terminal", start: h(9, 45), end: h(10), summary: "You ran the sync tests."),
        ]
        let blocks = WeekCalendar.blocks(spans: spans, meetings: [], top: top)
        #expect(blocks[0].summary == "You ran the sync tests.")
        let silent = WeekCalendar.blocks(
            spans: [WeekCalendar.Span(app: "Claude Desktop", start: h(9), end: h(10))], meetings: [], top: top
        )
        #expect(silent[0].summary == nil)
    }

    @Test func aDuplicateChipKeepsTheSummaryEitherCarried() {
        let chips = WeekCalendar.meetingChips([
            .init(title: "Pilot customer call", start: h(14), end: h(15)),
            .init(title: "Pilot customer call", start: h(14), end: h(15), summary: "You walked the pilot through sync."),
        ])
        #expect(chips.count == 1)
        #expect(chips[0].summary == "You walked the pilot through sync.")
    }

    @Test func theWeekCarriesBlockAndMeetingSummariesThrough() throws {
        let zone = TimeZone(identifier: "UTC")!
        let week = try #require(ISOWeek.containing(dayString: "2026-09-22", timeZone: zone))
        let start = DayBoundaries.range(day: "2026-09-22", timeZone: zone)!.start
        func block(
            _ app: String, _ from: Double, _ to: Double, source: ActivitySource = .screen,
            title: String? = nil, summary: String?
        ) -> ActivityBlock {
            ActivityBlock(
                id: UUID().uuidString, day: "2026-09-22",
                startAt: start.addingTimeInterval(from * 60), endAt: start.addingTimeInterval(to * 60),
                appKey: app, taskKey: source == .screen ? "work" : "meeting", title: title,
                summaryMd: summary, captureCount: 1, source: source
            )
        }
        let calendar = WeekCalendar.build(
            week: week, stats: nil,
            blocksByDay: ["2026-09-22": [
                block("claude_desktop", h(9), h(11), summary: "  You split the sync screen.\n"),
                block("meeting", h(12), h(13), source: .calendar, title: "Portfolio review",
                      summary: "You went through the portfolio."),
            ]],
            labels: TimelineLabels(apps: ["claude_desktop": "Claude Desktop"]),
            now: start.addingTimeInterval(h(16) * 60), timeZone: zone
        )
        let tuesday = calendar.days[1]
        #expect(tuesday.blocks.first?.summary == "You split the sync screen.")
        #expect(tuesday.meetings.first?.summary == "You went through the portfolio.")
        #expect(calendar.tourBlock?.day == "2026-09-22")
        #expect(calendar.tourBlock?.block.summary == "You split the sync screen.")
    }

    @Test func todayListsAnAppsLongestSummariesInTimeOrder() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        func block(_ app: String, _ from: Double, _ minutes: Double, _ summary: String?, source: ActivitySource = .screen) -> ActivityBlock {
            ActivityBlock(
                id: UUID().uuidString, day: "2026-09-22",
                startAt: start.addingTimeInterval(from * 60), endAt: start.addingTimeInterval((from + minutes) * 60),
                appKey: app, taskKey: "work", summaryMd: summary, captureCount: 1, source: source
            )
        }
        let moments = Waterfall.moments(of: [
            block("claude", 0, 40, "You started an agent session."),
            block("claude", 60, 5, "You glanced at the agent."),
            block("claude", 120, 30, "You reviewed the agent's changes."),
            block("claude", 200, 35, "You fixed a flaky test with Claude."),
            block("claude", 300, 50, "You reviewed the agent's changes."),
            block("terminal", 10, 20, "You ran the tests."),
            block("claude", 400, 90, "Not a screen block.", source: .calendar),
        ])
        // The three longest, the repeated sentence said once (its longer stretch), oldest first.
        #expect(moments["claude"]?.map(\.text) == [
            "You started an agent session.", "You fixed a flaky test with Claude.", "You reviewed the agent's changes.",
        ])
        #expect(moments["claude"]?.map(\.start) == [
            start, start.addingTimeInterval(200 * 60), start.addingTimeInterval(300 * 60),
        ])
        #expect(moments["terminal"]?.count == 1)
    }

    @Test func onlyAnAppBarWithTwoOrMoreListsThem() {
        var chart = Waterfall(
            apps: [.init(name: "Claude Desktop", minutes: 154, key: "claude"), .init(name: "Terminal", minutes: 30, key: "terminal")],
            activeMinutes: 184, longestFocusMinutes: nil, contextSwitches: 0
        )
        let now = Date()
        chart.moments = [
            "claude": [.init(start: now, text: "One."), .init(start: now, text: "Two.")],
            "terminal": [.init(start: now, text: "Only.")],
        ]
        #expect(chart.moments(for: chart.steps[0]).count == 2)
        #expect(chart.moments(for: chart.steps[1]).isEmpty)
        #expect(chart.moments(for: chart.steps.last!).isEmpty)
    }
}
