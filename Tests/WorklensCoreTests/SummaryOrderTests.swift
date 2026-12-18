import Foundation
import Testing
@testable import WorklensCore

@Suite("Settings → Connections: the summary order, its lines and the order held while it saves")
struct SummaryOrderTests {
    func config(_ providers: [SummaryProvider] = [], key: String? = nil) -> Config {
        var config = Config.defaults()
        config.summaryProviders = providers
        config.geminiAPIKey = key
        return config
    }

    /// `#expect` cannot call a mutating method on a local.
    func pick(_ draft: inout SummaryOrderDraft, _ order: [SummaryProvider], saved: [SummaryProvider]) -> Bool {
        draft.pick(order, saved: saved)
    }

    // MARK: Rows

    @Test("the list draws what is listed, Gemini only with a key")
    func rows() {
        #expect(SummaryOrder.rows(config()) == [])
        #expect(SummaryOrder.rows(config(key: "AIzaKey")) == [.gemini])
        #expect(SummaryOrder.rows(config([.codex, .claude])) == [.codex, .claude])
        #expect(SummaryOrder.rows(config([.gemini, .claude])) == [.claude])
        #expect(SummaryOrder.rows(config([.gemini, .claude], key: "AIzaKey")) == [.gemini, .claude])
    }

    @Test("the panel offers what is not in the order, in the default order")
    func unconnected() {
        #expect(SummaryOrder.unconnected([]) == [.claude, .codex, .gemini])
        #expect(SummaryOrder.unconnected([.gemini, .claude]) == [.codex])
        #expect(SummaryOrder.unconnected([.claude, .codex, .gemini]) == [])
    }

    @Test("connecting from the panel joins the end, even a list in the default order")
    func joining() {
        #expect(SummaryOrder.joining(.claude, config: config([.codex])) == [.codex, .claude])
        #expect(SummaryOrder.joining(.claude, config: config(key: "AIzaKey")) == [.gemini, .claude])
        #expect(SummaryOrder.joining(.codex, config: config()) == [.codex])
        #expect(SummaryOrder.joining(.claude, config: config([.claude, .codex])) == [.claude, .codex])
    }

    @Test("a saved reorder keeps a listed Gemini the list does not draw")
    func saving() {
        let listed = config([.gemini, .claude, .codex])
        #expect(SummaryOrder.saving([.codex, .claude], config: listed) == [.codex, .claude, .gemini])
        #expect(SummaryOrder.saving([.codex, .claude], config: config([.claude, .codex])) == [.codex, .claude])
    }

    @Test("an arrow moves a row one place and stops at either end")
    func moving() {
        let order: [SummaryProvider] = [.claude, .codex, .gemini]
        #expect(SummaryOrder.moving(.gemini, by: -1, in: order) == [.claude, .gemini, .codex])
        #expect(SummaryOrder.moving(.claude, by: 1, in: order) == [.codex, .claude, .gemini])
        #expect(SummaryOrder.moving(.claude, by: -1, in: order) == order)
        #expect(SummaryOrder.moving(.gemini, by: 1, in: order) == order)
        #expect(SummaryOrder.moving(.gemini, by: -1, in: [.claude]) == [.claude])
    }

    @Test("In use is the first connected row, not always the top one")
    func inUse() {
        let order: [SummaryProvider] = [.claude, .codex, .gemini]
        #expect(SummaryOrder.inUse(order) { _ in true } == .claude)
        #expect(SummaryOrder.inUse(order) { $0 != .claude } == .codex)
        #expect(SummaryOrder.inUse(order) { _ in false } == nil)
        #expect(SummaryOrder.inUse([]) { _ in true } == nil)
    }

    // MARK: Words

    @Test("each row below the first says when it steps in, by the names above it")
    func fallbackLines() {
        let order: [SummaryProvider] = [.claude, .codex, .gemini]
        #expect(SummaryOrder.fallbackLine(.claude, in: order) == nil)
        #expect(SummaryOrder.fallbackLine(.codex, in: order) == "If Claude can't answer")
        #expect(SummaryOrder.fallbackLine(.gemini, in: order) == "If Claude and ChatGPT can't answer")
        // The lines follow the order, as they do while a row is dragged.
        let dragged: [SummaryProvider] = [.gemini, .claude, .codex]
        #expect(SummaryOrder.fallbackLine(.claude, in: dragged) == "If Gemini can't answer")
        #expect(SummaryOrder.fallbackLine(.codex, in: dragged) == "If Gemini and Claude can't answer")
        #expect(SummaryOrder.fallbackLine(.codex, in: [.claude]) == nil)
    }

    @Test("the group's sentence for none, one and several")
    func note() {
        #expect(SummaryOrder.note([]) == "How each screenshot gets its one-line summary.")
        #expect(SummaryOrder.note([.codex]) == "Only ChatGPT summarizes your screenshots. If it can't answer, they wait until it can.")
        #expect(SummaryOrder.note([.codex, .claude]) == "Daytrace uses the top one. Drag a row to change the order.")
    }

    @Test("the connect button names only what is missing, and is gone with none or all")
    func connectMoreLabel() {
        #expect(SummaryOrder.connectMoreLabel(rows: []) == nil)
        #expect(SummaryOrder.connectMoreLabel(rows: [.claude]) == "Connect ChatGPT or Gemini")
        #expect(SummaryOrder.connectMoreLabel(rows: [.gemini]) == "Connect Claude or ChatGPT")
        #expect(SummaryOrder.connectMoreLabel(rows: [.claude, .gemini]) == "Connect ChatGPT")
        #expect(SummaryOrder.connectMoreLabel(rows: [.claude, .codex, .gemini]) == nil)
    }

    @Test("the panel's heading and the handle's spoken label")
    func panelAndHandle() {
        #expect(SummaryOrder.panelTitle(rows: []) == "Connect a way to summarize")
        #expect(SummaryOrder.panelTitle(rows: [.claude]) == "Connect another way to summarize")
        let order: [SummaryProvider] = [.claude, .codex, .gemini]
        #expect(SummaryOrder.handleLabel(.claude, in: order, inUse: true) == "Claude, in use, 1 of 3")
        #expect(SummaryOrder.handleLabel(.gemini, in: order, inUse: false) == "Gemini, 3 of 3")
    }

    // MARK: The order held while it saves

    @Test("a dropped order is shown at once and held until the saved order agrees")
    func draftHolds() {
        var draft = SummaryOrderDraft()
        let saved: [SummaryProvider] = [.claude, .codex]
        #expect(draft.shown(saved: saved) == saved)
        #expect(pick(&draft, [.codex, .claude], saved: saved))
        #expect(draft.isPending)
        #expect(draft.shown(saved: saved) == [.codex, .claude])
        draft.settle(saved: [.codex, .claude])
        #expect(!draft.isPending)
        #expect(draft.shown(saved: [.codex, .claude]) == [.codex, .claude])
    }

    @Test("dropping a row back where it was saves nothing")
    func draftSamePick() {
        var draft = SummaryOrderDraft()
        #expect(!pick(&draft, [.claude, .codex], saved: [.claude, .codex]))
        #expect(!draft.isPending)
    }

    @Test("a refused save puts the saved order back")
    func draftRefused() {
        var draft = SummaryOrderDraft()
        let saved: [SummaryProvider] = [.claude, .codex]
        #expect(pick(&draft, [.codex, .claude], saved: saved))
        draft.refused()
        #expect(draft.shown(saved: saved) == saved)
        #expect(!draft.isPending)
    }

    @Test("a row coming or going is never hidden by a held reorder")
    func draftMembersChange() {
        var draft = SummaryOrderDraft()
        #expect(pick(&draft, [.codex, .claude], saved: [.claude, .codex]))
        // Disconnected before the reorder's reload landed: the saved order wins.
        #expect(draft.shown(saved: [.claude]) == [.claude])
        draft.settle(saved: [.claude])
        #expect(!draft.isPending)
        // And a new pick after that starts clean.
        #expect(pick(&draft, [.gemini, .claude], saved: [.claude, .gemini]))
        #expect(draft.shown(saved: [.claude, .gemini]) == [.gemini, .claude])
    }

    @Test("a second move while the first is saving is held on top of it")
    func draftTwoMoves() {
        var draft = SummaryOrderDraft()
        let saved: [SummaryProvider] = [.claude, .codex, .gemini]
        #expect(pick(&draft, [.codex, .claude, .gemini], saved: saved))
        #expect(pick(&draft, [.codex, .gemini, .claude], saved: saved))
        // The first save's reload lands: the second is still on its way.
        draft.settle(saved: [.codex, .claude, .gemini])
        #expect(draft.shown(saved: [.codex, .claude, .gemini]) == [.codex, .gemini, .claude])
        draft.settle(saved: [.codex, .gemini, .claude])
        #expect(!draft.isPending)
    }
}
