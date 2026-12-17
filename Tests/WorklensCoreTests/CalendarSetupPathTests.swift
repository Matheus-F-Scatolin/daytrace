import Testing
@testable import WorklensCore

@Suite("The Calendar sheet shows only the path that applies (B2)")
struct CalendarSetupPathTests {
    @Test("this Mac's calendars granted: the short card, whatever Google holds or you picked")
    func granted() {
        for choice: CalendarSetupPath.Choice? in [nil, .thisMac, .googleCloud] {
            #expect(CalendarSetupPath.make(mac: .granted, clientSaved: true, hasGrant: false, choice: choice)
                == .granted(staleGrant: false))
            #expect(CalendarSetupPath.make(mac: .granted, clientSaved: true, hasGrant: true, choice: choice)
                == .granted(staleGrant: true))
        }
    }

    @Test("nothing asked and nothing saved: the one button that asks macOS")
    func notAsked() {
        #expect(CalendarSetupPath.make(mac: .notDetermined, clientSaved: false, hasGrant: false, choice: nil)
            == .askMac(denied: false))
    }

    @Test("turned off in System Settings, or add-only: the same page, saying so")
    func denied() {
        for mac: MacCalendarAccess.State in [.denied, .writeOnly] {
            #expect(CalendarSetupPath.make(mac: mac, clientSaved: false, hasGrant: false, choice: nil)
                == .askMac(denied: true))
        }
    }

    @Test("a client already saved: back to the Google Cloud stepper, unless you picked this Mac")
    func partway() {
        #expect(CalendarSetupPath.make(mac: .notDetermined, clientSaved: true, hasGrant: false, choice: nil)
            == .googleCloud(macRestricted: false))
        #expect(CalendarSetupPath.make(mac: .denied, clientSaved: false, hasGrant: true, choice: nil)
            == .googleCloud(macRestricted: false))
        #expect(CalendarSetupPath.make(mac: .notDetermined, clientSaved: true, hasGrant: false, choice: .thisMac)
            == .askMac(denied: false))
        #expect(CalendarSetupPath.make(mac: .notDetermined, clientSaved: false, hasGrant: false, choice: .googleCloud)
            == .googleCloud(macRestricted: false))
    }

    @Test("a Mac that forbids reading calendars has only Google Cloud")
    func restricted() {
        #expect(CalendarSetupPath.make(mac: .restricted, clientSaved: false, hasGrant: false, choice: .thisMac)
            == .googleCloud(macRestricted: true))
    }

    @Test("the stepper: nothing done yet opens step one")
    func stepsFresh() {
        let steps = CalendarCloudSteps.make(started: false, clientSaved: false, editingClient: false, signedIn: false)
        #expect(steps.all == [.current, .todo, .todo])
        #expect(steps.takesClient)
        #expect(!steps.railFilled(below: 0))
    }

    @Test("copying the prompt or typing finishes step one and moves to pasting")
    func stepsStarted() {
        let steps = CalendarCloudSteps.make(started: true, clientSaved: false, editingClient: false, signedIn: false)
        #expect(steps.all == [.done, .current, .todo])
        #expect(steps.railFilled(below: 0))
        #expect(!steps.railFilled(below: 1))
    }

    @Test("a saved client folds step two and opens Connect")
    func stepsSaved() {
        let steps = CalendarCloudSteps.make(started: false, clientSaved: true, editingClient: false, signedIn: false)
        #expect(steps.all == [.done, .done, .current])
        #expect(!steps.takesClient)
        #expect(!CalendarSetupPath.googleCloud(macRestricted: false).endsWithDone(steps: steps))
    }

    @Test("Change reopens the fields and puts Connect back to waiting")
    func stepsEditing() {
        let steps = CalendarCloudSteps.make(started: false, clientSaved: true, editingClient: true, signedIn: true)
        #expect(steps.all == [.done, .current, .todo])
        #expect(steps.takesClient)
    }

    @Test("signed in: every step done, and the footer says Done")
    func stepsDone() {
        let steps = CalendarCloudSteps.make(started: true, clientSaved: true, editingClient: false, signedIn: true)
        #expect(steps.all == [.done, .done, .done])
        #expect(CalendarSetupPath.googleCloud(macRestricted: false).endsWithDone(steps: steps))
        #expect(CalendarSetupPath.granted(staleGrant: true).endsWithDone(steps: nil))
        #expect(!CalendarSetupPath.askMac(denied: false).endsWithDone(steps: nil))
    }
}
