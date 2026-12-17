import Foundation
import Testing
@testable import WorklensCore

@Suite("Welcome window: the plan already signed in is preselected (G3)")
struct SetupSummaryChoiceTests {
    func three(
        claude: SummaryConnection.State, codex: SummaryConnection.State = .notInstalled,
        gemini: SummaryConnection.State = .needsKey
    ) -> [SummaryConnection] {
        [
            SummaryConnection(provider: .claude, state: claude, listed: claude == .connected(plan: "max")),
            SummaryConnection(provider: .codex, state: codex, listed: false),
            SummaryConnection(provider: .gemini, state: gemini, listed: false),
        ]
    }

    @Test("the ring goes to what is connected, else what is signed in, else nowhere")
    func preselect() {
        #expect(SetupSummaryChoice.preselect(three(claude: .ready(plan: "max"))) == .claude)
        #expect(SetupSummaryChoice.preselect(three(claude: .signedOut, codex: .ready(plan: nil))) == .codex)
        #expect(SetupSummaryChoice.preselect(three(claude: .signedOut, gemini: .ready(plan: nil))) == .gemini)
        #expect(SetupSummaryChoice.preselect(three(claude: .ready(plan: nil), gemini: .connected(plan: nil))) == .gemini)
        #expect(SetupSummaryChoice.preselect(three(claude: .notInstalled)) == nil)
        #expect(SetupSummaryChoice.preselect(three(claude: .checking)) == nil)
    }

    @Test("one press connects a signed-in plan and moves on")
    func primaryConnects() {
        let claude = SummaryConnection(provider: .claude, state: .ready(plan: "max"), listed: false)
        let primary = SetupSummaryChoice.primary(selected: claude, anyConnected: false)
        #expect(primary.label == "Use my Claude plan")
        #expect(primary.enabled)
        #expect(primary.connects == .claude)
    }

    @Test("a plan already connected moves on without connecting again")
    func primaryConnected() {
        let codex = SummaryConnection(provider: .codex, state: .connected(plan: "plus"), listed: true)
        let primary = SetupSummaryChoice.primary(selected: codex, anyConnected: true)
        #expect(primary.label == "Use my ChatGPT plan")
        #expect(primary.enabled)
        #expect(primary.connects == nil)
    }

    @Test("a tile that cannot be used yet holds the button, unless something is connected")
    func primaryBlocked() {
        let gemini = SummaryConnection(provider: .gemini, state: .needsKey, listed: false)
        let held = SetupSummaryChoice.primary(selected: gemini, anyConnected: false)
        #expect(held.label == "Use Gemini")
        #expect(!held.enabled)
        let free = SetupSummaryChoice.primary(selected: gemini, anyConnected: true)
        #expect(free.label == SetupCopy.continueLabel)
        #expect(free.enabled)
        #expect(free.connects == nil)
        let none = SetupSummaryChoice.primary(selected: nil, anyConnected: false)
        #expect(none.label == SetupCopy.continueLabel)
        #expect(!none.enabled)
    }

    @Test("each pill says where its tile stands")
    func pills() {
        func pill(_ provider: SummaryProvider, _ state: SummaryConnection.State, listed: Bool = false) -> (String, StatusTone) {
            let p = SetupSummaryChoice.pill(SummaryConnection(provider: provider, state: state, listed: listed))
            return (p.text, p.tone)
        }
        #expect(pill(.claude, .ready(plan: "max")) == ("Signed in \u{00B7} Max plan", .ok))
        #expect(pill(.claude, .ready(plan: nil)) == ("Signed in", .ok))
        #expect(pill(.claude, .connected(plan: "max"), listed: true) == ("Connected \u{00B7} Max plan", .ok))
        #expect(pill(.claude, .signedOut) == ("Not signed in", .off))
        #expect(pill(.claude, .signedOut, listed: true) == ("Not signed in", .need))
        #expect(pill(.codex, .notInstalled) == ("Not installed", .off))
        #expect(pill(.codex, .notSubscription) == ("Signed in with an API key", .need))
        #expect(pill(.gemini, .needsKey) == ("No key", .off))
        #expect(pill(.gemini, .ready(plan: nil)) == ("Key saved", .off))
        #expect(pill(.gemini, .connected(plan: nil), listed: true) == ("Connected", .ok))
    }

    @Test("a Gemini key Google refused says so, and the footer will not use it")
    func refusedKey() {
        // A refused key is still saved, so the connection alone reads as connected.
        let gemini = SummaryConnection(provider: .gemini, state: .connected(plan: nil), listed: true)
        let pill = SetupSummaryChoice.pill(gemini, refused: true)
        #expect(pill.text == "Key refused")
        #expect(pill.tone == .need)
        // Only the Gemini tile takes the flag, and no key means nothing was refused.
        let claude = SummaryConnection(provider: .claude, state: .ready(plan: "max"), listed: false)
        #expect(SetupSummaryChoice.pill(claude, refused: true).text == "Signed in \u{00B7} Max plan")
        let empty = SummaryConnection(provider: .gemini, state: .needsKey, listed: false)
        #expect(SetupSummaryChoice.pill(empty, refused: true).text == "No key")

        let connections = [claude, gemini]
        let anyConnected = SetupSummaryChoice.anyConnected(connections, geminiRefused: true)
        #expect(!anyConnected)
        #expect(SetupSummaryChoice.anyConnected(connections, geminiRefused: false))
        let held = SetupSummaryChoice.primary(selected: gemini, anyConnected: anyConnected, geminiRefused: true)
        #expect(held.label == "Use Gemini")
        #expect(!held.enabled)
        // Another way already connected: the footer moves on without the refused key.
        let codex = SummaryConnection(provider: .codex, state: .connected(plan: nil), listed: true)
        let other = SetupSummaryChoice.anyConnected([codex, gemini], geminiRefused: true)
        let free = SetupSummaryChoice.primary(selected: gemini, anyConnected: other, geminiRefused: true)
        #expect(free.label == SetupCopy.continueLabel)
        #expect(free.enabled)
        #expect(free.connects == nil)
    }

    @Test("the heading line names the plan it found, or says to pick one")
    func summary() {
        #expect(SetupSummaryChoice.summary(three(claude: .ready(plan: "max")))
            == "Your Claude plan is signed in on this Mac.")
        #expect(SetupSummaryChoice.summary(three(claude: .signedOut, codex: .connected(plan: nil)))
            == "Your ChatGPT plan is signed in on this Mac.")
        #expect(SetupSummaryChoice.summary(three(claude: .notInstalled, gemini: .connected(plan: nil)))
            == "Pick one. You can add others later in Settings.")
    }

    @Test("the tiles' words keep the copy rules: no dashes, no emoji")
    func copy() {
        var lines = SummaryProvider.allCases.flatMap {
            [SetupSummaryChoice.priceLine($0), SetupSummaryChoice.useLabel($0), SetupSummaryChoice.aboutLabel($0)]
        }
        lines += [
            SetupSummaryChoice.connecting, SetupSummaryChoice.waitingInTerminal,
            SetupSummaryChoice.pasteGeminiKey,
        ]
        for line in lines {
            #expect(!line.contains("\u{2014}") && !line.contains(" - "), "\(line)")
            #expect(!line.unicodeScalars.contains { !$0.isASCII && $0.properties.isEmoji }, "\(line)")
        }
    }
}
