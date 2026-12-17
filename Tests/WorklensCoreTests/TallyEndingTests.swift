import Foundation
import Testing
@testable import WorklensCore

@Suite("Menu tally on a plan (A8)")
struct TallyEndingTests {
    private let utc = TimeZone(identifier: "UTC")!
    /// Thursday 17 December 2026, 14:02 UTC.
    private let now = Date(timeIntervalSince1970: 1_797_516_120)
    /// 15:40, the 5-hour window's reset.
    private var reset: Date { now.addingTimeInterval(98 * 60) }

    private func reading(fiveHour: Double, week: Double = 0.2, weekReset: Date? = nil) -> ClaudePlanReading {
        ClaudePlanReading(
            windows: [
                .init(name: "five_hour", utilization: fiveHour, resetsAt: reset),
                .init(name: "seven_day", utilization: week, resetsAt: weekReset ?? now.addingTimeInterval(3 * 86_400)),
            ],
            observedAt: now.addingTimeInterval(-120))
    }

    private func ending(
        _ order: [SummaryProvider], reading: ClaudePlanReading? = nil, threshold: Int = 80,
        spend: Double = 0, summaries: [String: ProviderUsage] = [:], skips: [SummaryNotices.Skip] = []
    ) -> TallyEnding {
        TallyEnding.make(
            order: order, summaries: summaries, spendUSD: spend, budgetUSD: 1.5, reading: reading,
            thresholdPercent: threshold, skips: skips, now: now, timeZone: utc)
    }

    @Test("with no plan in the order the money clause stays as it was")
    func geminiKeepsMoney() {
        #expect(ending([.gemini], spend: 0.42).clauses == ["$0.42 of $1.50"])
        #expect(ending([.gemini]).clauses == ["$0.00 of $1.50"])
        #expect(ending([.gemini]).meter == nil)
    }

    @Test("a Claude reading names the plan's window, never Daytrace's share, with a meter and a tooltip")
    func claudeWindow() {
        let tally = ending([.claude, .gemini], reading: reading(fiveHour: 0.34))
        #expect(tally.clauses == ["Claude plan · 34% of the 5-hour window"])
        #expect(tally.meter == 0.34)
        #expect(tally.help == "Your whole Claude plan, including your own chats, not only Daytrace. Resets at 15:40.")
    }

    @Test("the fuller window is the one named")
    func fullerWindow() {
        let tally = ending([.claude], reading: reading(fiveHour: 0.34, week: 0.61))
        #expect(tally.clauses == ["Claude plan · 61% of this week's window"])
        #expect(tally.meter == 0.61)
    }

    @Test("within ten points of the threshold it says where Daytrace leaves the plan")
    func nearThreshold() {
        #expect(ending([.claude], reading: reading(fiveHour: 0.74)).clauses == ["Claude plan · 74% · Daytrace leaves it at 80%"])
        #expect(ending([.claude], reading: reading(fiveHour: 0.69)).clauses == ["Claude plan · 69% of the 5-hour window"])
        #expect(ending([.claude], reading: reading(fiveHour: 0.64), threshold: 70).clauses == ["Claude plan · 64% · Daytrace leaves it at 70%"])
    }

    @Test("at the threshold it says who summarizes, and until when")
    func atThreshold() {
        #expect(ending([.claude, .codex], reading: reading(fiveHour: 0.82)).clauses
            == ["Claude plan · 82% · ChatGPT summarizes until 15:40"])
        #expect(ending([.claude], reading: reading(fiveHour: 0.82)).clauses
            == ["Claude plan · 82% · nothing is summarized until 15:40"])
        let signedOut = SummaryNotices.Skip(provider: .codex, until: now.addingTimeInterval(900), kind: .signedOut)
        #expect(ending([.claude, .codex, .gemini], reading: reading(fiveHour: 0.82), skips: [signedOut]).clauses
            == ["Claude plan · 82% · Gemini summarizes until 15:40"])
    }

    @Test("at 100% nothing is held back, so the window is all it says")
    func noHeadroom() {
        #expect(ending([.claude, .codex], reading: reading(fiveHour: 0.95), threshold: 100).clauses
            == ["Claude plan · 95% of the 5-hour window"])
    }

    @Test("a reading past its reset says nothing, and ChatGPT counts today's summaries")
    func staleAndChatGPT() {
        let old = ClaudePlanReading(
            windows: [.init(name: "five_hour", utilization: 0.9, resetsAt: now.addingTimeInterval(-60))],
            observedAt: now.addingTimeInterval(-6 * 3_600))
        #expect(ending([.claude], reading: old).clauses.isEmpty)
        #expect(ending([.claude], reading: nil).meter == nil)
        let usage = [SummaryProvider.codex.rawValue: ProviderUsage(calls: 40, screenshots: 212)]
        #expect(ending([.claude, .codex], reading: old, summaries: usage).clauses == ["ChatGPT plan · 212 summaries today"])
        #expect(ending([.codex], summaries: [SummaryProvider.codex.rawValue: ProviderUsage(calls: 1, screenshots: 1)]).clauses
            == ["ChatGPT plan · 1 summary today"])
        #expect(ending([.codex]).clauses.isEmpty)
    }

    @Test("dollars stay on a plan only when Gemini spent them")
    func geminiSpentOnAPlan() {
        #expect(ending([.claude, .gemini], reading: reading(fiveHour: 0.34), spend: 0.02).clauses
            == ["Claude plan · 34% of the 5-hour window", "$0.02 of $1.50"])
        #expect(ending([.codex, .gemini], spend: 0.02).clauses == ["$0.02 of $1.50"])
        #expect(ending([.claude, .gemini], reading: reading(fiveHour: 0.34), spend: 0.001).clauses.count == 1)
    }

    @Test("the snapshot joins the ending after the time clauses")
    func joined() {
        let snapshot = TodaySnapshot(day: "2026-12-17", activeMinutes: 192, meetingMinutes: 45, firstActivity: now, spendUSD: 0, budgetUSD: 1.5)
        #expect(snapshot.tallyLine(ending: ["Claude plan · 34% of the 5-hour window"])
            == "3h 12m active · 45m in meetings · Claude plan · 34% of the 5-hour window")
        #expect(snapshot.tallyLine(ending: []) == "3h 12m active · 45m in meetings")
        #expect(snapshot.tallyLine == "3h 12m active · 45m in meetings · $0.00 of $1.50")
    }
}
