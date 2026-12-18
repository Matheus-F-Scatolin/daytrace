import Foundation
import Testing

@testable import WorklensCore

/// Today detail A: a click on a bar opens a window with the bar's stretches on a strip of the day
/// and every moment in full.
@Suite("Waterfall detail window")
struct WaterfallDetailTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let nine = Date(timeIntervalSince1970: 1_797_066_000) // 2026-12-12 09:00 UTC

    private func at(_ minutes: Int) -> Date { nine.addingTimeInterval(TimeInterval(minutes) * 60) }

    /// Claude and Xcode get bars, Notes and Music go inside Others.
    private func chart() -> Waterfall {
        var chart = Waterfall(
            apps: [
                .init(name: "Claude", minutes: 120, key: "claude"),
                .init(name: "Xcode", minutes: 90, key: "xcode"),
                .init(name: "Safari", minutes: 60, key: "safari"),
                .init(name: "Notes", minutes: 10, key: "notes"),
                .init(name: "Music", minutes: 5, key: "music"),
            ],
            activeMinutes: 285, longestFocusMinutes: 40, contextSwitches: 12
        )
        chart.stretches = [
            "claude": [
                .init(start: at(10), end: at(40), text: "Plans the Usage chart."),
                .init(start: at(40), end: at(70), text: "Plans the Usage chart."),
                .init(start: at(200), end: at(260), text: "Reads a crash log."),
            ],
            "xcode": [.init(start: at(75), end: at(165), text: "Builds the app.")],
            "safari": [.init(start: at(170), end: at(195), text: nil)],
            "notes": [.init(start: at(300), end: at(310), text: "Adds three lines.")],
            "music": [.init(start: at(480), end: at(485), text: "Starts an album.")],
        ]
        chart.names = ["claude": "Claude", "xcode": "Xcode", "safari": "Safari", "notes": "Notes", "music": "Music"]
        return chart
    }

    @Test("an app bar is its own stretches, touching ones joined, and the same sentence said once")
    func appBar() throws {
        let chart = chart()
        let index = try #require(chart.steps.firstIndex { $0.key == "claude" })
        let detail = try #require(WaterfallDetail(chart: chart, index: index))
        #expect(detail.segments.map(\.start) == [at(10), at(200)])
        #expect(detail.segments.first?.end == at(70))
        #expect(detail.moments.map(\.text) == ["Plans the Usage chart.", "Reads a crash log."])
        #expect(!detail.tagsApps)
        #expect(detail.subtitle(timeZone: utc) == "2 moments in 2 stretches, from 09:10 to 13:20")
    }

    @Test("Others is every app no bar names; Total is every app, each moment tagged and in time order")
    func gatheredBars() throws {
        let chart = chart()
        let others = try #require(chart.steps.firstIndex { $0.kind == .others })
        let detail = try #require(WaterfallDetail(chart: chart, index: others))
        #expect(detail.moments.map(\.app) == ["Notes", "Music"])
        #expect(detail.tagsApps)
        let total = try #require(WaterfallDetail(chart: chart, index: chart.steps.count - 1))
        #expect(total.moments.map(\.app) == ["Claude", "Xcode", "Claude", "Notes", "Music"])
        #expect(total.moments.map(\.id) == Array(0..<5))
        #expect(total.segments.count == 6)
    }

    @Test("an app with no summaries has stretches and an empty list that says so")
    func noSummaries() throws {
        let chart = chart()
        let index = try #require(chart.steps.firstIndex { $0.key == "safari" })
        let detail = try #require(WaterfallDetail(chart: chart, index: index))
        #expect(detail.moments.isEmpty)
        #expect(detail.segments.count == 1)
        #expect(detail.emptyLine == "Nothing here was summarized on this day.")
        #expect(detail.subtitle(timeZone: utc) == "0 moments in 1 stretch, from 11:50 to 12:15")
        #expect(WaterfallDetail(chart: chart, index: 99) == nil)
    }

    @Test("the strip runs whole hours around the day, labelled every one, two or three hours")
    func strip() throws {
        let strip = try #require(DayStrip(chart: chart(), timeZone: utc))
        #expect(strip.start == nine)
        // 09:10 to 17:05 is eight hours and some: labels every two, ending on one.
        #expect(strip.every == 2)
        #expect(strip.end == at(600))
        #expect(strip.marks.count == 6)
        #expect(strip.fraction(at(300)) == 0.5)
        #expect(strip.fraction(at(-60)) == 0)
        #expect(strip.fraction(at(900)) == 1)
        let short = DayStrip(from: at(15), to: at(50), timeZone: utc)
        #expect(short.every == 1)
        #expect(short.marks.count == 3)
        #expect(DayStrip(from: at(0), to: at(14 * 60), timeZone: utc).every == 3)
    }

    @Test("Meetings is meeting time with no app on screen, and lists each meeting once by its title")
    func meetingsBar() throws {
        func block(_ from: Int, _ to: Int, _ source: ActivitySource, app: String = "meet", title: String? = nil) -> ActivityBlock {
            ActivityBlock(
                day: "2026-12-12", startAt: at(from), endAt: at(to), appKey: app, taskKey: "meeting",
                title: title, source: source
            )
        }
        let blocks = [
            block(60, 105, .calendar, app: "calendar", title: "Valor <> Adalink"),
            block(60, 105, .granola, app: "granola", title: "Valor <> Adalink"),
            block(67, 88, .screen, app: "claude"),
            block(88, 89, .screen, app: "idle"),
            block(120, 165, .calendar, app: "calendar", title: "Matheus <> Aboda"),
            block(144, 161, .screen, app: "chrome"),
        ]
        var chart = Waterfall(
            apps: [.init(name: "Claude", minutes: 21, key: "claude"), .init(name: "Chrome", minutes: 17, key: "chrome")],
            activeMinutes: 90, longestFocusMinutes: 21, contextSwitches: 4
        )
        chart.stretches = Waterfall.stretches(of: blocks)
        (chart.meetings, chart.offScreen) = Waterfall.meetingStretches(of: blocks)
        #expect(chart.offScreen.map(\.start) == [at(60), at(88), at(120), at(161)])
        #expect(chart.offScreen.map(\.end) == [at(67), at(105), at(144), at(165)])

        let index = try #require(chart.steps.firstIndex { $0.kind == .meetings })
        let detail = try #require(WaterfallDetail(chart: chart, index: index))
        #expect(detail.segments.map(\.start) == [at(60), at(88), at(120), at(161)])
        #expect(detail.moments.map(\.text) == ["Valor <> Adalink", "Matheus <> Aboda"])
        #expect(detail.moments.map(\.start) == [at(60), at(120)])
        #expect(detail.subtitle(timeZone: utc) == "2 meetings in 4 stretches, from 10:00 to 11:45")
        let strip = try #require(DayStrip(chart: chart, timeZone: utc))
        #expect(strip.start == at(60))
        #expect(strip.end >= at(165))
    }

    @Test("previous and next go round the ends")
    func stepping() {
        let chart = chart()
        let request = WaterfallDetailRequest(day: "2026-12-12", chart: chart, index: 0)
        #expect(request.stepped(by: -1).index == chart.steps.count - 1)
        #expect(request.stepped(by: 1).index == 1)
        #expect(request.stepped(by: -1).stepped(by: 1) == request)
        #expect(request.neighbourName(-1) == "Total")
    }

    @Test("the hover card sits beside its bar, flips left at the edge, and stays inside the plot")
    func placement() {
        let right = ChartTooltipPlacement.x(barLeading: 100, barWidth: 15, cardWidth: 200, gap: 10, limit: 720)
        #expect(right.x == 125)
        #expect(!right.flipped)
        let left = ChartTooltipPlacement.x(barLeading: 600, barWidth: 15, cardWidth: 200, gap: 10, limit: 720)
        #expect(left.x == 390)
        #expect(left.flipped)
        #expect(ChartTooltipPlacement.x(barLeading: 50, barWidth: 15, cardWidth: 200, gap: 10, limit: 100, floor: 0).x == 0)
        #expect(ChartTooltipPlacement.y(barTop: 120, cardHeight: 60, minY: -40, maxY: 230) == 120)
        #expect(ChartTooltipPlacement.y(barTop: 200, cardHeight: 60, minY: -40, maxY: 230) == 170)
        #expect(ChartTooltipPlacement.y(barTop: -100, cardHeight: 60, minY: -40, maxY: 230) == -40)
    }
}
