import Foundation
import Testing

@testable import WorklensCore

@Suite("Open at login during setup (H4)")
struct OpenAtLoginSetupTests {
    @Test("a first run starts the switch on; a welcome window opened again starts from macOS")
    func startingPosition() {
        #expect(OpenAtLoginSetup.startsOn(onboardedBefore: false, current: .off))
        #expect(OpenAtLoginSetup.startsOn(onboardedBefore: false, current: .requiresApproval))
        // Switched off in Settings → General, then "Show welcome again": Done must not undo it.
        #expect(!OpenAtLoginSetup.startsOn(onboardedBefore: true, current: .off))
        #expect(OpenAtLoginSetup.startsOn(onboardedBefore: true, current: .enabled))
        #expect(OpenAtLoginSetup.startsOn(onboardedBefore: true, current: .requiresApproval))
    }

    @Test("Done registers a login item that is not there yet, and only then")
    func registers() {
        #expect(OpenAtLoginSetup.change(wantsOn: true, current: .off) == .register)
        #expect(OpenAtLoginSetup.change(wantsOn: true, current: .enabled) == OpenAtLoginSetup.Change.none)
        // Already waiting for approval: registering again would only repeat macOS's notice.
        #expect(OpenAtLoginSetup.change(wantsOn: true, current: .requiresApproval) == OpenAtLoginSetup.Change.none)
    }

    @Test("the switch turned off removes a login item that is there, and touches nothing else")
    func unregisters() {
        #expect(OpenAtLoginSetup.change(wantsOn: false, current: .enabled) == .unregister)
        #expect(OpenAtLoginSetup.change(wantsOn: false, current: .requiresApproval) == .unregister)
        #expect(OpenAtLoginSetup.change(wantsOn: false, current: .off) == OpenAtLoginSetup.Change.none)
    }

    @Test("with no bundle to register there is no switch and nothing to do")
    func unavailable() {
        #expect(!OpenAtLoginSetup.showsSwitch(.unavailable))
        #expect(OpenAtLoginSetup.showsSwitch(.off))
        #expect(OpenAtLoginSetup.change(wantsOn: true, current: .unavailable) == OpenAtLoginSetup.Change.none)
        #expect(OpenAtLoginSetup.change(wantsOn: false, current: .unavailable) == OpenAtLoginSetup.Change.none)
    }

    @Test("the Login Items sheet comes only when it was asked for and macOS holds it off")
    func approvalSheet() {
        #expect(OpenAtLoginSetup.asksForApproval(wantsOn: true, after: .requiresApproval))
        #expect(!OpenAtLoginSetup.asksForApproval(wantsOn: true, after: .enabled))
        #expect(!OpenAtLoginSetup.asksForApproval(wantsOn: true, after: .unavailable))
        #expect(!OpenAtLoginSetup.asksForApproval(wantsOn: false, after: .requiresApproval))
    }

    @Test("the words are second person, short, and free of dashes")
    func words() {
        let all = [
            OpenAtLoginSetup.switchTitle, OpenAtLoginSetup.switchBody, OpenAtLoginSetup.approvalTitle,
            OpenAtLoginSetup.approvalBody, OpenAtLoginSetup.approvalLater, OpenAtLoginSetup.approvalOpen,
        ]
        for line in all {
            #expect(!line.contains("\u{2014}") && !line.contains("\u{2013}"), "\(line)")
        }
        #expect(OpenAtLoginSetup.switchBody.contains("your day"))
        #expect(OpenAtLoginSetup.approvalOpen.hasSuffix("\u{2026}"))
    }
}
