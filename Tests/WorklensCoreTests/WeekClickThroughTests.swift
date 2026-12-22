import Foundation
import Testing

@testable import WorklensCore

/// E6: clicking a block or a meeting on Weeks opens its day on the bar that holds it.
@Suite("Weeks: click through to a day")
struct WeekClickThroughTests {
    /// Claude Desktop, Google Calendar, Others (Google Meet, Terminal), Gmail, Total.
    private let day = Waterfall(
        apps: [
            .init(name: "Gmail", minutes: 52),
            .init(name: "Claude Desktop", minutes: 154),
            .init(name: "Terminal", minutes: 21),
            .init(name: "Google Calendar", minutes: 66),
            .init(name: "Google Meet", minutes: 38),
        ],
        activeMinutes: 331, longestFocusMinutes: 108, contextSwitches: 38
    )

    @Test func anAppWithItsOwnBarOpensThatBar() throws {
        let found = try #require(day.bar(for: .app("Google Calendar")))
        #expect(found.index == 1)
        #expect(found.highlight == nil)
    }

    @Test func anAppInsideOthersOpensOthersWithItsRowPickedOut() throws {
        // Terminal was one of the week's top apps, but not one of this day's.
        let found = try #require(day.bar(for: .app("Terminal")))
        #expect(day.steps[found.index].kind == .others)
        #expect(found.highlight == "Terminal")
    }

    @Test func anAppTheDayNeverShowedOpensNothing() {
        #expect(day.bar(for: .app("Figma")) == nil)
    }

    @Test func aMeetingOpensTheMeetingsBarWhenThereIsOne() throws {
        #expect(day.bar(for: .meetings) == nil)
        let withMeetings = Waterfall(
            apps: [.init(name: "Claude Desktop", minutes: 154)],
            activeMinutes: 260, longestFocusMinutes: nil, contextSwitches: 0
        )
        let found = try #require(withMeetings.bar(for: .meetings))
        #expect(withMeetings.steps[found.index].kind == .meetings)
    }

    /// UX 26: with no Meetings bar the call app has the time, so the click lands there.
    @Test func aMeetingWithNoMeetingsBarLandsOnTheAppThatFilledItsTime() throws {
        let zone = TimeZone(identifier: "UTC")!
        let meeting = WeekCalendar.Meeting(title: "Weekly sync", start: 615, end: 645)
        let focus = WaterfallFocus(day: "2026-12-12", meeting: meeting, timeZone: zone)
        let clicked = try #require(focus.stretch)
        #expect(clicked.heading(timeZone: zone) == "10:15 Weekly sync")
        #expect(day.bar(for: focus) == nil)
        var filled = day
        filled.names = ["meet": "Google Meet", "gmail": "Gmail"]
        filled.stretches = [
            "meet": [.init(start: clicked.start, end: clicked.start.addingTimeInterval(1500))],
            "gmail": [.init(start: clicked.start.addingTimeInterval(1500), end: clicked.end)],
        ]
        let found = try #require(filled.bar(for: focus))
        #expect(filled.steps[found.index].kind == .others)
        #expect(found.highlight == "Google Meet")
    }

    @Test func aBlockCarriesItsTimeAndItsSentence() throws {
        let zone = TimeZone(identifier: "UTC")!
        let block = WeekCalendar.Block(
            category: .app("Gmail"), start: 870, end: 930, apps: [], summary: "Answers three threads."
        )
        let focus = try #require(WaterfallFocus(day: "2026-12-12", block: block, timeZone: zone))
        #expect(focus.stretch?.heading(timeZone: zone) == "14:30-15:30")
        #expect(focus.stretch?.text == "Answers three threads.")
    }

    @Test func anOthersBlockOpensOnTheAppThatFilledMostOfIt() {
        let block = WeekCalendar.Block(
            category: .others, start: 600, end: 660,
            apps: [.init(name: "Terminal", minutes: 40), .init(name: "Notes", minutes: 12)]
        )
        #expect(block.focusTarget == .app("Terminal"))
        let app = WeekCalendar.Block(category: .app("Gmail"), start: 600, end: 630, apps: [])
        #expect(app.focusTarget == .app("Gmail"))
        let empty = WeekCalendar.Block(category: .others, start: 600, end: 630, apps: [])
        #expect(empty.focusTarget == nil)
    }

    @Test func aLegendEntryDimsEverythingThatIsNotIt() {
        let gmail = WeekCalendar.Block(category: .app("Gmail"), start: 600, end: 630, apps: [])
        let others = WeekCalendar.Block(category: .others, start: 630, end: 660, apps: [])
        let key = WeekCalendar.LegendKey.category(.app("Gmail"))
        #expect(!key.dims(gmail))
        #expect(key.dims(others))
        #expect(key.dimsMeetings)
        #expect(WeekCalendar.LegendKey.meeting.dims(gmail))
        #expect(!WeekCalendar.LegendKey.meeting.dimsMeetings)
    }
}
