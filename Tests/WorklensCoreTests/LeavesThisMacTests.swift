import Foundation
import Testing

@testable import WorklensCore

/// Privacy's "What leaves this Mac" (F2): the sentence follows your order of ways to summarize,
/// in PRIVACY.md's words, instead of naming Gemini for everyone.
@Suite("What leaves this Mac")
struct LeavesThisMacTests {
    private let gb = Locale(identifier: "en_GB")

    @Test("nothing connected sends nothing")
    func none() {
        #expect(LeavesThisMac.sentence(order: [], headroomPercent: 80, locale: gb)
            == "Nothing goes out for a summary until you connect a way to summarize on Connections.")
    }

    @Test("one provider is the only destination, named with how it is reached")
    func one() {
        #expect(LeavesThisMac.sentence(order: [.gemini], headroomPercent: 80, locale: gb)
            == "Each screenshot or window text goes to Google's Gemini API, with your key, once, for a one-sentence summary.")
        #expect(LeavesThisMac.sentence(order: [.codex], headroomPercent: 80, locale: gb)
            == "Each screenshot or window text goes to ChatGPT, through your ChatGPT plan, once, for a one-sentence summary.")
    }

    @Test("the others see nothing unless the first cannot answer, and a Claude plan's headroom is named")
    func fallThrough() {
        #expect(LeavesThisMac.sentence(order: [.claude, .gemini], headroomPercent: 80, locale: gb)
            == "Each screenshot or window text goes to Claude, through your Claude plan, once, for a one-sentence summary. Gemini sees nothing unless Claude cannot answer or your plan passes 80%.")
        #expect(LeavesThisMac.sentence(order: [.codex, .claude], headroomPercent: 80, locale: gb)
            == "Each screenshot or window text goes to ChatGPT, through your ChatGPT plan, once, for a one-sentence summary. Claude sees nothing unless ChatGPT cannot answer.")
        #expect(LeavesThisMac.sentence(order: [.claude, .codex, .gemini], headroomPercent: 70, locale: gb)
            == "Each screenshot or window text goes to Claude, through your Claude plan, once, for a one-sentence summary. ChatGPT and Gemini see nothing unless Claude cannot answer or your plan passes 70%, and then only the next in your order.")
        #expect(LeavesThisMac.sentence(order: [.claude, .gemini], headroomPercent: 100, locale: gb)
            .hasSuffix("Gemini sees nothing unless Claude cannot answer."))
        #expect(LeavesThisMac.sentence(order: [.gemini, .codex, .claude], headroomPercent: 70, locale: gb)
            .hasSuffix("ChatGPT and Claude see nothing unless Gemini cannot answer, and then only the next in your order."))
    }

    @Test("the order is the one the summaries use: an empty list is Gemini, and only with a key")
    func effectiveOrder() {
        var config = Config.defaults()
        config.summaryProviders = []
        config.geminiAPIKey = nil
        #expect(LeavesThisMac.sentence(order: SummaryProviders.effective(config), headroomPercent: 80, locale: gb)
            .hasPrefix("Nothing goes out"))
        config.geminiAPIKey = "k"
        #expect(SummaryProviders.effective(config) == [.gemini])
    }
}
