import Foundation
import Testing
@testable import WorklensCore

@Suite("The Waiting bar on Today")
struct WaterfallWaitingTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let day = "2026-09-22"
    private var midnight: Date { DayBoundaries.range(day: day, timeZone: utc)!.start }
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        midnight.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60))
    }
    private func frames(_ from: Date, _ to: Date, every interval: TimeInterval = 60) -> [Waterfall.WaitingFrame] {
        stride(from: 0, to: to.timeIntervalSince(from), by: interval).map {
            Waterfall.WaitingFrame(at: from.addingTimeInterval($0), interval: interval)
        }
    }
    private func chart() -> Waterfall {
        var chart = Waterfall(
            apps: [.init(name: "Code", minutes: 60, key: "vscode"), .init(name: "Mail", minutes: 20, key: "mail")],
            activeMinutes: 80, longestFocusMinutes: nil, contextSwitches: 1)
        chart.day = day
        chart.names = ["vscode": "Code", "mail": "Mail"]
        chart.stretches = [
            "vscode": [.init(start: at(9), end: at(10), text: "Wrote a test.")],
            "mail": [.init(start: at(10), end: at(10, 20))],
        ]
        return chart
    }

    @Test("recorded time with no summary is a bar before Total, and part of the day")
    func bar() throws {
        let now = at(15, 20)
        let before = chart()
        let after = before.adding(waiting: frames(at(14, 45), now), back: at(15, 40), now: now, timeZone: utc)
        #expect(after.steps.map(\.kind) == [.app, .app, .waiting, .total])
        let step = after.steps[2]
        #expect(step.name == "Waiting" && step.minutes == 35 && step.from == 80)
        #expect(after.steps[3].minutes == 115 && after.activeMinutes == 115)
        #expect(after.sentence(for: step) == "14:45 to 15:20. Daytrace recorded this time and has not summarized it yet. "
            + "It moves into your apps when summaries return at 15:40.")
        #expect(after.dayRange(timeZone: utc) == "09:00 to 15:20")
        #expect(after.rows(for: step).isEmpty)
        #expect(Array(after.steps.prefix(2)) == Array(before.steps.prefix(2)), "no app bar moves")
    }

    @Test("time an app or a meeting already has is not counted twice, and a few minutes draw nothing")
    func overlap() {
        let now = at(12)
        var met = chart()
        met.meetings = [.init(start: at(11), end: at(11, 30), text: "Standup")]
        let after = met.adding(waiting: frames(at(10, 10), at(11, 40)), back: nil, now: now, timeZone: utc)
        #expect(after.waiting.map(\.start) == [at(10, 20), at(11, 30)])
        #expect(after.waiting.map(\.end) == [at(11), at(11, 40)])
        #expect(after.activeMinutes == 80 + 50)
        #expect(met.adding(waiting: frames(at(9), at(10, 24)), back: nil, now: now, timeZone: utc) == met)
        #expect(met.adding(waiting: [], back: nil, now: now, timeZone: utc) == met)
    }

    @Test("a break between screenshots stays a hole, and a call's slower ones do not make one")
    func stretches() {
        let now = at(12)
        let two = Waterfall.waitingStretches(of: frames(at(9), at(9, 10)) + frames(at(9, 30), at(9, 40)), now: now)
        #expect(two.map(\.start) == [at(9), at(9, 30)])
        #expect(two.map(\.end) == [at(9, 10), at(9, 40)])
        #expect(Waterfall.waitingStretches(of: frames(at(9), at(10), every: 300), now: now).map(\.end) == [at(10)])
        // The last one never stands for time that has not happened.
        #expect(Waterfall.waitingStretches(of: [.init(at: at(11, 58), interval: 300)], now: now).map(\.end) == [now])
    }

    @Test("the card names the day, or no time when nobody knows it")
    func words() {
        let now = at(15)
        let weekly = chart().adding(waiting: frames(at(14), now), back: at(24 * 3 + 7), now: now, timeZone: utc)
        #expect(weekly.waitingMeaning?.hasSuffix("when summaries return Friday 07:00.") == true)
        #expect(weekly.waiting.map(\.text) == ["Recorded, and waiting for a summary until Friday 07:00."])
        let unknown = chart().adding(waiting: frames(at(14), now), back: nil, now: now, timeZone: utc)
        #expect(unknown.waitingMeaning?.hasSuffix("when summaries return.") == true)
        #expect(unknown.waiting.map(\.text) == ["Recorded, and waiting for a summary."])
    }

    @Test("its detail lists the stretches, and Total's strip and legend have them too")
    func detail() throws {
        let now = at(15, 20)
        let after = chart().adding(waiting: frames(at(14, 45), now), back: at(15, 40), now: now, timeZone: utc)
        let own = try #require(WaterfallDetail(chart: after, index: 2))
        #expect(own.segments.map(\.key) == [WaterfallDetail.waitingKey])
        #expect(own.moments.map(\.text) == ["Recorded, and waiting for a summary until 15:40."])
        #expect(own.legend.isEmpty && !own.tagsApps)
        let total = try #require(WaterfallDetail(chart: after, index: 3))
        #expect(total.segments.map(\.key) == ["vscode", "mail", WaterfallDetail.waitingKey])
        #expect(total.legend.map(\.name) == ["Code", "Mail", "Waiting"])
        #expect(total.moments.last?.app == "Waiting")
        #expect(DayStrip(chart: after, timeZone: utc)?.end == at(16))
    }

    @Test("only the day's waiting screenshots are read")
    func query() throws {
        let db = try Database.inMemory()
        func capture(_ date: Date, _ status: DescribeStatus, interval: Int?) throws {
            try db.writer.write { db in
                try db.execute(
                    sql: """
                        INSERT INTO captures (id, captured_at, describe_status, interval_seconds, describe_attempts,
                                              is_idle, is_redacted, is_meeting, created_at)
                        VALUES (?, ?, ?, ?, 0, 0, 0, 0, ?)
                        """, arguments: [UUID().uuidString, date, status.rawValue, interval, date])
            }
        }
        try capture(at(-1), .pending, interval: 60)
        try capture(at(9), .described, interval: 60)
        try capture(at(10), .pending, interval: 300)
        try capture(at(11), .pending, interval: nil)
        try capture(at(25), .pending, interval: 60)
        let found = try DescribeQueries(db).waitingFrames(day: day, fallback: 45, timeZone: utc)
        #expect(found == [.init(at: at(10), interval: 300), .init(at: at(11), interval: 45)])
    }
}
