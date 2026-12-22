import Foundation
import Testing

@testable import WorklensCore

/// G2: the Screen Recording page as one button that walks you through.
@Suite("Screen Recording in one button (G2)")
struct ScreenRecordingFlowTests {
    private func fresh(canRelaunch: Bool = true) -> ScreenRecordingFlow {
        ScreenRecordingFlow(granted: false, canRelaunch: canRelaunch)
    }

    @Test("a page that already has the grant opens on the banner")
    func startsGranted() {
        let flow = ScreenRecordingFlow(granted: true, canRelaunch: true)
        #expect(flow.phase == .granted)
        #expect(flow.buttonTitle == nil)
        #expect(flow.hint == "Daytrace can see the window you are in.")
        #expect(ScreenRecordingFlow.grantedTitle == "Screen Recording is on.")
    }

    /// The process mostly cannot see a new grant, so coming back from System Settings is what
    /// moves the button on, to a countdown towards the relaunch that picks it up.
    @Test("allow, wait, come back, count down, relaunch")
    func happyPath() {
        var flow = fresh()
        #expect(flow.phase == .idle)
        #expect(flow.buttonTitle == "Allow Screen Recording")
        #expect(flow.buttonEnabled && !flow.buttonRelaunches)

        flow.allow()
        #expect(flow.phase == .waiting)
        #expect(flow.buttonTitle == "Waiting for you in System Settings\u{2026}")
        #expect(!flow.buttonEnabled)
        #expect(flow.hint == "Turn Daytrace on in the list, then come back here.")

        flow.cameBack(granted: false)
        #expect(flow.phase == .countdown(3))
        #expect(flow.buttonTitle == "Relaunching in 3\u{2026}")
        #expect(flow.buttonEnabled && flow.buttonRelaunches)
        #expect(flow.offersNotYet)
        #expect(flow.hint == "Daytrace comes back on this page.")

        let relaunches1 = flow.tick()
        #expect(!relaunches1)
        #expect(flow.phase == .countdown(2))
        let relaunches2 = flow.tick()
        #expect(!relaunches2)
        #expect(flow.phase == .countdown(1))
        let relaunches3 = flow.tick()
        #expect(relaunches3, "the third second relaunches")
        #expect(flow.phase == .countdown(1), "the button does not change under you")
    }

    @Test("coming back with a grant this process can see skips the relaunch")
    func grantSeenOnReturn() {
        var flow = fresh()
        flow.allow()
        flow.cameBack(granted: true)
        #expect(flow.phase == .granted)
    }

    @Test("a grant seen at any point finishes the flow; one taken away starts it over")
    func permissionChanges() {
        for steps in 0...2 {
            var flow = fresh()
            if steps >= 1 { flow.allow() }
            if steps >= 2 { flow.cameBack(granted: false) }
            flow.permissionChanged(granted: true)
            #expect(flow.phase == .granted)
        }
        var flow = ScreenRecordingFlow(granted: true, canRelaunch: true)
        flow.permissionChanged(granted: false)
        #expect(flow.phase == .idle)
        // A denial while waiting is not news: the process could not see the grant anyway.
        var waiting = fresh()
        waiting.allow()
        waiting.permissionChanged(granted: false)
        #expect(waiting.phase == .waiting)
    }

    @Test("I haven't turned it on yet goes back to waiting, and coming back counts down again")
    func notYet() {
        var flow = fresh()
        flow.allow()
        flow.cameBack(granted: false)
        flow.notYet()
        #expect(flow.phase == .waiting)
        #expect(!flow.offersNotYet && !flow.buttonRelaunches)
        let relaunches = flow.tick()
        #expect(!relaunches, "waiting never relaunches")
        flow.cameBack(granted: false)
        #expect(flow.phase == .countdown(ScreenRecordingFlow.countdownSeconds))
        var idle = fresh()
        idle.notYet()
        #expect(idle.phase == .idle)
    }

    @Test("a relaunch that did not happen holds on Relaunch to finish")
    func held() {
        var flow = fresh()
        flow.allow()
        flow.cameBack(granted: false)
        flow.relaunchDidNotHappen()
        #expect(flow.phase == .paused)
        #expect(flow.buttonTitle == "Relaunch to finish")
        #expect(flow.buttonEnabled && flow.buttonRelaunches)
        #expect(!flow.offersNotYet)
        let relaunches4 = flow.tick()
        #expect(!relaunches4, "a paused flow never relaunches on its own")
    }

    /// The page asks for `relaunchDidNotHappen()` when the relaunch it fired did not take this process away.
    @Test("a countdown that ran out without a relaunch lands on Relaunch to finish")
    func relaunchDidNotHappen() {
        var flow = fresh()
        flow.allow()
        flow.cameBack(granted: false)
        while !flow.tick() {}
        #expect(flow.phase == .countdown(1))
        flow.relaunchDidNotHappen()
        #expect(flow.phase == .paused)
        #expect(flow.buttonEnabled && flow.buttonRelaunches)
    }

    /// `swift run Worklens` has no bundle to reopen.
    @Test("a copy that cannot relaunch itself says to quit and reopen instead of counting down")
    func cannotRelaunch() {
        var flow = fresh(canRelaunch: false)
        flow.allow()
        flow.cameBack(granted: false)
        #expect(flow.phase == .paused)
        #expect(!flow.buttonEnabled && !flow.buttonRelaunches)
        #expect(flow.hint == "Quit Daytrace and open it again to finish.")
    }

    @Test("becoming active only moves a flow that sent you to System Settings")
    func activationOutsideTheFlow() {
        var idle = fresh()
        idle.cameBack(granted: false)
        #expect(idle.phase == .idle)

        var counting = fresh()
        counting.allow()
        counting.cameBack(granted: false)
        let relaunches5 = counting.tick()
        #expect(!relaunches5)
        counting.cameBack(granted: false)
        #expect(counting.phase == .countdown(2), "a second activation does not restart the count")
    }

    @Test("Trouble's Open System Settings waits for you again, from any phase but granted")
    func openedSettings() {
        var paused = fresh()
        paused.allow()
        paused.cameBack(granted: false)
        paused.relaunchDidNotHappen()
        paused.openedSettings()
        #expect(paused.phase == .waiting)

        var granted = ScreenRecordingFlow(granted: true, canRelaunch: true)
        granted.openedSettings()
        #expect(granted.phase == .granted)

        var again = fresh()
        again.allow()
        again.allow()
        #expect(again.phase == .waiting, "a second Allow while waiting changes nothing")
    }

    /// `docs/copy.md`: second person, no em or en dashes, no emoji, no score words.
    @Test("every line follows the copy rules")
    func copy() {
        var flow = fresh()
        var lines = [ScreenRecordingFlow.whatItSees, ScreenRecordingFlow.trouble, ScreenRecordingFlow.grantedTitle]
        func capture() {
            lines.append(flow.hint)
            if let title = flow.buttonTitle { lines.append(title) }
        }
        capture()
        flow.allow(); capture()
        flow.cameBack(granted: false); capture()
        flow.relaunchDidNotHappen(); capture()
        flow.permissionChanged(granted: true); capture()
        var stuck = fresh(canRelaunch: false)
        stuck.allow()
        stuck.cameBack(granted: false)
        lines.append(stuck.hint)
        for line in lines {
            #expect(!line.isEmpty)
            #expect(!line.contains("\u{2014}") && !line.contains("\u{2013}"), "\(line)")
            #expect(line.unicodeScalars.allSatisfy { $0.isASCII || !$0.properties.isEmoji })
            for word in ["score", "better", "worse", "the user"] {
                #expect(!line.lowercased().contains(word), "\"\(line)\" says \(word)")
            }
        }
    }
}
