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
}
