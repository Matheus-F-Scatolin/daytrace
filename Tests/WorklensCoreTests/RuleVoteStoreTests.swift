import Foundation
import Testing
@testable import WorklensCore

@Suite("Rule votes (#51)")
struct RuleVoteStoreTests {
    @Test("votes add up per rule and day, and a window leaves older days out")
    func totals() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try Database(dataDir: dir)
        let store = RuleVoteStore(db)
        try store.record(ruleID: "title:x->project:a", day: "2026-09-01", agreed: true)
        try store.record(ruleID: "title:x->project:a", day: "2026-09-02", agreed: false)
        try store.record(ruleID: "title:x->project:a", day: "2026-09-02", agreed: false)
        try store.record(ruleID: "repo:y->project:b", day: "2026-09-02", agreed: true)
        #expect(try store.totals()["title:x->project:a"] == .init(agreed: 1, disagreed: 2))
        #expect(try store.totals(since: "2026-09-02")["title:x->project:a"] == .init(agreed: 0, disagreed: 2))
        try store.clear(ruleID: "title:x->project:a")
        #expect(try store.totals()["title:x->project:a"] == nil)
        #expect(try store.totals()["repo:y->project:b"]?.agreed == 1)
    }

    @Test("a rule is overruled only with enough answers and more than two in three against")
    func overruled() {
        #expect(!RuleVoteStore.Totals(agreed: 0, disagreed: 11).isOverruled())
        #expect(RuleVoteStore.Totals(agreed: 3, disagreed: 9).isOverruled())
        #expect(!RuleVoteStore.Totals(agreed: 4, disagreed: 8).isOverruled())
    }
}
