import Foundation
import Testing
@testable import WorklensCore

@Suite("A10: one Delete confirm, in the app's own words")
struct DeleteConfirmTests {
    @Test("the stretch reads as a question, and never as 'the last 1 hour'")
    func titles() {
        #expect(DeleteConfirm.title(minutes: 10) == "Delete the last 10 minutes?")
        #expect(DeleteConfirm.title(minutes: 60) == "Delete the last hour?")
        #expect(DeleteConfirm.title(minutes: 120) == "Delete the last 2 hours?")
        #expect(DeleteConfirm.title(minutes: 1) == "Delete the last minute?")
        for minutes in [10, 60, 120] {
            #expect(!DeleteConfirm.title(minutes: minutes).contains(" 1 hour"))
        }
    }

    @Test("the body names what goes, and the ledger only when money was spent in that stretch")
    func ledgerOnlyWhenSpent() {
        let plan = DeleteConfirm(minutes: 60, frames: 42, spent: 0)
        #expect(plan.title == "Delete the last hour?")
        #expect(plan.body == "42 screenshots and what they describe.")
        #expect(plan.confirm == "Delete")
        #expect(plan.cancel == "Cancel")

        let gemini = DeleteConfirm(minutes: 60, frames: 42, spent: 0.03)
        #expect(gemini.body == "42 screenshots and what they describe. " + DeleteConfirm.ledgerSentence)
        // Not "today's": a range of past days asks with the same sentence. And the user's word
        // for what the model did is "summarize" (docs/copy.md), never "describe".
        #expect(DeleteConfirm.ledgerSentence == "What summarizing them cost stays in Usage.")
        #expect(!DeleteConfirm.ledgerSentence.contains("today"))

        #expect(DeleteConfirm(minutes: 10, frames: 1, spent: 0).body == "1 screenshot and what it describes.")

        // A range of days asks the same way, with its own question.
        let days = DeleteConfirm(title: "Delete 2026-09-07?", frames: 3, spent: 0)
        #expect(days.title == "Delete 2026-09-07?")
        #expect(days.body == "3 screenshots and what they describe.")
    }

    @Test("the answer afterwards fits a menu row")
    func done() {
        #expect(DeleteConfirm.done(frames: 42) == "Deleted 42 screenshots")
        #expect(DeleteConfirm.done(frames: 1) == "Deleted 1 screenshot")
        #expect(DeleteConfirm.done(frames: 12_345).count <= MenuLine.titleLimit)
    }

    @Test("what the eraser says was spent in a stretch is the ledger's sum for it")
    func spentInRange() async throws {
        let db = try Database.inMemory()
        var config = Config.defaults()
        config.dataDir = FileManager.default.temporaryDirectory
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let eraser = DataEraser(config: config, db: db, now: { now })
        let range = eraser.recentRange(minutes: 60)
        #expect(try eraser.spent(from: range.from, to: range.to) == 0)
        try LLMCallStore(db).insert(LLMCall(
            provider: "gemini", model: "gemini-3.5-flash-lite", purpose: .describe,
            costUsd: 0.02, createdAt: now.addingTimeInterval(-600)))
        try LLMCallStore(db).insert(LLMCall(
            provider: "gemini", model: "gemini-3.5-flash-lite", purpose: .describe,
            costUsd: 0.50, createdAt: now.addingTimeInterval(-7200)))
        #expect(abs(try eraser.spent(from: range.from, to: range.to) - 0.02) < 1e-9)
    }
}
