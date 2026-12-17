import Foundation
import Testing

@testable import WorklensCore

/// The Ready page's "Tell me when my first summary arrives" switch (G8).
///
/// A fresh install never asked macOS for Notifications, so "Your day has started." reached
/// nobody who had closed the window. The switch is the one deliberate way to ask during the
/// welcome; the banner still goes through `NotificationConsent`.
@Suite("First-summary notification offer (G8)")
struct FirstSummaryNoticeTests {
    private func decide(
        _ system: NotificationConsent.SystemState,
        choice: FirstSummaryNotice.Choice?,
        alreadyAsked: Bool = false,
        welcomeOnScreen: Bool = false
    ) -> NotificationConsent.Answer {
        NotificationConsent.decide(
            moment: .firstSummary, system: system,
            alreadyAsked: alreadyAsked, welcomeOnScreen: welcomeOnScreen,
            firstSummaryChoice: choice
        )
    }

    @Test("opted in and allowed posts the banner")
    func optedInAndAllowedPosts() {
        #expect(decide(.allowed, choice: .on) == .post)
        #expect(decide(.allowed, choice: .on, alreadyAsked: true) == .post)
    }

    @Test("opted in but not allowed stays quiet, and never asks a second time")
    func optedInButNotAllowedStaysQuiet() {
        #expect(decide(.denied, choice: .on) == .quiet)
        // The Ready page raised the dialog and it was closed unanswered: that was the question.
        #expect(decide(.notAsked, choice: .on) == .quiet)
        #expect(decide(.notAsked, choice: .on, alreadyAsked: true) == .quiet)
    }

    @Test("turned off keeps the banner quiet even where macOS allows it")
    func turnedOffStaysQuiet() {
        for system in NotificationConsent.SystemState.allCases {
            #expect(decide(system, choice: .off) == .quiet)
        }
    }

    /// Without the switch, the banner is what it was before G8: posted where allowed, quiet
    /// otherwise, and never a dialog of its own.
    @Test("an untouched switch changes nothing")
    func untouchedIsTheOldBehaviour() {
        #expect(decide(.allowed, choice: nil) == .post)
        #expect(decide(.denied, choice: nil) == .quiet)
        #expect(decide(.notAsked, choice: nil) == .quiet)
        #expect(!NotificationMoment.firstSummary.earnsTheDialog)
    }

    @Test("the choice is read for the first-summary banner only")
    func otherMomentsIgnoreTheChoice() {
        #expect(NotificationConsent.decide(
            moment: .other, system: .allowed, alreadyAsked: false, welcomeOnScreen: false,
            firstSummaryChoice: .off) == .post)
        #expect(NotificationConsent.decide(
            moment: .screenRecordingOutage, system: .notAsked, alreadyAsked: false,
            welcomeOnScreen: false, firstSummaryChoice: .off) == .ask)
    }

    @Test("already allowed shows on without asking; turned off shows off")
    func rowWhenAllowed() {
        #expect(FirstSummaryNotice.row(choice: nil, system: .allowed) == .on)
        #expect(FirstSummaryNotice.row(choice: .on, system: .allowed) == .on)
        #expect(FirstSummaryNotice.row(choice: .off, system: .allowed) == .off)
        #expect(FirstSummaryNotice.turnOn(system: .allowed) == .on)
    }

    @Test("turning it on asks macOS only when macOS has never been asked")
    func turnOnAsksOnce() {
        #expect(FirstSummaryNotice.turnOn(system: .notAsked) == .ask)
        #expect(FirstSummaryNotice.turnOn(system: .denied) == .blocked)
    }

    @Test("denied sends the switch back off with a way to System Settings")
    func rowWhenDenied() {
        #expect(FirstSummaryNotice.row(choice: .on, system: .denied) == .blocked)
        // Previously denied and never touched here: a plain off switch, no warning.
        #expect(FirstSummaryNotice.row(choice: nil, system: .denied) == .off)
        #expect(FirstSummaryNotice.row(choice: .off, system: .denied) == .off)
        // Asked and closed unanswered: off, never a promise that cannot be kept.
        #expect(FirstSummaryNotice.row(choice: .on, system: .notAsked) == .off)
        #expect(FirstSummaryNotice.row(choice: nil, system: .notAsked) == .off)
    }

    @Test("the row only shows in an app bundle, before the first summary")
    func showsRow() {
        #expect(FirstSummaryNotice.showsRow(notificationsAvailable: true, handedOff: false))
        #expect(!FirstSummaryNotice.showsRow(notificationsAvailable: false, handedOff: false))
        #expect(!FirstSummaryNotice.showsRow(notificationsAvailable: true, handedOff: true))
    }

    @Test("the words are second person, short, and have no ellipsis")
    func copy() {
        let lines = [FirstSummaryNotice.title, FirstSummaryNotice.offLineAnswered]
            + FirstSummaryNotice.Row.allCases.map { FirstSummaryNotice.line(for: $0, system: .notAsked) }
        for line in lines {
            #expect(!line.contains("\u{2026}"))
            #expect(line.split(separator: " ").count <= 20)
            #expect(!line.contains("the user"))
        }
        #expect(FirstSummaryNotice.line(for: .blocked, system: .denied).contains("System Settings"))
        #expect(Set(lines).count == lines.count)
    }

    /// Only where turning the switch on raises the dialog does the off line promise it.
    @Test("the off line says macOS asks first only when it will")
    func offLineFollowsWhatMacOSWasTold() {
        #expect(FirstSummaryNotice.line(for: .off, system: .notAsked) == FirstSummaryNotice.offLine)
        #expect(FirstSummaryNotice.line(for: .off, system: .allowed) == FirstSummaryNotice.offLineAnswered)
        #expect(FirstSummaryNotice.line(for: .off, system: .denied) == FirstSummaryNotice.offLineAnswered)
        #expect(!FirstSummaryNotice.offLineAnswered.contains("macOS"))
    }

    /// A summary that lands while the Ready page's dialog is still up is not decided under it:
    /// `.notAsked` there would spend the one banner on silence.
    @Test("a first summary waits for the dialog the switch raised")
    func bannerWaitsForTheAnswer() {
        #expect(FirstSummaryNotice.holdsBanner(askInFlight: true))
        #expect(!FirstSummaryNotice.holdsBanner(askInFlight: false))
        // Under the dialog the banner would have been spent quiet; after an Allow it posts.
        #expect(decide(.notAsked, choice: .on, alreadyAsked: true) == .quiet)
        #expect(decide(.allowed, choice: .on, alreadyAsked: true) == .post)
    }
}
