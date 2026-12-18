import Testing
@testable import WorklensCore

@Suite("One Calendar row, whichever way it reads (B5)")
struct CalendarRowTests {
    func card(_ state: IntegrationState, detail: String = "Synced 3 min ago · 2 new events") -> IntegrationCard {
        IntegrationCard(source: .calendar, displayName: "Calendar", state: state, detail: detail)
    }

    @Test("this Mac's calendars: the line names them, and a leftover Google grant adds nothing")
    func thisMac() {
        for grant: CalendarRow.Grant in [.notConfigured, .disconnected, .connected(email: "you@example.com")] {
            let row = CalendarRow.make(card: card(.connected), macGranted: true, grant: grant, needsReconnect: false)
            #expect(row.detail == "This Mac's calendars · Synced 3 min ago · 2 new events")
            #expect(row.pill == .connected)
            #expect(row.action == .none)
            #expect(row.note == nil)
        }
        // The name above the line names neither way, so it never says Google over this Mac.
        #expect(CalendarRow.title == "Calendar")
    }

    @Test("nothing set up: Connect… opens the sheet")
    func nothingYet() {
        let row = CalendarRow.make(card: card(.notSetUp), macGranted: false, grant: .notConfigured, needsReconnect: false)
        #expect(row.pill == .notConnected)
        #expect(row.action == .setUp)
        #expect(row.detail == "What was scheduled, on your timeline")
    }

    @Test("a client saved but nobody signed in: Connect Google…")
    func clientOnly() {
        let row = CalendarRow.make(card: card(.notSetUp), macGranted: false, grant: .disconnected, needsReconnect: false)
        #expect(row.detail == "Google Cloud · not signed in")
        #expect(row.pill == .notConnected)
        #expect(row.action == .connectGoogle)
    }

    @Test("signed in: the address, a green pill, no button")
    func connected() {
        let row = CalendarRow.make(
            card: card(.connected), macGranted: false, grant: .connected(email: "you@example.com"), needsReconnect: false
        )
        #expect(row.detail == "Google Cloud · you@example.com")
        #expect(row.pill == .connected)
        #expect(row.action == .none)
        let unknown = CalendarRow.make(card: card(.connected), macGranted: false, grant: .connected(email: nil), needsReconnect: false)
        #expect(unknown.detail == "Google Cloud · Synced 3 min ago · 2 new events")
    }

    @Test("just signed in, before the first sync redraws the card: green, with the address")
    func justSignedIn() {
        let row = CalendarRow.make(
            card: card(.notSetUp, detail: "What was scheduled, on your timeline"), macGranted: false,
            grant: .connected(email: "you@example.com"), needsReconnect: false
        )
        #expect(row.detail == "Google Cloud · you@example.com")
        #expect(row.pill == .connected)
        #expect(row.action == .none)
        let unknown = CalendarRow.make(
            card: card(.notSetUp), macGranted: false, grant: .connected(email: nil), needsReconnect: false
        )
        #expect(unknown.detail == "Google Cloud · signed in")
    }

    @Test("signed in, but the last round failed for another reason: the card's words, under the path")
    func signedInButFailing() {
        let row = CalendarRow.make(
            card: card(.failed, detail: "Could not reach Google"), macGranted: false,
            grant: .connected(email: "you@example.com"), needsReconnect: false
        )
        #expect(row.detail == "Google Cloud · Could not reach Google")
        #expect(row.action == .none)
        if case .needs = row.pill {} else { Issue.record("expected a needs pill, got \(row.pill)") }
    }

    @Test("an expired sign-in: Sign in again and one Reconnect")
    func expired() {
        let row = CalendarRow.make(
            card: card(.refused, detail: SourceStatus.pausedLine), macGranted: false,
            grant: .connected(email: "you@example.com"), needsReconnect: true
        )
        #expect(row.detail == "Google Cloud · paused until you reconnect")
        #expect(row.pill == .needs("Sign in again"))
        #expect(row.action == .reconnect)
    }

    @Test("waiting on the browser keeps the line and hides the action")
    func waiting() {
        let row = CalendarRow.make(
            card: card(.refused, detail: SourceStatus.pausedLine), macGranted: false, grant: .connecting, needsReconnect: true
        )
        #expect(row.waiting)
        #expect(row.action == .none)
        #expect(row.detail == "Google Cloud · paused until you reconnect")
        #expect(row.pill == .needs("Sign in again"))
        let first = CalendarRow.make(card: card(.notSetUp), macGranted: false, grant: .connecting, needsReconnect: false)
        #expect(first.detail == "Google Cloud · not signed in")
        #expect(first.pill == .notConnected)
    }

    @Test("a failed or cancelled sign-in says so under the line, with Try again")
    func failed() {
        let row = CalendarRow.make(
            card: card(.notSetUp), macGranted: false,
            grant: .failed("You stopped connecting Google. Nothing was stored."), needsReconnect: false
        )
        #expect(row.note == "You stopped connecting Google. Nothing was stored.")
        #expect(row.action == .tryAgain)
        #expect(row.pill == .notConnected)
    }

    @Test("the waiting line is short enough to share with the sheet")
    func waitingCopy() {
        #expect(CalendarRow.waitingLine.split(separator: " ").count <= 20)
        #expect(CalendarRow.unverifiedHint.split(separator: " ").count <= 20)
    }
}
