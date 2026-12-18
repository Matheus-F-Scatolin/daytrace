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

    @Test("the chart is worked out whole: every unit's bars, axis and cards, the same as asked one by one")
    func precomputedChart() throws {
        let providers = [
            "2026-09-23": [
                "claude": ProviderUsage(calls: 71, screenshots: 150, promptTokens: 391_983, outputTokens: 31_390),
                "gemini": ProviderUsage(calls: 1, screenshots: 1, costUSD: 0.0008),
            ],
            "2026-09-20": ["claude": ProviderUsage(calls: 10, screenshots: 57, promptTokens: 1000, outputTokens: 100)],
        ]
        let history = [DailySpend(day: "2026-09-23", costUsd: 0.0008, calls: 72)]
        let chart = UsageChart(
            history: history, providers: providers, today: "2026-09-23", order: [.claude, .gemini],
            timeZone: utc, locale: Locale(identifier: "en_US_POSIX")
        )
        let days = UsageSummary.days(history, providers: providers, today: "2026-09-23", timeZone: utc)
        let order = UsageSummary.stackOrder(days)
        #expect(chart.bars.count == 30)
        #expect(chart.bars.map(\.day) == days.map(\.day))
        let today = try #require(chart.bars.last)
        #expect(today.isToday)
        #expect(today.axisLabel == "Today")
        for metric in UsageSummary.Metric.allCases {
            let peak = days.map { UsageSummary.total($0, metric: metric) }.max() ?? 0
            #expect(chart.ticks[metric] == UsageSummary.ticks(peak: peak, metric: metric))
            #expect(chart.tickLabels[metric]?.count == chart.ticks[metric]?.count)
            #expect(today.segments(metric) == UsageSummary.segments(days[29], metric: metric, order: order))
            #expect(today.total(metric) == UsageSummary.total(days[29], metric: metric))
        }
        #expect(today.total(.screenshots) == 151)
        // A label under every seventh day and today, nowhere else.
        #expect(chart.bars.indices.filter { chart.bars[$0].axisLabel != nil } == [1, 8, 15, 22, 29])
        #expect(chart.legend == UsageSummary.legend(days, order: [.claude, .gemini]))
        #expect(chart.bars[26].spokenValue(.screenshots).hasPrefix("57"))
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

    @Test("unit-aware axis steps: no half cents, round counts (C4)")
    func unitTicks() {
        #expect(UsageSummary.ticks(peak: 0.07, metric: .dollars) == [0, 0.02, 0.04, 0.06, 0.08])
        #expect(UsageSummary.ticks(peak: 0.30, metric: .dollars) == [0, 0.1, 0.2, 0.3])
        #expect(UsageSummary.ticks(peak: 381, metric: .screenshots) == [0, 100, 200, 300, 400])
        #expect(UsageSummary.ticks(peak: 585_000, metric: .tokens) == [0, 200_000, 400_000, 600_000])
        #expect(UsageSummary.ticks(peak: 2, metric: .screenshots) == [0, 1, 2, 3])
        #expect(UsageSummary.ticks(peak: 0, metric: .screenshots) == [0, 10, 20, 30])
        let us = Locale(identifier: "en_US")
        #expect(UsageSummary.tickLabel(0.04, metric: .dollars, locale: us) == "$0.04")
        #expect(UsageSummary.tickLabel(400_000, metric: .tokens, locale: us) == "400k")
        #expect(UsageSummary.tickLabel(1_200, metric: .screenshots, locale: us) == "1,200")
    }

    @Test("bars stack by provider in every unit, and dollars keep what no provider accounts for (C4)")
    func stacks() {
        let providers = [
            "2026-12-07": [
                "claude": ProviderUsage(calls: 81, screenshots: 147, promptTokens: 400_000, outputTokens: 30_000),
                "gemini": ProviderUsage(calls: 22, screenshots: 45, costUSD: 0.033, promptTokens: 70_000, outputTokens: 4_000),
            ],
        ]
        let history = [
            DailySpend(day: "2026-12-07", costUsd: 0.043, calls: 104, purposes: [
                PurposeSpend(purpose: .describe, costUsd: 0.033, calls: 103),
                PurposeSpend(purpose: .reportDaily, costUsd: 0.01, calls: 1),
            ]),
        ]
        let days = UsageSummary.days(history, providers: providers, today: "2026-12-08", timeZone: utc)
        let day = days.first { $0.day == "2026-12-07" }!
        let order = UsageSummary.stackOrder(days)
        #expect(order == ["claude", "codex", "gemini", "other"])
        #expect(UsageSummary.segments(day, metric: .screenshots, order: order).map(\.value) == [147, 0, 45, 0])
        #expect(UsageSummary.total(day, metric: .tokens) == 504_000)
        let dollars = UsageSummary.segments(day, metric: .dollars, order: order)
        #expect(abs(dollars[2].value - 0.033) < 1e-9)
        #expect(abs(dollars[3].value - 0.01) < 1e-9)

        let us = Locale(identifier: "en_US")
        let shots = UsageSummary.tooltip(day, metric: .screenshots, order: order, today: "2026-12-08", timeZone: utc, locale: us)
        #expect(shots.value == "192 screenshots")
        #expect(shots.rows.map(\.label) == ["Claude plan", "Gemini API key"])
        #expect(shots.rows.map(\.value) == ["147 screenshots", "45 screenshots"])
        let money = UsageSummary.tooltip(day, metric: .dollars, order: order, today: "2026-12-08", timeZone: utc, locale: us)
        #expect(money.rows.map(\.value) == ["on your plan", "$0.03", "$0.01"])
        #expect(money.rows.last?.label == "Reports")
        let quiet = UsageSummary.tooltip(days.last!, metric: .tokens, order: order, today: "2026-12-08", timeZone: utc, locale: us)
        #expect(quiet.title == "Today")
        #expect(quiet.empty == "Nothing summarized")
        #expect(UsageSummary.legend(days, order: [.claude]) == ["claude", "gemini"])
    }
    @Test("the hovered bar is the one under the pointer, past the axis, at any width")
    func barUnderPointer() {
        // A 56 pt axis then 30 bars of 18 pt: the pointer over day 6 (the 7th bar) picks it,
        // not the bar three steps to its right that ignoring the axis would pick.
        let leading = 56.0, step = 18.0
        #expect(UsageSummary.barIndex(atX: leading + 6 * step + 9, leading: leading, step: step, count: 30) == 6)
        #expect(UsageSummary.barIndex(atX: leading, leading: leading, step: step, count: 30) == 0)
        #expect(UsageSummary.barIndex(atX: leading + step - 0.01, leading: leading, step: step, count: 30) == 0)
        #expect(UsageSummary.barIndex(atX: leading + step, leading: leading, step: step, count: 30) == 1)
        #expect(UsageSummary.barIndex(atX: 10, leading: leading, step: step, count: 30) == 0)
        #expect(UsageSummary.barIndex(atX: 10_000, leading: leading, step: step, count: 30) == 29)
        for width in [300.0, 517.0, 900.0] {
            let wide = width / 30
            for index in 0..<30 {
                let centre = leading + (Double(index) + 0.5) * wide
                #expect(UsageSummary.barIndex(atX: centre, leading: leading, step: wide, count: 30) == index)
            }
        }
        #expect(UsageSummary.barIndex(atX: 60, leading: leading, step: step, count: 0) == nil)
        #expect(UsageSummary.barIndex(atX: 60, leading: leading, step: 0, count: 30) == nil)
    }
}
