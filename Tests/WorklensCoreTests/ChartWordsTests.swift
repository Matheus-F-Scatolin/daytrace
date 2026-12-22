import Foundation
import Testing

@testable import WorklensCore

/// What the charts and their cards say, checked against each other (live test, 2026-12-22).
@Suite("Charts and cards agree")
struct ChartWordsTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let day = "2026-12-15" // a Tuesday
    private var midnight: Date { DayBoundaries.range(day: day, timeZone: utc)!.start }
    private func at(_ hour: Double) -> Date { midnight.addingTimeInterval(hour * 3600) }

    private func block(
        _ app: String, _ from: Double, _ to: Double, source: ActivitySource = .screen, title: String? = nil,
        day: String? = nil
    ) -> ActivityBlock {
        ActivityBlock(
            day: day ?? self.day, startAt: at(from), endAt: at(to), appKey: app, taskKey: "work",
            title: title, source: source)
    }

    private func slice(_ key: String, _ minutes: Int, name: String? = nil) -> Slice {
        Slice(key: key, name: name ?? key, minutes: minutes, share: 0)
    }

    // MARK: A4

    @Test func onlyARunningDayOrWeekSaysYet() {
        let now = at(12)
        #expect(ReaderShellCopy.nothing(.day(day), now: now, timeZone: utc) == "Nothing recorded on this day yet.")
        #expect(ReaderShellCopy.nothing(.day("2026-12-14"), now: now, timeZone: utc) == "Nothing recorded on this day.")
        #expect(ReaderShellCopy.nothing(.week("2026-12-14"), now: now, timeZone: utc) == "Nothing recorded in this week yet.")
        #expect(ReaderShellCopy.nothing(.week("2026-12-07"), now: now, timeZone: utc) == "Nothing recorded in this week.")
    }

    // MARK: A5

    @Test func aChipShowsItsTitleOnlyWhenOneLineFits() {
        #expect(!WeekCalendar.showsTitle(chipHeight: 7))
        #expect(!WeekCalendar.showsTitle(chipHeight: 15))
        #expect(WeekCalendar.showsTitle(chipHeight: 17))
    }

    // MARK: A6

    @Test func todaysStripStopsAtTheHourAfterNow() throws {
        let stats = DailyStats(day: day, activeMinutes: 150, byApp: [slice("claude", 120)])
        let blocks = [
            block("claude", 9, 11),
            block("calendar", 11, 14, source: .calendar, title: "Workshop"),
            block("calendar", 16, 17, source: .calendar, title: "Review"),
        ]
        let chart = try #require(Waterfall.of(stats, labels: TimelineLabels(), blocks: blocks, now: at(11.5)))
        #expect(chart.meetings.map(\.text) == ["Workshop"])
        #expect(DayStrip(chart: chart, timeZone: utc)?.end == at(12))
        #expect(chart.dayRange(timeZone: utc) == "09:00 to 11:30")
    }

    // MARK: A7

    @Test func aStartOnTheEveningBeforeNamesItsDay() throws {
        let stats = DailyStats(day: day, activeMinutes: 180, byApp: [slice("claude", 180)])
        let blocks = [block("claude", -0.5, 1), block("claude", 9, 24)]
        let chart = try #require(Waterfall.of(stats, labels: TimelineLabels(), blocks: blocks))
        // Midnight itself is the day's own end.
        #expect(chart.dayRange(timeZone: utc) == "Monday 23:30 to 00:00")
        let detail = try #require(WaterfallDetail(chart: chart, index: 0))
        #expect(detail.subtitle(in: chart, timeZone: utc) == "0 moments in 2 stretches, from Monday 23:30 to 00:00")
    }

    // MARK: A8

    @Test func theFocusBlockCountsWhatItsAppsBarCounts() throws {
        let blocks = [block("xcode", 9, 10), block("slack", 10, 10.5)]
        let captures = [
            Capture(capturedAt: at(9.1), appBundleId: "xcode.app"),
            Capture(capturedAt: at(10.1), appBundleId: "slack.app"),
        ]
        func session(_ from: Double, _ to: Double, _ bundle: String) -> ForegroundSession {
            ForegroundSession(startAt: at(from), endAt: at(to), appBundleId: bundle, appName: bundle)
        }
        // A quarter of the Xcode hour was really spent in Slack.
        let stats = StatsAggregator.daily(
            day: day, blocks: blocks, captures: captures,
            sessions: [session(9, 9.5, "xcode.app"), session(9.5, 9.75, "slack.app"),
                       session(9.75, 10, "xcode.app"), session(10, 10.5, "slack.app")],
            timeZone: utc)
        let focus = try #require(stats.longestFocusBlock)
        #expect(focus.appKey == "xcode")
        #expect(focus.minutes == 45)
        #expect(stats.byApp.first { $0.key == "xcode" }?.minutes == 45)
        let chart = try #require(Waterfall.of(stats, labels: TimelineLabels(), blocks: blocks))
        #expect(chart.focusSkips)
        #expect(ReaderShellCopy.focusWhen("09:00-10:00", app: "Xcode", skips: true)
            == "09:00-10:00 in Xcode, not counting short switches to other apps")
    }

    // MARK: A9

    @Test func theMeetingsBarSaysWhatItCounts() throws {
        let stats = DailyStats(day: day, activeMinutes: 90, byApp: [slice("claude", 60)])
        let chart = try #require(Waterfall.of(
            stats, labels: TimelineLabels(),
            blocks: [block("claude", 9, 10), block("calendar", 9.5, 10.5, source: .calendar, title: "Review")]))
        let index = try #require(chart.steps.firstIndex { $0.kind == .meetings })
        #expect(chart.sentence(for: chart.steps[index]) == "33% of your active time\nMeeting time with no app on screen.")
        #expect(WaterfallDetail(chart: chart, index: index)?.note == ReaderShellCopy.meetingsNote)
        #expect(WaterfallDetail(chart: chart, index: 0)?.note == nil)
    }

    // MARK: A11, C14

    @Test func leftoversComeLastAndAreNotCalledOther() throws {
        let stats = DailyStats(day: day, activeMinutes: 260, byApp: [
            slice("a", 100), slice("b", 60), slice("c", 40), slice("other", 30), slice("d", 10),
            slice("other", 20, name: "other (3 more)"),
        ])
        let blocks = [block("other", 9, 9.5), block("d", 10, 10.2)]
        let chart = try #require(Waterfall.of(stats, labels: TimelineLabels(), blocks: blocks))
        #expect(chart.others.map(\.name) == ["D", "Unrecognised", "3 more apps"])
        let index = try #require(chart.steps.firstIndex { $0.kind == .others })
        let legend = try #require(WaterfallDetail(chart: chart, index: index)).legend
        #expect(legend.map(\.name) == ["D", "Unrecognised"])
        // The folded row's twenty minutes are not the unrecognised app's.
        #expect(legend.map(\.minutes) == [10, 30])
        let block = try #require(WeekCalendar.blocks(
            spans: [
                .init(app: ReaderShellCopy.unrecognised, start: 540, end: 555), .init(app: "D", start: 555, end: 565),
            ], meetings: [], top: []).first)
        #expect(block.apps.map(\.name) == ["D", "Unrecognised"])
    }

    // MARK: B5, C6

    @Test func noTwoAppsShareAColourWhileOneIsFree() {
        let names = ["Web browser", "Slack", "VS Code", "Terminal", "Notes", "Music"]
        let colors = AppPalette.assign(names.map { ($0, $0) })
        #expect(Set(colors.values).count == names.count)
        #expect(Set(colors.values) == Set(AppPalette.family))
        #expect(colors["Web browser"] == AppPalette.hex(forApp: "Web browser"))
        // Past the palette an app shares its usual colour.
        #expect(AppPalette.assign((names + ["Podcasts"]).map { ($0, $0) })["Podcasts"] == AppPalette.hex(forApp: "Podcasts"))
    }

    @Test func aDayDrawsItsAppsInItsWeeksColours() throws {
        // Slack and the browser hash to one colour. The browser leads the week, Slack this day.
        let monday = "2026-12-14"
        let week = try #require(ISOWeek.containing(dayString: day, timeZone: utc))
        let blocks = [block("slack", 9, 10), block("browser", 10, 10.5)]
        let labels = TimelineLabels.from(Taxonomy.seed)
        let byDay = [day: blocks, monday: [block("browser", -14, -9, day: monday)]]
        let colors = WeekCalendar.colors(week: week, blocksByDay: byDay, labels: labels, now: at(20), timeZone: utc)
        let stats = DailyStats(day: day, activeMinutes: 90, byApp: [slice("slack", 60), slice("browser", 30)])
        let chart = try #require(Waterfall.of(stats, labels: labels, blocks: blocks, week: colors))
        let calendar = WeekCalendar.build(
            week: week, stats: nil, blocksByDay: byDay, labels: labels, now: at(20), timeZone: utc)
        #expect(calendar.top.map(\.name) == ["Web browser", "Slack"])
        for app in calendar.top {
            let step = try #require(chart.steps.first { $0.name == app.name })
            #expect(step.colorHex == app.colorHex)
            #expect(chart.colorHex(forKey: try #require(step.key)) == app.colorHex)
        }
        #expect(Set(calendar.top.map(\.colorHex)).count == 2)
        #expect(calendar.top.first?.colorHex == AppPalette.hex(forApp: "Web browser", key: "browser"))
    }
}
