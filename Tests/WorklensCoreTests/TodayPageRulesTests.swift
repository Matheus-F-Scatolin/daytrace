import Foundation
import Testing
@testable import WorklensCore

/// The rules behind Today's page: its axis, its size, the longest focus block, the bar that stays
/// open, the page that follows today, and the pace of a turned title.
@Suite("Today page rules")
struct TodayPageRulesTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    private func chart(_ minutes: Int) -> Waterfall {
        Waterfall(
            apps: [.init(name: "Claude", minutes: minutes)],
            activeMinutes: minutes, longestFocusMinutes: 0, contextSwitches: 0
        )
    }

    @Test("a short day has lines close enough to read", arguments: [
        (12, 15, ["0m", "15m"]),
        (45, 45, ["0m", "15m", "30m", "45m"]),
        (60, 60, ["0m", "15m", "30m", "45m", "1h"]),
        (75, 90, ["0m", "30m", "1h", "1h 30m"]),
        (200, 240, ["0h", "1h", "2h", "3h", "4h"]),
        (240, 240, ["0h", "1h", "2h", "3h", "4h"]),
        (241, 300, ["0h", "2h", "4h"]),
        (372, 420, ["0h", "2h", "4h", "6h"]),
    ])
    func axis(active: Int, scale: Int, labels: [String]) {
        let chart = chart(active)
        #expect(chart.scaleMinutes == scale)
        #expect(chart.ticks.map(chart.tickLabel) == labels)
    }

    @Test func anEmptyDayStillHasAnAxis() {
        #expect(chart(0).scaleMinutes > 0)
        #expect(chart(0).ticks.first == 0)
    }

    @Test func thePlotTakesTheRoomThereIs() {
        #expect(ReaderLayout.plotHeight(page: 400) == 300)
        #expect(ReaderLayout.plotHeight(page: 601) == 350)
        #expect(ReaderLayout.plotHeight(page: 722) == 420)
        #expect(ReaderLayout.plotHeight(page: 1400) == 420)
        #expect(ReaderLayout.roomUnderPlot(page: 532) == 72)
        #expect(ReaderLayout.roomUnderPlot(page: 750) == 170)
        #expect(ReaderLayout.roomUnderPlot(page: 400) == 0)
        #expect(ReaderLayout.gridHeight(page: 500) == 480)
        #expect(ReaderLayout.gridHeight(page: 928) == 800)
    }

    private func focused(on key: String) -> Waterfall {
        var chart = Waterfall(
            apps: [
                .init(name: "Claude", minutes: 200, key: "claude"), .init(name: "Mail", minutes: 100, key: "mail"),
                .init(name: "Zed", minutes: 50, key: "zed"), .init(name: "Slack", minutes: 20, key: "slack"),
                .init(name: "Maps", minutes: 10, key: "maps"), .init(name: "Notes", minutes: 5, key: "notes"),
            ],
            activeMinutes: 385, longestFocusMinutes: 60, contextSwitches: 3
        )
        chart.focus = FocusBlock(
            start: start, end: start.addingTimeInterval(3600), minutes: 60,
            appKey: key, taskKey: "", title: nil
        )
        return chart
    }

    @Test func theLongestFocusBlockIsOnItsAppsBarOrInOthers() throws {
        #expect(focused(on: "mail").focusBar == 1)
        let folded = focused(on: "notes")
        #expect(folded.steps[try #require(folded.focusBar)].kind == .others)
        #expect(chart(60).focusBar == nil)
        let range = try #require(folded.focusRange(timeZone: utc))
        #expect(range == "\(Format.clock(start, timeZone: utc))-\(Format.clock(start.addingTimeInterval(3600), timeZone: utc))")
    }

    @Test func theDayRunsFromItsFirstStartToItsLastEnd() {
        var day = chart(120)
        #expect(day.dayRange(timeZone: utc) == nil)
        day.stretches = ["claude": [.init(start: start, end: start.addingTimeInterval(3600), text: "")]]
        day.meetings = [.init(start: start.addingTimeInterval(7200), end: start.addingTimeInterval(9000), text: "")]
        #expect(day.dayRange(timeZone: utc)
            == "\(Format.clock(start, timeZone: utc)) to \(Format.clock(start.addingTimeInterval(9000), timeZone: utc))")
    }

    @Test func theMarkedFocusComesBackWithItsBar() {
        let request = WaterfallDetailRequest(day: "2026-12-18", chart: focused(on: "mail"), index: 1, focusIndex: 1)
        #expect(request.markedFocus != nil)
        #expect(request.stepped(by: 1).markedFocus == nil)
        #expect(request.stepped(by: 1).stepped(by: -1).markedFocus != nil)
        #expect(WaterfallDetailRequest(day: "2026-12-18", chart: focused(on: "mail"), index: 1).markedFocus == nil)
    }

    @Test func anOpenBarIsFollowedThroughARefresh() throws {
        let day = focused(on: "mail")
        let mail = day.steps[1]
        let other = Waterfall(
            apps: [.init(name: "Mail", minutes: 95), .init(name: "Claude", minutes: 90)],
            activeMinutes: 185, longestFocusMinutes: 0, contextSwitches: 0
        )
        #expect(other.index(following: mail) == 0)
        #expect(other.index(following: day.steps[2]) == nil)
        // An app that is now one of Others takes the card there.
        var folded = mail
        folded.name = "Notes"
        #expect(day.steps[try #require(day.index(following: folded))].kind == .others)
    }

    @Test func aPinnedBarLetsGoOnlyToAPointerThatMoved() {
        #expect(!Waterfall.releasesPin(2, column: 4, travelled: 0))
        #expect(!Waterfall.releasesPin(2, column: 4, travelled: 1))
        #expect(!Waterfall.releasesPin(2, column: 2, travelled: 80))
        #expect(Waterfall.releasesPin(2, column: 3, travelled: 2))
    }

    @Test func fewWaitingIsNotNews() {
        #expect(!ReaderWaiting(pending: 20, onHold: 0, cause: nil).showsUnderChart)
        #expect(ReaderWaiting(pending: 21, onHold: 0, cause: nil).showsUnderChart)
        #expect(ReaderWaiting(pending: 0, onHold: 1, cause: nil).showsUnderChart)
    }

    // MARK: Following today

    @Test func aPageThatHeldTodayMovesOn() {
        var follow = ReaderFollow()
        follow.look(at: .day("2026-12-17"), today: "2026-12-17")
        #expect(follow.next(from: .day("2026-12-17"), today: "2026-12-17") == nil)
        #expect(follow.next(from: .day("2026-12-17"), today: "2026-12-18") == .day("2026-12-18"))
        // Nothing recorded yet, so it waits, and still moves at the next look.
        follow.look(at: .day("2026-12-17"), today: "2026-12-18")
        #expect(follow.next(from: .day("2026-12-17"), today: "2026-12-18") == .day("2026-12-18"))
    }

    @Test func aPastDayYouChoseStays() {
        var follow = ReaderFollow()
        follow.look(at: .day("2026-12-17"), today: "2026-12-17")
        follow.look(at: .day("2026-12-16"), today: "2026-12-17")
        #expect(follow.next(from: .day("2026-12-16"), today: "2026-12-18") == nil)
        follow.look(at: .day("2026-12-17"), today: "2026-12-18")
        #expect(follow.next(from: .day("2026-12-17"), today: "2026-12-18") == nil)
        follow.look(at: nil, today: "2026-12-18")
        #expect(follow.next(from: nil, today: "2026-12-19") == nil)
    }

    @Test func aDayStandingInForTodayMovesOnToo() {
        // Opened early on the 18th, before anything is recorded: the 17th is shown instead.
        var follow = ReaderFollow()
        follow.look(at: .day("2026-12-18"), today: "2026-12-18")
        follow.look(at: .day("2026-12-17"), today: "2026-12-18")
        follow.stand(in: "2026-12-17")
        follow.look(at: .day("2026-12-17"), today: "2026-12-18")
        #expect(follow.next(from: .day("2026-12-17"), today: "2026-12-18") == .day("2026-12-18"))
        // Another day picked since is your own choice, and so is coming back to that one.
        follow.look(at: .day("2026-12-16"), today: "2026-12-18")
        follow.look(at: .day("2026-12-17"), today: "2026-12-18")
        #expect(follow.next(from: .day("2026-12-17"), today: "2026-12-18") == nil)
    }

    @Test func aWeekMovesOnMondayOnly() {
        var follow = ReaderFollow()
        follow.look(at: .week("2026-12-14"), today: "2026-12-18")
        #expect(follow.next(from: .week("2026-12-14"), today: "2026-12-20") == nil)
        #expect(follow.next(from: .week("2026-12-14"), today: "2026-12-21") == .week("2026-12-21"))
    }

    // MARK: Turning

    @Test func onlyATurnFromRestSlides() {
        var pace = ReaderTurnPace()
        // Each turn restarts the clock, so a held arrow never slides until it stops.
        let slid = [0, 0.1, 0.3, 0.6].map { pace.slides(at: start.addingTimeInterval($0)) }
        #expect(slid == [true, false, false, true])
    }

    @Test func theWidestDateIsAmongTheSamples() {
        let samples = ReaderShellCopy.dayTitleSamples(locale: Locale(identifier: "en_GB"))
        #expect(samples.count == 84)
        #expect(samples.contains { $0.contains("Wednesday") && $0.contains("September") })
    }

    @Test(arguments: ["en_US", "pt_BR", "de_DE", "ja_JP"])
    func theSamplesAreWrittenAsTheTitleIs(name: String) {
        let locale = Locale(identifier: name)
        let days = (1...12).flatMap { month in (22...28).map { String(format: "2026-%02d-%02d", month, $0) } }
        #expect(ReaderShellCopy.dayTitleSamples(locale: locale)
            == days.map { ReaderShellCopy.dayTitle($0, locale: locale) })
    }
}
