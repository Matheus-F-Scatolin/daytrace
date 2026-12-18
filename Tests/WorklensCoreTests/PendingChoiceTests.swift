import Testing
@testable import WorklensCore

@Suite("A Settings choice shows the pick before the reload lands")
struct PendingChoiceTests {
    @Test("a pick is shown at once and held until the saved value agrees")
    func shownAtOnce() {
        var choice = PendingChoice<String>()
        #expect(choice.shown(saved: "both") == "both")
        #expect(pick(&choice, "screenshot", saved: "both"))
        #expect(choice.shown(saved: "both") == "screenshot")
        choice.settle(saved: "screenshot")
        #expect(choice.pending == nil)
        #expect(choice.shown(saved: "screenshot") == "screenshot")
    }

    @Test("picking what is already shown sends nothing")
    func samePick() {
        var choice = PendingChoice<String>()
        #expect(!pick(&choice, "both", saved: "both"))
        #expect(pick(&choice, "screenshot", saved: "both"))
        #expect(!pick(&choice, "screenshot", saved: "both"))
    }

    @Test("a refused pick puts the saved value back")
    func refused() {
        var choice = PendingChoice<String>()
        #expect(pick(&choice, "screenshot", saved: "both"))
        choice.refused()
        #expect(choice.shown(saved: "both") == "both")
    }

    @Test("a refused second pick goes back to the first, still in flight")
    func refusedSecond() {
        var choice = PendingChoice<String>()
        #expect(pick(&choice, "screenshot", saved: "both"))
        #expect(pick(&choice, "accessibility", saved: "both"))
        choice.refused()
        #expect(choice.shown(saved: "both") == "screenshot")
    }

    @Test("an earlier pick's reload landing does not pull the fill back from the latest")
    func chainedReloads() {
        var choice = PendingChoice<String>()
        #expect(pick(&choice, "screenshot", saved: "both"))
        #expect(pick(&choice, "accessibility", saved: "both"))
        choice.settle(saved: "screenshot")
        #expect(choice.shown(saved: "screenshot") == "accessibility")
        choice.settle(saved: "accessibility")
        #expect(choice.pending == nil)
    }

    @Test("going back to the saved value mid-flight is sent, and held past the first reload")
    func backToSaved() {
        var choice = PendingChoice<String>()
        #expect(pick(&choice, "screenshot", saved: "both"))
        #expect(pick(&choice, "both", saved: "both"))
        #expect(choice.shown(saved: "both") == "both")
        choice.settle(saved: "screenshot")
        #expect(choice.shown(saved: "screenshot") == "both")
        choice.settle(saved: "both")
        #expect(choice.pending == nil)
    }

    /// `#expect` cannot wrap a mutating call, so the pick goes through here.
    private func pick(_ choice: inout PendingChoice<String>, _ value: String, saved: String) -> Bool {
        choice.pick(value, saved: saved)
    }
}
