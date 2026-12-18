import Foundation
import Testing

@testable import WorklensCore

/// E2: reading the Today chart with the pointer and the keyboard.
@Suite("Today waterfall: reading the bars")
struct WaterfallInspectTests {
    /// Claude Desktop, Google Calendar, Others, Gmail, Total: five columns.
    private let chart = Waterfall(
        apps: [
            .init(name: "Gmail", minutes: 52),
            .init(name: "Claude Desktop", minutes: 154),
            .init(name: "Terminal", minutes: 21),
            .init(name: "Google Calendar", minutes: 66),
            .init(name: "Google Meet", minutes: 38),
        ],
        activeMinutes: 331, longestFocusMinutes: 108, contextSwitches: 38
    )

    @Test func theWholeColumnIsTheTargetGapsIncluded() {
        // 500 points wide: each column is 100, its bar the middle 56.
        #expect(chart.column(atX: 0, width: 500) == 0)
        // Between bar 0 and bar 1, where the old bar-only target found nothing.
        #expect(chart.column(atX: 99, width: 500) == 0)
        #expect(chart.column(atX: 100, width: 500) == 1)
        #expect(chart.column(atX: 450, width: 500) == 4)
        // The pointer a hair outside either edge still reads the nearest bar.
        #expect(chart.column(atX: -3, width: 500) == 0)
        #expect(chart.column(atX: 503, width: 500) == 4)
    }

    @Test func aChartWithNoWidthHasNoColumn() {
        #expect(chart.column(atX: 10, width: 0) == nil)
    }

    @Test func arrowsMoveOneBarAndStopAtTheEnds() {
        #expect(chart.bar(from: 1, by: 1) == 2)
        #expect(chart.bar(from: 1, by: -1) == 0)
        #expect(chart.bar(from: 0, by: -1) == 0)
        #expect(chart.bar(from: 4, by: 1) == 4)
    }

    @Test func theFirstArrowOpensTheBarAtThatEnd() {
        #expect(chart.bar(from: nil, by: 1) == 0)
        #expect(chart.bar(from: nil, by: -1) == 4)
    }

    /// Today drew an "Other 1m" bar beside an "Others 0m" one: the describer's `other` app made
    /// the top three, and the Others bucket was drawn with nothing in it.
    @Test func theOtherAppGoesInsideOthersAndAnEmptyOthersIsNotDrawn() throws {
        let chart = Waterfall(
            apps: [
                .init(name: "Claude Desktop", minutes: 90, key: "claude"),
                .init(name: "Web browser", minutes: 40, key: "browser"),
                .init(name: "Other", minutes: 1, key: StatsAggregator.otherKey),
            ],
            activeMinutes: 131, longestFocusMinutes: 40, contextSwitches: 6
        )
        #expect(chart.steps.map(\.name) == ["Claude Desktop", "Web browser", ReaderShellCopy.others, ReaderShellCopy.total])
        let others = try #require(chart.steps.first { $0.kind == .others })
        #expect(others.minutes == 1)
        #expect(chart.others.map(\.name) == ["Other"])

        // Three apps and nothing past them: no Others bar at all.
        let three = Waterfall(
            apps: [
                .init(name: "Claude Desktop", minutes: 90, key: "claude"),
                .init(name: "Web browser", minutes: 40, key: "browser"),
                .init(name: "Codex", minutes: 30, key: "codex"),
            ],
            activeMinutes: 160, longestFocusMinutes: 40, contextSwitches: 6
        )
        #expect(!three.steps.contains { $0.kind == .others })
        #expect(three.steps.count == 4)
    }
}
