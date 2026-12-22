import CoreGraphics
import Foundation
import Testing

@testable import WorklensCore

/// The card on Weeks, the legend, and what a week keeps from the one before it.
@Suite("Weeks: the card and the legend")
struct WeekHoverTests {
    // MARK: Timing

    @Test func theFirstCardWaitsAndTheNextOnesDoNot() {
        #expect(WeekHover.cardWait(arriving: true, isUp: false) == 0.12)
        #expect(WeekHover.cardWait(arriving: true, isUp: true) == 0)
        #expect(WeekHover.cardWait(arriving: false, isUp: true) == 0.09)
    }

    @Test func theGridDimsAfterARestAndThenFollowsAtOnce() {
        #expect(WeekHover.legendWait(arriving: true, isFocused: false) == 0.10)
        #expect(WeekHover.legendWait(arriving: true, isFocused: true) == 0)
        #expect(WeekHover.legendWait(arriving: false, isFocused: false) == 0)
        #expect(WeekHover.legendWait(arriving: false, isFocused: true) == WeekHover.legendHold)
    }

    // MARK: Where the card sits

    private let visible = CGRect(x: -28, y: 100, width: 900, height: 400)

    private func origin(_ size: CGSize, top: CGFloat, column: CGFloat = 200) -> CGPoint {
        WeekHover.cardOrigin(
            size: size, blockTop: top, columnStart: column, columnEnd: column + 110, visible: visible
        )
    }

    @Test func theCardIsLevelWithItsBlockWhenItFits() {
        #expect(origin(CGSize(width: 256, height: 190), top: 180) == CGPoint(x: 318, y: 180))
    }

    @Test func itSlidesUpOnlyAsFarAsItMust() {
        #expect(origin(CGSize(width: 256, height: 190), top: 460).y == 302)
        #expect(origin(CGSize(width: 256, height: 60), top: 460).y == 432)
    }

    @Test func itStaysUnderTheTopWhenItsBlockIsScrolledAway() {
        #expect(origin(CGSize(width: 256, height: 190), top: 40).y == 108)
        // Taller than what is on screen: the heading stays in sight.
        #expect(origin(CGSize(width: 256, height: 600), top: 300).y == 108)
    }

    @Test func itChangesSidesWhenTheRightHasNoRoom() {
        // Ends at 864 at most: 872 less the margin.
        #expect(origin(CGSize(width: 256, height: 100), top: 180, column: 490).x == 608)
        #expect(origin(CGSize(width: 256, height: 100), top: 180, column: 491).x == 227)
    }

    // MARK: The apps

    private func apps(_ count: Int) -> [Waterfall.Item] {
        (0..<count).map { Waterfall.Item(name: "App \($0)", minutes: 20 - $0) }
    }

    @Test func fiveAppsAreAllNamed() {
        let card = WeekCalendar.cardApps(apps(5))
        #expect(card.named.count == 5)
        #expect(card.rest == nil)
    }

    @Test func moreThanFiveNamesFourAndAddsUpTheRest() throws {
        let card = WeekCalendar.cardApps(apps(6))
        #expect(card.named.map(\.name) == ["App 0", "App 1", "App 2", "App 3"])
        let rest = try #require(card.rest)
        #expect(rest.count == 2)
        #expect(rest.minutes == 16 + 15)
        #expect(ReaderShellCopy.more(rest.count) == "2 more")
    }

    // MARK: The times

    private func block(_ start: Double, _ end: Double) -> WeekCalendar.Block {
        WeekCalendar.Block(category: .app("Claude Desktop"), start: start, end: end, apps: [])
    }

    /// The sample Monday: twenty minutes before the standup are too short to draw.
    @Test func theCardSaysTheTimesItsBlockDoesAndNamesTheRest() {
        let standup = WeekCalendar.Meeting(title: "Team standup", start: 560, end: 575)
        let times = WeekCalendar.cardTimes(
            block(540, 660), drawn: .init(start: 575, end: 660), meetings: [standup])
        #expect(times.shown == "09:35-11:00")
        #expect(times.also == "Also 09:00-09:20")
    }

    @Test func aWholeBlockHasNothingToAdd() {
        let whole = WeekCalendar.cardTimes(block(540, 660), drawn: .init(start: 540, end: 660), meetings: [])
        #expect(whole.shown == "09:00-11:00")
        #expect(whole.also == nil)
        // A chip that covers only its own meeting leaves nothing of the block out.
        let after = WeekCalendar.cardTimes(
            block(540, 660), drawn: .init(start: 555, end: 660),
            meetings: [WeekCalendar.Meeting(title: "Standup", start: 540, end: 555)])
        #expect(after.also == nil)
        #expect(WeekCalendar.cardTimes(block(540, 660), drawn: nil, meetings: []).shown == "09:00-11:00")
    }

    @Test func bothEndsCanBeLeftOut() {
        let meetings = [
            WeekCalendar.Meeting(title: "Standup", start: 550, end: 565),
            WeekCalendar.Meeting(title: "Sync", start: 640, end: 650),
        ]
        let times = WeekCalendar.cardTimes(
            block(540, 660), drawn: .init(start: 565, end: 640), meetings: meetings)
        #expect(times.also == "Also 09:00-09:10, 10:50-11:00")
    }

    // MARK: The legend

    private func week(_ names: [String], others: Bool) -> WeekCalendar.Week {
        let block = WeekCalendar.Block(category: .others, start: 600, end: 660, apps: [])
        return WeekCalendar.Week(
            monday: "2026-12-14", title: "", line: "",
            top: names.map { WeekCalendar.TopApp(name: $0, colorHex: 0) },
            days: [WeekCalendar.Day(
                day: "2026-12-14", label: "Mon 14", activeMinutes: 60, isToday: false,
                blocks: others ? [block] : [], meetings: []
            )]
        )
    }

    @Test func othersIsNamedOnlyWhenABlockIsDrawnAsOthers() {
        #expect(week(["Codex"], others: false).legend == [.category(.app("Codex")), .meeting])
        #expect(week(["Codex"], others: true).legend == [.category(.app("Codex")), .category(.others), .meeting])
    }

    @Test func aKeptEntryFollowsYouToAWeekThatHasIt() {
        let next = week(["Codex", "Slack"], others: false)
        #expect(next.keeping(.category(.app("Codex"))) == .category(.app("Codex")))
        #expect(next.keeping(.meeting) == .meeting)
        #expect(next.keeping(.category(.app("Figma"))) == nil)
        #expect(next.keeping(.category(.others)) == nil)
        #expect(next.keeping(nil) == nil)
    }
}
