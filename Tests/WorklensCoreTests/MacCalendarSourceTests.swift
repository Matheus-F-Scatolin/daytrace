import Foundation
import Testing
@testable import WorklensCore

private let window = DateInterval(
    start: ContextDates.parseISO8601("2026-09-06T00:00:00Z")!,
    end: ContextDates.parseISO8601("2026-09-08T00:00:00Z")!
)

private func time(_ iso: String) -> Date { ContextDates.parseISO8601(iso)! }

private func tempConfig() -> Config {
    var config = Config.defaults()
    config.dataDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("worklens-maccal-\(UUID().uuidString)")
    return config
}

/// This Mac's calendars, as a list the test writes.
private struct FakeMacCalendar: MacCalendarReader {
    var isAuthorized = true
    var listing: [MacCalendarEvent] = []

    func events(in window: DateInterval) throws -> [MacCalendarEvent] { listing }
}

private let you = MacCalendarEvent.Attendee(email: "you@example.com", responseStatus: "accepted", isYou: true)
private let ana = MacCalendarEvent.Attendee(email: "ana@acme.com", responseStatus: "tentative", isYou: false)

private func review(
    id: String = "ek:evt-1",
    title: String = "Portfolio review",
    attendees: [MacCalendarEvent.Attendee] = [you, ana],
    cancelled: Bool = false
) -> MacCalendarEvent {
    MacCalendarEvent(
        id: id,
        title: title,
        start: time("2026-09-07T10:00:00Z"),
        end: time("2026-09-07T11:00:00Z"),
        isAllDay: false,
        notes: "Quarterly marks.\nJoin with Google Meet: https://meet.google.com/abc-defg-hij",
        isCancelled: cancelled,
        attendees: attendees
    )
}

// MARK: - Mapping

@Suite("This Mac's calendars: mapping")
struct MacCalendarMappingTests {
    @Test("a timed event with a Meet link in its notes is a meeting, spelled like the Calendar API's")
    func timedConference() {
        let event = MacCalendarSync.map(review())
        #expect(event.source == .calendar)
        #expect(event.externalId == "ek:evt-1")
        #expect(event.title == "Portfolio review")
        #expect(event.isMeeting)
        #expect(event.startAt == time("2026-09-07T10:00:00Z"))
        #expect(event.endAt == time("2026-09-07T11:00:00Z"))
        #expect(event.participants == ["ana@acme.com (tentative)", "you@example.com (accepted)"])
    }

    @Test("attendees in another order make the same row, so a relaunch rewrites nothing")
    func attendeeOrder() {
        let one = MacCalendarSync.map(review(attendees: [you, ana]))
        let other = MacCalendarSync.map(review(attendees: [ana, you]))
        #expect(one.participantsJson == other.participantsJson)
        #expect(one.rawJson == other.rawJson)
    }

    @Test("an all-day entry is a label on the day, never a meeting")
    func allDay() {
        var event = review()
        event.isAllDay = true
        #expect(!MacCalendarSync.map(event).isMeeting)
    }

    @Test("EventKit's 23:59:59 end of an all-day entry becomes the next midnight")
    func allDayEnd() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let start = time("2026-09-07T00:00:00Z")
        #expect(MacCalendarSync.allDayEnd(time("2026-09-07T23:59:59Z"), start: start, calendar: calendar)
            == time("2026-09-08T00:00:00Z"))
        #expect(MacCalendarSync.allDayEnd(time("2026-09-08T00:00:00Z"), start: start, calendar: calendar)
            == time("2026-09-08T00:00:00Z"))
        #expect(MacCalendarSync.allDayEnd(start, start: start, calendar: calendar)
            == time("2026-09-08T00:00:00Z"), "an entry that ends where it starts still covers its day")
    }

    @Test("a meeting you declined is not time you spent")
    func declined() {
        let declined = MacCalendarEvent.Attendee(email: "you@example.com", responseStatus: "declined", isYou: true)
        #expect(!MacCalendarSync.map(review(attendees: [declined, ana])).isMeeting)
    }

    @Test("no conference link anywhere means no meeting, as on the Calendar API path")
    func noConference() {
        var event = review()
        event.notes = "Room 4"
        #expect(!MacCalendarSync.map(event).isMeeting)
        event.url = "https://acme.zoom.us/j/123"
        #expect(MacCalendarSync.map(event).isMeeting)
    }

    @Test("a call that runs for days is a typo or a hold, not a meeting")
    func multiDay() {
        var event = review()
        event.end = time("2026-09-10T11:00:00Z")
        #expect(!MacCalendarSync.map(event).isMeeting)
    }

    @Test("each instance of a recurring event has its own id, kept when that instance moves")
    func recurringIds() {
        let monday = time("2026-09-07T10:00:00Z")
        #expect(MacCalendarSync.externalId(identifier: "abc", occurrence: nil) == "ek:abc")
        #expect(MacCalendarSync.externalId(identifier: "abc", occurrence: monday)
            == "ek:abc_" + ContextDates.iso8601(monday))
        #expect(MacCalendarSync.externalId(identifier: "abc", occurrence: monday)
            != MacCalendarSync.externalId(identifier: "abc", occurrence: monday.addingTimeInterval(7 * 86400)))
    }

    @Test("EventKit's participant answers read as the Calendar API's words")
    func responseStatuses() {
        #expect(MacCalendarSync.responseStatus(1) == "needsAction")
        #expect(MacCalendarSync.responseStatus(2) == "accepted")
        #expect(MacCalendarSync.responseStatus(3) == "declined")
        #expect(MacCalendarSync.responseStatus(4) == "tentative")
        #expect(MacCalendarSync.responseStatus(0) == nil)
    }

    @Test("a participant's address comes out of its mailto URL, and nothing else is an address")
    func participantEmail() {
        #expect(MacCalendarSync.email(fromParticipantURL: URL(string: "mailto:Ana@Acme.com")) == "ana@acme.com")
        #expect(MacCalendarSync.email(fromParticipantURL: URL(string: "mailto:ana%40acme.com?subject=x")) == "ana@acme.com")
        #expect(MacCalendarSync.email(fromParticipantURL: URL(string: "https://acme.com")) == nil)
        #expect(MacCalendarSync.email(fromParticipantURL: nil) == nil)
    }

    @Test("only your own events: nobody on it, or you are")
    func yours() {
        #expect(review(attendees: []).isYours)
        #expect(review(attendees: [you, ana]).isYours)
        #expect(!review(attendees: [ana]).isYours)
    }

    typealias Account = MacCalendarSync.AccountNames

    @Test("Google names your primary calendar after you, and that name counts")
    func googlePrimaryName() {
        let google = Account(title: "Google", calendarTitles: ["You@Example.com", "Holidays"])
        let icloud = Account(title: "iCloud", calendarTitles: ["Work", "Home"])
        #expect(MacCalendarSync.yourAddresses([google, icloud]) == ["you@example.com"])
    }

    @Test("a colleague's calendar shared with you under their address never makes them you")
    func colleagueCalendarName() {
        // Beside yours in the same account: two names compete, so neither is trusted.
        let both = Account(title: "Google", calendarTitles: ["you@example.com", "ana@example.com"])
        #expect(MacCalendarSync.yourAddresses([both]).isEmpty)
        // An account named after you says who you are; its other calendar names do not.
        let exchange = Account(title: "you@example.com", calendarTitles: ["Calendar", "ana@example.com"])
        #expect(MacCalendarSync.yourAddresses([exchange]) == ["you@example.com"])
        // EventKit already knows you in this account, so no calendar name is needed.
        let marked = Account(
            title: "Google", calendarTitles: ["ana@example.com"], markedAsYou: ["You@example.com"]
        )
        #expect(MacCalendarSync.yourAddresses([marked]) == ["you@example.com"])
    }
}

// MARK: - Sync

@Suite("This Mac's calendars: sync")
struct MacCalendarSyncTests {
    @Test("a listing is stored once, and an unchanged second round touches nothing")
    func idempotent() throws {
        let config = tempConfig()
        defer { try? FileManager.default.removeItem(at: config.dataDir) }
        let store = ContextEventStore(try Database.inMemory())
        let reader = FakeMacCalendar(listing: [review()])

        #expect(try MacCalendarSync.sync(reader: reader, window: window, into: store, config: config).inserted == 1)
        let again = try MacCalendarSync.sync(reader: reader, window: window, into: store, config: config)
        #expect(again.inserted == 0 && again.updated == 0 && again.skipped == 1)
        #expect(try store.count(source: .calendar) == 1)
    }

    @Test("a cancelled event deletes the row it used to have")
    func cancelled() throws {
        let config = tempConfig()
        defer { try? FileManager.default.removeItem(at: config.dataDir) }
        let store = ContextEventStore(try Database.inMemory())
        _ = try MacCalendarSync.sync(reader: FakeMacCalendar(listing: [review()]), window: window, into: store, config: config)

        _ = try MacCalendarSync.sync(
            reader: FakeMacCalendar(listing: [review(cancelled: true)]), window: window, into: store, config: config
        )
        #expect(try store.find(source: .calendar, externalId: "ek:evt-1") == nil)
    }

    @Test("an event the listing stops naming is removed, and so are the Calendar API's rows")
    func unlisted() throws {
        let config = tempConfig()
        defer { try? FileManager.default.removeItem(at: config.dataDir) }
        let store = ContextEventStore(try Database.inMemory())
        // A row the Calendar API stored before Calendar access was allowed.
        try store.save(ContextEvent(
            source: .calendar, externalId: "google-evt", startAt: time("2026-09-07T10:00:00Z"),
            endAt: time("2026-09-07T11:00:00Z"), title: "Portfolio review", isMeeting: true
        ))
        _ = try MacCalendarSync.sync(
            reader: FakeMacCalendar(listing: [review(), review(id: "ek:evt-2", title: "Standup")]),
            window: window, into: store, config: config
        )
        #expect(try store.find(source: .calendar, externalId: "google-evt") == nil)

        _ = try MacCalendarSync.sync(reader: FakeMacCalendar(listing: [review()]), window: window, into: store, config: config)
        #expect(try store.find(source: .calendar, externalId: "ek:evt-2") == nil)
        #expect(try store.find(source: .calendar, externalId: "ek:evt-1") != nil)
    }

    @Test("a colleague's meeting you are not on is never stored")
    func othersAreSkipped() throws {
        let config = tempConfig()
        defer { try? FileManager.default.removeItem(at: config.dataDir) }
        let store = ContextEventStore(try Database.inMemory())
        let result = try MacCalendarSync.sync(
            reader: FakeMacCalendar(listing: [review(attendees: [ana])]), window: window, into: store, config: config
        )
        #expect(result.inserted == 0 && result.skipped == 1)
        #expect(try store.count(source: .calendar) == 0)
    }

    @Test("without Calendar access the round fails as not configured, and stores nothing")
    func notAuthorized() throws {
        let config = tempConfig()
        let store = ContextEventStore(try Database.inMemory())
        #expect(throws: ContextSyncError.self) {
            _ = try MacCalendarSync.sync(
                reader: FakeMacCalendar(isAuthorized: false, listing: [review()]),
                window: window, into: store, config: config
            )
        }
        #expect(try store.count(source: .calendar) == 0)
    }
}

// MARK: - Which way Calendar reads

@Suite("Calendar backend")
struct CalendarBackendTests {
    @Test("Calendar access wins, with or without a Google grant; neither means not configured")
    func choice() {
        var config = tempConfig()
        let noGrant = GoogleAuth(config: config, tokens: InMemoryTokenStore())
        #expect(CalendarSource(auth: noGrant).backend == nil)
        #expect(!CalendarSource(auth: noGrant).isConfigured(config))
        #expect(CalendarSource(auth: noGrant, mac: FakeMacCalendar()).backend == .thisMac)
        #expect(CalendarSource(auth: noGrant, mac: FakeMacCalendar()).isConfigured(config))

        config.googleClientID = "client-id.apps.googleusercontent.com"
        config.googleClientSecret = "GOCSPX-secret"
        let grant = GoogleAuth(
            config: config,
            tokens: InMemoryTokenStore(GoogleAuth.Tokens(
                accessToken: "ya29.x", refreshToken: "1//r", expiresAt: Date(), email: "me@example.com", scope: nil
            ))
        )
        #expect(CalendarSource(auth: grant).backend == .googleAPI)
        #expect(CalendarSource(auth: grant, mac: FakeMacCalendar(isAuthorized: false)).backend == .googleAPI)
        #expect(CalendarSource(auth: grant, mac: FakeMacCalendar()).backend == .thisMac)
    }

    @Test("a round with Calendar access reads this Mac and never the network")
    func syncReadsThisMac() async throws {
        let config = tempConfig()
        defer { try? FileManager.default.removeItem(at: config.dataDir) }
        let store = ContextEventStore(try Database.inMemory())
        let source = CalendarSource(
            auth: GoogleAuth(config: config, tokens: InMemoryTokenStore()),
            mac: FakeMacCalendar(listing: [review()])
        )
        #expect(try await source.sync(window: window, into: store, config: config).inserted == 1)
        #expect(try store.find(source: .calendar, externalId: "ek:evt-1")?.isMeeting == true)
    }
}
