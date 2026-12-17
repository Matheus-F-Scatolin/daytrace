import Foundation
import Testing

@testable import WorklensCore

/// F1: the Access card holds only the steps still open, and goes once nothing needs you.
@Suite("Access card plan (F1)")
struct AccessPlanTests {
    private func facts(
        sr: Bool = false, ax: Bool = false, axSkip: Bool = false,
        browsers: AccessBrowsers = .needsAnswer, brSkip: Bool = false, nt: Bool = false
    ) -> AccessFacts {
        AccessFacts(
            screenRecordingAllowed: sr, accessibilityAllowed: ax, accessibilitySkipped: axSkip,
            browsers: browsers, browsersSkipped: brSkip, notificationsAllowed: nt
        )
    }

    private func browser(_ status: AutomationPermission.Status) -> AutomationPermission.BrowserStatus {
        AutomationPermission.BrowserStatus(bundleID: "id.\(status)", name: "\(status)", status: status)
    }

    @Test("browsers: any not asked or refused wants an answer; none to ask is settled")
    func browsers() {
        #expect(AccessBrowsers([]) == .nothingToAsk)
        #expect(AccessBrowsers([browser(.notRunning)]) == .nothingToAsk)
        #expect(AccessBrowsers([browser(.allowed), browser(.notRunning)]) == .allowed)
        #expect(AccessBrowsers([browser(.allowed), browser(.notAsked)]) == .needsAnswer)
        #expect(AccessBrowsers([browser(.denied)]) == .needsAnswer)
    }

    @Test("nothing granted: the card is up with every row, three of them needing you")
    func nothingGranted() {
        let layout = AccessPlan.layout(facts())
        #expect(layout.card == [.screenRecording, .accessibility, .browsers, .notifications])
        #expect(layout.foot.isEmpty)
        #expect(layout.needCount == 3)
        #expect(AccessPlan.headline(needCount: 3) == "3 things need you")
        #expect(AccessPlan.headline(needCount: 1) == "1 thing needs you")
    }

    @Test("an allowed step is not on the card")
    func allowedLeaves() {
        let layout = AccessPlan.layout(facts(sr: true))
        #expect(layout.card == [.accessibility, .browsers, .notifications])
        #expect(layout.needCount == 2)
    }

    @Test("a step that was just allowed stays for its beat, then goes")
    func leavingStays() {
        let old = facts(sr: false, ax: true, browsers: .allowed, nt: true)
        let new = facts(sr: true, ax: true, browsers: .allowed, nt: true)
        #expect(AccessPlan.justSettled(from: old, to: new) == [.screenRecording])
        let held = AccessPlan.layout(new, leaving: [.screenRecording], holdingCard: true)
        #expect(held.card == [.screenRecording])
        #expect(held.needCount == 0)
        #expect(AccessPlan.headline(needCount: 0) == "All set")
        let after = AccessPlan.layout(new)
        #expect(after.card == nil)
        #expect(after.foot.isEmpty)
    }

    @Test("browsers going quiet because the one asked quit is not a yes: no Allowed beat")
    func browsersQuietIsNotAllowed() {
        let old = facts(sr: true, ax: true, browsers: .needsAnswer, nt: true)
        let quiet = facts(sr: true, ax: true, browsers: .nothingToAsk, nt: true)
        let yes = facts(sr: true, ax: true, browsers: .allowed, nt: true)
        #expect(AccessPlan.justSettled(from: old, to: quiet).isEmpty)
        #expect(AccessPlan.justSettled(from: old, to: yes) == [.browsers])
    }

    @Test("everything allowed: no card and nothing at the foot")
    func allAllowed() {
        let layout = AccessPlan.layout(facts(sr: true, ax: true, browsers: .allowed, nt: true))
        #expect(layout.card == nil)
        #expect(layout.foot.isEmpty)
        #expect(AccessPlan.layout(facts(sr: true, ax: true, browsers: .nothingToAsk, nt: true)).foot.isEmpty)
    }

    @Test("once nothing needs you, optional rows still off move to the foot of the page")
    func optionalAtTheFoot() {
        let layout = AccessPlan.layout(facts(sr: true, ax: false, axSkip: true, browsers: .allowed, nt: false))
        #expect(layout.card == nil)
        #expect(layout.foot == [.accessibility, .notifications])
    }

    @Test("Notifications never need you; Not now takes an optional row off the count")
    func needs() {
        #expect(AccessPlan.needsYou(facts()) == [.screenRecording, .accessibility, .browsers])
        #expect(AccessPlan.needsYou(facts(axSkip: true, brSkip: true)) == [.screenRecording])
        #expect(AccessPlan.needsYou(facts(sr: true, ax: true, browsers: .allowed)).isEmpty)
    }

    @Test("Screen Recording's one button: Allow, then Relaunch, or the pane without a bundle")
    func screenRecordingStep() {
        #expect(AccessPlan.screenRecordingStep(askedThisRun: false, canRelaunch: true) == .allow)
        #expect(AccessPlan.screenRecordingStep(askedThisRun: false, canRelaunch: false) == .allow)
        #expect(AccessPlan.screenRecordingStep(askedThisRun: true, canRelaunch: true) == .relaunch)
        #expect(AccessPlan.screenRecordingStep(askedThisRun: true, canRelaunch: false) == .openSystemSettings)
    }

    @Test("Not now on an optional row while it reminds you, Remind me after; none once settled")
    func reminderLink() {
        #expect(AccessPlan.reminderLink(.accessibility, facts()) == .notNow)
        #expect(AccessPlan.reminderLink(.accessibility, facts(axSkip: true)) == .remindMe)
        #expect(AccessPlan.reminderLink(.accessibility, facts(ax: true)) == nil)
        #expect(AccessPlan.reminderLink(.browsers, facts(brSkip: true)) == .remindMe)
        #expect(AccessPlan.reminderLink(.browsers, facts(browsers: .allowed)) == nil)
        #expect(AccessPlan.reminderLink(.screenRecording, facts()) == nil)
        #expect(AccessPlan.reminderLink(.notifications, facts()) == nil)
    }
}
