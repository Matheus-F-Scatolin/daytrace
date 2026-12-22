import Foundation
import Testing
@testable import WorklensCore

@Suite("Swiping between pages")
struct SwipeTurnTests {
    private func run(_ moves: [(Double, Double)]) -> [Int] {
        var swipe = SwipeTurn()
        var steps = [swipe.feed(dx: 0, dy: 0, phase: .began)]
        for move in moves { steps.append(swipe.feed(dx: move.0, dy: move.1, phase: .changed)) }
        steps.append(swipe.feed(dx: 0, dy: 0, phase: .ended))
        return steps.compactMap { $0 }
    }

    @Test("fingers left open the newer page, right the older, once per gesture")
    func directions() {
        #expect(run(Array(repeating: (-10, 0), count: 30)) == [-1])
        #expect(run(Array(repeating: (10, 1), count: 30)) == [1])
    }

    @Test("a short flick turns, a short slow drag does not")
    func flick() {
        #expect(run([(-14, 0), (-15, 0)]) == [-1])
        #expect(run(Array(repeating: (-5, 0), count: 10)) == [])
    }

    @Test("a scroll that drifts sideways stays a scroll")
    func vertical() {
        #expect(run([(2, 15)] + Array(repeating: (20, 0), count: 20)) == [])
        #expect(run(Array(repeating: (10, 9), count: 20)) == [])
    }

    @Test("nothing counts outside a gesture")
    func outside() {
        var swipe = SwipeTurn()
        #expect(swipe.feed(dx: -200, dy: 0, phase: .changed) == nil)
        _ = swipe.feed(dx: 0, dy: 0, phase: .began)
        _ = swipe.feed(dx: 0, dy: 0, phase: .ended)
        #expect(swipe.feed(dx: -200, dy: 0, phase: .changed) == nil)
    }
}

@Suite("The month under the date")
struct ReaderMonthTests {
    private let recorded = ["2026-07-31", "2026-08-03", "2026-08-04", "2026-10-08", "2026-10-09"]

    private func month(_ mode: ReaderMonth.Mode = .day, _ selected: String = "2026-10-09") -> ReaderMonth {
        ReaderMonth(mode: mode, selected: selected, recorded: recorded, today: "2026-10-09")
    }

    @Test("the grid is Monday first, and only days with something open")
    func grid() throws {
        let month = month()
        #expect(month.month == "2026-10")
        #expect(month.cells.count == 35)
        #expect(month.cells.first?.day == "2026-09-28")
        #expect(month.cells.first?.number == nil)
        #expect(month.cells.filter(\.opens).map(\.day) == ["2026-10-08", "2026-10-09"])
        #expect(month.cells.filter(\.isToday).map(\.day) == ["2026-10-09"])
        let cell = try #require(month.cursorCell)
        #expect((cell.row, cell.column) == (1, 4))
        #expect(month.pick("2026-10-07") == nil)
        #expect(month.pick("2026-10-08") == "2026-10-08")
    }

    @Test("every month fits the rows the card keeps for it")
    func rows() {
        for offset in 0..<48 {
            let day = ReaderMonth.month("2026-01", shiftedBy: offset) + "-01"
            let cells = ReaderMonth(mode: .day, selected: day, recorded: [day], today: day).cells
            #expect(cells.count <= ReaderMonth.rows * 7)
            #expect(cells.compactMap(\.number).count >= 28)
            #expect(cells.compactMap(\.number).last ?? 0 >= 28)
        }
    }

    /// Presses `arrow` and says where the square went, or nil when it stayed.
    private func press(_ arrow: ReaderMonth.Arrow, _ month: inout ReaderMonth) -> String? {
        let moved = month.move(arrow)
        return moved ? month.cursor : nil
    }

    @Test("‹ › stop at the oldest and the newest month")
    func turning() {
        var month = month()
        #expect(!month.canTurn(by: 1))
        for _ in 0..<5 { month.turn(by: -1) }
        #expect(month.month == "2026-07")
        #expect(!month.canTurn(by: -1))
        #expect(month.cursor == "2026-10-09")
        #expect(month.cursorCell == nil)
    }

    @Test("arrows skip days with nothing, turn the month and stop at the ends")
    func arrows() {
        var month = month()
        #expect(press(.right, &month) == nil)
        #expect(press(.left, &month) == "2026-10-08")
        // However long the gap: two months with nothing in them here.
        #expect(press(.left, &month) == "2026-08-04")
        #expect(press(.left, &month) == "2026-08-03")
        #expect(press(.left, &month) == "2026-07-31")
        #expect(month.month == "2026-07")
        #expect(press(.left, &month) == nil)
        #expect(press(.right, &month) == "2026-08-03")
        #expect(press(.down, &month) == nil)
    }

    @Test("from a today with nothing in it yet, the arrows still go back")
    func emptyToday() {
        var month = month(.day, "2026-10-12")
        #expect(press(.right, &month) == nil)
        #expect(press(.left, &month) == "2026-10-09")
        month = self.month(.week, "2026-10-19")
        #expect(press(.down, &month) == nil)
        #expect(press(.up, &month) == "2026-10-05")
    }

    @Test("on Weeks a whole week opens, by its Monday")
    func weeks() {
        var month = month(.week, "2026-08-03")
        #expect(month.month == "2026-08")
        #expect(month.cells.first?.number == 27)
        #expect(month.cells.filter(\.opens).count == 14)
        #expect(month.pick("2026-08-09") == "2026-08-03")
        #expect(month.pick("2026-08-12") == nil)
        #expect(press(.up, &month) == "2026-07-27")
        #expect(month.month == "2026-07")
    }

    @Test("names follow the viewer's language")
    func words() {
        #expect(month().title(locale: Locale(identifier: "en_US")) == "October 2026")
        #expect(ReaderMonth.weekdayLetters(locale: Locale(identifier: "en_US")) == ["M", "T", "W", "T", "F", "S", "S"])
    }

    @Test("every recorded day is found, however far back")
    func allDays() throws {
        let db = try Database.inMemory()
        let store = CaptureStore(db)
        let days = ["2024-02-29", "2026-08-03", "2026-10-09"]
        #expect(try DayIndex(db).allRecordedDays().isEmpty)
        for day in days {
            let start = try #require(DayBoundaries.range(day: day)?.start)
            for offset in [0.0, 3600, 80_000] {
                try store.insert(Capture(capturedAt: start.addingTimeInterval(offset), describeStatus: .described))
            }
        }
        #expect(try DayIndex(db).allRecordedDays() == days.reversed())
        #expect(try DayIndex(db).allRecordedDays() == DayIndex(db).recordedDays(limit: 100))
    }

    @Test("a day picked from far back loads whole pages down to it")
    func reaching() {
        var paging = ReaderPaging()
        #expect(paging.reaching("2020-01-01") == paging)
        paging.loadedFrom = "2026-08-11"
        paging.pagesLoaded = 1
        #expect(paging.reaching("2026-08-11") == paging)
        let far = paging.reaching("2026-05-01")
        #expect(far.pagesLoaded == 3)
        #expect(far.loadedFrom == "2026-04-13")
    }
}

@Suite("Finding a moment")
struct MomentSearchTests {
    private struct Fixture {
        let db: WorklensCore.Database
        let nine: Date
        let day = "2026-10-06"

        init() throws {
            db = try Database.inMemory()
            nine = try #require(DayBoundaries.range(day: day)?.start).addingTimeInterval(9 * 3600)
        }

        func stretch(_ from: Double, _ to: Double, app: String = "slack", summary: String?, screen: String? = nil) throws {
            try ActivityBlockStore(db).upsert(ActivityBlock(
                day: day, startAt: nine.addingTimeInterval(from * 60), endAt: nine.addingTimeInterval(to * 60),
                appKey: app, taskKey: "reading", summaryMd: summary, captureCount: 2
            ))
            for minute in [from + 1, from + 2] {
                let at = nine.addingTimeInterval(minute * 60)
                let capture = Capture(capturedAt: at, appName: app, windowTitle: screen, describeStatus: .described)
                try CaptureStore(db).insert(capture)
                if let summary {
                    try DescriptionStore(db).insert(Description(
                        captureId: capture.id, provider: "gemini", model: "m", appKey: app, taskKey: "reading",
                        summaryMd: summary, createdAt: at))
                }
            }
        }

        func find(_ query: String, limit: Int = MomentSearch.limit) throws -> [MomentHit] {
            try MomentSearch(db, redactor: TextRedactor()).newest(query, limit: limit)
        }
    }

    @Test("newest first, one row per stretch, at the time the stretch began")
    func newestFirst() throws {
        let fixture = try Fixture()
        try fixture.stretch(0, 10, summary: "You read the invoice from Acme.")
        try fixture.stretch(20, 30, app: "mail", summary: "You sent an invoice.")
        try fixture.stretch(40, 50, summary: "You wrote notes.")
        let hits = try fixture.find("invoi")
        #expect(hits.map(\.start) == [20.0, 0].map { fixture.nine.addingTimeInterval($0 * 60) })
        #expect(hits.first?.text == "You sent an invoice.")
        #expect(hits.first?.line.first { $0.matches }?.text == "invoi")
        #expect(try fixture.find("invoice", limit: 1).count == 1)
        #expect(try fixture.find("nothing").isEmpty)
        #expect(try fixture.find("  \" * ").isEmpty)
    }

    @Test("a word can be the app's name")
    func appNames() throws {
        let fixture = try Fixture()
        try fixture.stretch(0, 10, app: "slack", summary: "You read the invoice.")
        try fixture.stretch(20, 30, app: "mail", summary: "You read the invoice.")
        #expect(try fixture.find("slack invoice").map(\.appKey) == ["slack"])
        #expect(try fixture.find("mail").map(\.appKey) == ["mail"])
        #expect(try fixture.find("mail contract").isEmpty)
    }

    @Test("what was on screen counts, is shown when the sentence lacks it, and is redacted")
    func onScreen() throws {
        let fixture = try Fixture()
        try fixture.stretch(0, 10, summary: "You paid a supplier.", screen: "Checkout 4111 1111 1111 1111 Rambler")
        let hit = try #require(try fixture.find("rambler").first)
        #expect(hit.text.contains("Rambler"))
        #expect(!hit.text.contains("4111"))
    }

    @Test("time away is not a moment")
    func away() throws {
        let fixture = try Fixture()
        let key = try #require(StatsAggregator.inactiveKeys.first)
        try fixture.stretch(0, 10, app: key, summary: "The lock screen.")
        #expect(try fixture.find("lock").isEmpty)
    }

    @Test("a match far into a long line is brought near its start")
    func trimming() {
        let line = MomentSearch.line(
            "You compared the two suppliers and then opened the invoice they sent", words: ["invoice"])
        #expect(line.map(\.text).joined() == "…suppliers and then opened the invoice they sent")
        #expect(line.filter(\.matches).map(\.text) == ["invoice"])
        #expect(MomentSearch.line("São Paulo", words: ["sao"]).first == .init("São", matches: true))
        #expect(MomentSearch.matches(of: ["voice"], in: "invoice").isEmpty)
    }

    @Test("a result opens on its app's bar, and on its own row there")
    func opens() throws {
        var chart = Waterfall(
            apps: ["a", "b", "c", "d"].enumerated().map { .init(name: $1.uppercased(), minutes: 40 - $0, key: $1) },
            activeMinutes: 160, longestFocusMinutes: nil, contextSwitches: 0)
        let start = Date(timeIntervalSince1970: 1_000_000)
        chart.stretches = [
            "a": [
                .init(start: start, end: start.addingTimeInterval(600), text: "One"),
                .init(start: start.addingTimeInterval(1200), end: start.addingTimeInterval(1800), text: "Two"),
            ],
            "d": [.init(start: start, end: start.addingTimeInterval(600), text: "Three")],
        ]
        let found = FoundMoment(appKey: "a", start: start.addingTimeInterval(1200))
        let index = try #require(found.barIndex(in: chart))
        #expect(chart.steps[index].key == "a")
        let detail = try #require(WaterfallDetail(chart: chart, index: index))
        #expect(found.row(in: detail).flatMap { id in detail.moments.first { $0.id == id }?.text } == "Two")
        let inOthers = FoundMoment(appKey: "d", start: start)
        #expect(inOthers.barIndex(in: chart).map { chart.steps[$0].kind } == .others)
        #expect(FoundMoment(appKey: "gone", start: start).barIndex(in: chart).map { chart.steps[$0].kind } == .total)
        let request = WaterfallDetailRequest(day: "2026-10-06", chart: chart, index: index, found: found)
        #expect(request.stepped(by: 1).found == nil)
    }
}
