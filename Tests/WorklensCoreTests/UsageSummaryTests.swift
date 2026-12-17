import Foundation
import Testing

@testable import WorklensCore

/// Settings → Usage (#286): the 30 days the chart draws and the line under today's figure.
@Suite("Usage summary")
struct UsageSummaryTests {
    private let utc = TimeZone(identifier: "UTC")!

    @Test("thirty consecutive days ending today, with a zero bar for a day with no calls")
    func thirtyDays() {
        let history = [
            DailySpend(day: "2026-09-23", costUsd: 0.42, calls: 10, purposes: [
                PurposeSpend(purpose: .describe, costUsd: 0.34, calls: 9),
                PurposeSpend(purpose: .reportDaily, costUsd: 0.08, calls: 1),
            ]),
            DailySpend(day: "2026-09-01", costUsd: 1.00, calls: 3, purposes: [
                PurposeSpend(purpose: .describe, costUsd: 0.70, calls: 2),
            ]),
        ]
        let days = UsageSummary.days(history, today: "2026-09-23", timeZone: utc)
        #expect(days.count == 30)
        #expect(days.first?.day == "2026-08-25")
        #expect(days.last?.day == "2026-09-23")
        #expect(days.last?.summariesUSD == 0.34)
        #expect(days.last?.reportsUSD == 0.08)
        #expect(abs((days.last?.totalUSD ?? 0) - 0.42) < 1e-9)
        // What no named purpose covers is "other", so the bar is the ledger's total.
        let first = days.first { $0.day == "2026-09-01" }
        #expect(abs((first?.otherUSD ?? 0) - 0.30) < 1e-9)
        #expect(days.first { $0.day == "2026-09-10" }?.totalUSD == 0)
    }

    @Test("the axis stops at a round step at or above the tallest bar")
    func ticks() {
        let peak = UsageSummary.Day(day: "d", summariesUSD: 1.2, reportsUSD: 0.22, otherUSD: 0)
        #expect(UsageSummary.ticks(for: [peak]) == [0, 0.5, 1, 1.5])
        #expect(UsageSummary.ticks(for: []) == [0, 0.25, 0.5, 0.75])
        let small = UsageSummary.Day(day: "d", summariesUSD: 0.05, reportsUSD: 0, otherUSD: 0)
        #expect(UsageSummary.ticks(for: [small]).last! >= 0.05)
        let tiny = UsageSummary.Day(day: "d", summariesUSD: 0.0004, reportsUSD: 0, otherUSD: 0)
        #expect(UsageSummary.ticks(for: [tiny]) == [0, 0.01, 0.02, 0.03])
    }

    @Test("the budget line says what is left, what is over, or that there is no budget")
    func budgetLine() {
        let us = Locale(identifier: "en_US")
        #expect(UsageSummary.budgetLine(spent: 0.42, budget: 2, locale: us) == "spent today of a $2.00 daily budget · $1.58 left")
        #expect(UsageSummary.budgetLine(spent: 2.5, budget: 2, locale: us) == "spent today of a $2.00 daily budget · over budget")
        #expect(UsageSummary.budgetLine(spent: 1, budget: 0, locale: us) == "spent today · no daily budget")
        #expect(UsageSummary.fraction(spent: 3, budget: 2) == 1)
        #expect(UsageSummary.fraction(spent: 1, budget: 0) == 0)
    }

    @Test("the hover names today as Today and any other day by its weekday")
    func labels() {
        let gb = Locale(identifier: "en_GB")
        #expect(UsageSummary.label(day: "2026-09-23", today: "2026-09-23", timeZone: utc, locale: gb) == "Today")
        // The region's own shape — `Thu 17 Sept`, `Thu, 17 Sep` — so only the parts are pinned.
        let label = UsageSummary.label(day: "2026-09-17", today: "2026-09-23", timeZone: utc, locale: gb)
        #expect(label.hasPrefix("Thu"))
        #expect(label.contains("17"))
        #expect(label.contains("Sep"))
    }

    @Test("a plan first leads with screenshots and its tokens; Gemini first keeps the dollars (C2)")
    func hero() {
        let usage = [
            "claude": ProviderUsage(calls: 71, screenshots: 150, promptTokens: 391_983, outputTokens: 31_390),
            "gemini": ProviderUsage(calls: 1, screenshots: 1, costUSD: 0.0008),
        ]
        let plan = UsageSummary.hero(order: [.claude, .gemini], usage: usage, spent: 0.0008, budget: 2, locale: Format.fixed)
        #expect(plan == .screenshots(
            count: 151, line: "screenshots summarized today",
            tokens: "392k tokens sent and 31k returned, on your Claude plan"))
        #expect(plan.isScreenshots)

        let quiet = UsageSummary.hero(order: [.codex], usage: [:], spent: 0, budget: 2, locale: Format.fixed)
        #expect(quiet == .screenshots(count: 0, line: "screenshots summarized today", tokens: nil))

        let mixed = UsageSummary.hero(order: [.gemini, .claude], usage: usage, spent: 0.09, budget: 2, locale: Format.fixed)
        #expect(mixed == .dollars(
            spent: 0.09, line: "spent today of a $2.00 daily budget · $1.91 left",
            plans: "and 150 screenshots on your Claude plan", fraction: 0.045))

        let alone = UsageSummary.hero(order: [.gemini], usage: usage, spent: 0.12, budget: 2, locale: Format.fixed)
        guard case let .dollars(_, _, plans, _) = alone else { Issue.record("expected dollars"); return }
        #expect(plans == nil)
    }

    @Test("the budget detail says what happens once it is spent, given the order (C2)")
    func budgetDetail() {
        #expect(UsageSummary.budgetDetail(order: [.claude, .gemini], override: nil)
            == "Gemini pauses here for the day; your Claude plan keeps summarizing.")
        #expect(UsageSummary.budgetDetail(order: [.gemini, .codex], override: nil)
            == "Past it, your ChatGPT plan takes over until tomorrow.")
        #expect(UsageSummary.budgetDetail(order: [.gemini], override: nil)
            == "Once it is spent, screenshots wait on hold until tomorrow.")
        #expect(UsageSummary.budgetDetail(order: [.gemini], override: 3, locale: Format.fixed)
            == "Raised to $3.00 for today; back to this tomorrow.")
        #expect(UsageSummary.hasPlan([.gemini, .claude]))
        #expect(!UsageSummary.hasPlan([.gemini]))
        #expect(!UsageSummary.showsBudget(order: [.claude], spent: 0))
        #expect(UsageSummary.showsBudget(order: [.claude], spent: 0.01))
        #expect(UsageSummary.showsBudget(order: [.claude, .gemini], spent: 0))
    }
}
