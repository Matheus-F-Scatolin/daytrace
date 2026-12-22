import Foundation
import Testing
@testable import WorklensCore

@Suite("Coming back from Terminal, and presses that wait for a quit (UX 40, 41, 43)")
struct SignInHandoffTests {
    @Test("a sign-in connects by itself only where its command was copied")
    func connectsByItself() {
        let ready = SummaryConnection.State.ready(plan: "max")
        #expect(SignInHandoff.connectsByItself(copied: true, from: .signedOut, to: ready))
        #expect(SignInHandoff.connectsByItself(copied: true, from: .notSubscription, to: ready))
        #expect(!SignInHandoff.connectsByItself(copied: false, from: .signedOut, to: ready))
        // The first status check answering, or a plan you just disconnected, is not a sign-in.
        #expect(!SignInHandoff.connectsByItself(copied: true, from: .checking, to: ready))
        #expect(!SignInHandoff.connectsByItself(copied: true, from: .connected(plan: nil), to: ready))
        #expect(!SignInHandoff.connectsByItself(copied: true, from: .signedOut, to: .notSubscription))
    }

    @Test("Connect pressed too early says what is left to do")
    func refusal() {
        #expect(SignInHandoff.refusal(.signedOut) == "Not signed in yet. Finish in Terminal, then come back.")
        #expect(SignInHandoff.refusal(.ready(plan: nil)) == SummaryConnection.refusedLine)
    }

    @Test("Claude Desktop's row says what it waits for, and nothing is written while it runs")
    func quitWish() {
        #expect(QuitWish.connect.line("Claude Desktop") == "Connects as soon as you quit Claude Desktop")
        #expect(QuitWish.disconnect.line("Claude Desktop") == "Disconnects as soon as you quit Claude Desktop")
        #expect(!QuitWish.mayWrite(clientRunning: true))
        #expect(QuitWish.mayWrite(clientRunning: false))
    }

    @Test("a failed Disconnect says what is still saved")
    func failedDisconnect() {
        #expect(IntegrationRemoval.failedLine(.granola) == "Couldn't disconnect. Your key is still saved.")
        #expect(IntegrationRemoval.failedLine(.calendar) == "Couldn't disconnect. Your sign-in is still saved.")
    }
}
