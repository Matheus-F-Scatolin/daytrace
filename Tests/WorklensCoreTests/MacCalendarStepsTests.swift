import Testing

@testable import WorklensCore

@Suite("The two steps of reading this Mac's calendars")
struct MacCalendarStepsTests {
    private let iCloud = MacCalendarAccount(id: "1", title: "iCloud", calendars: 3, isGoogle: false)
    private let google = MacCalendarAccount(id: "2", title: "Google", calendars: 1, isGoogle: true)

    @Test("allowing comes first, whatever was found")
    func notAllowed() {
        for state in [MacCalendarAccess.State.notDetermined, .denied] {
            let steps = MacCalendarSteps.make(mac: state, accounts: [google])
            #expect(steps.allow == .current)
            #expect(steps.google == .todo)
        }
    }

    /// The false success this replaced: allowed, green, and no Google account on the Mac.
    @Test("allowed without a Google account leaves the second step open")
    func noGoogle() {
        for accounts in [[], [iCloud]] {
            let steps = MacCalendarSteps.make(mac: .granted, accounts: accounts)
            #expect(steps.allow == .done)
            #expect(steps.google == .current)
        }
        #expect(MacCalendarSteps.make(mac: .granted, accounts: [iCloud, google]).google == .done)
    }

    @Test("a Google account is known by its name or by an address on it")
    func looksLikeGoogle() {
        func google(_ title: String, _ calendars: [String] = [], calDAV: Bool = true) -> Bool {
            MacCalendarAccount.looksLikeGoogle(title: title, calendarTitles: calendars, isCalDAV: calDAV)
        }
        #expect(google("Google"))
        #expect(google("you@gmail.com"))
        #expect(google("Work", ["you@example.com", "Team"]))
        #expect(!google("iCloud", ["you@example.com"]))
        #expect(!google("Fastmail", ["Personal"]))
        #expect(!google("Work", ["Lunch @ noon", "@home", "you@home"]))
        #expect(!google("Google", calDAV: false))
    }

    @Test("the count reads as a sentence would")
    func count() {
        #expect(google.countLine == "1 calendar")
        #expect(iCloud.countLine == "3 calendars")
    }
}
