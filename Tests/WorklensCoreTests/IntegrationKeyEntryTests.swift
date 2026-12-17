import Testing
@testable import WorklensCore

@Suite("A source's key typed into its row (B3)")
struct IntegrationKeyEntryTests {
    @Test("only Granola takes its key inline; Calendar keeps the sheet")
    func field() {
        #expect(IntegrationKeyEntry.field(for: .granola)?.key == "GRANOLA_API_KEY")
        #expect(IntegrationKeyEntry.field(for: .calendar) == nil)
    }

    @Test("the hint says where to get a key, then yes, then the prefix it wants")
    func liveHint() {
        let empty = IntegrationKeyEntry.liveHint("", for: .granola)
        #expect(empty.level == .muted)
        #expect(empty.text.contains("API keys"))
        #expect(IntegrationKeyEntry.liveHint("gr", for: .granola) == empty, "still typing the prefix")
        #expect(IntegrationKeyEntry.liveHint("grn_8Qd2LxV7pT", for: .granola).level == .ok)
        let wrong = IntegrationKeyEntry.liveHint("sk-proj-4f2a9c71", for: .granola)
        #expect(wrong.level == .attention)
        #expect(wrong.text.contains("grn_"))
    }

    @Test("Connect refuses an empty field, a paste with a space and another service's key")
    func refusal() {
        #expect(IntegrationKeyEntry.refusal("", for: .granola)?.contains("Paste your Granola key") == true)
        #expect(IntegrationKeyEntry.refusal("grn_abc def", for: .granola)?.contains("space") == true)
        #expect(IntegrationKeyEntry.refusal("sk-proj-4f2a9c71", for: .granola)?.contains("grn_") == true)
        #expect(IntegrationKeyEntry.refusal("  grn_8Qd2LxV7pT\n", for: .granola) == nil, "a pasted newline is trimmed")
        #expect(IntegrationKeyEntry.refusal("anything", for: .calendar) == nil)
    }
}
