import Foundation
import GRDB

/// Reads and writes `llm_calls` — the ledger every model call goes through.
public struct LLMCallStore: Sendable {
    private let db: Database
    public init(_ db: Database) { self.db = db }

    /// Inserts a call, stamping `pricing_version` when the caller left it nil — which every
    /// caller does, so the six sites that record calls do not each have to remember.
    public func insert(_ call: LLMCall) throws {
        var call = call
        if call.pricingVersion == nil { call.pricingVersion = ModelPricing.pricingVersion }
        try db.writer.write { try call.insert($0) }
    }

    /// Total USD spent in `[from, to)`.
    public func spend(from: Date, to: Date) throws -> Double {
        try db.writer.read { db in
            try Double.fetchOne(
                db,
                sql: "SELECT COALESCE(SUM(cost_usd), 0) FROM llm_calls WHERE created_at >= ? AND created_at < ?",
                arguments: [from, to]
            ) ?? 0
        }
    }

    /// Total USD spent on one purpose in `[from, to)`.
    public func spend(purpose: LLMPurpose, from: Date, to: Date) throws -> Double {
        try db.writer.read { db in
            try Double.fetchOne(
                db,
                sql: """
                    SELECT COALESCE(SUM(cost_usd), 0) FROM llm_calls
                    WHERE purpose = ? AND created_at >= ? AND created_at < ?
                    """,
                arguments: [purpose.rawValue, from, to]
            ) ?? 0
        }
    }

    /// Spend per **local** day for the last `days` days, newest day first, split by purpose.
    ///
    /// Grouped in Swift rather than in SQL: `created_at` is stored UTC and a local day is not a
    /// fixed offset from it (DST), so `substr(created_at, 1, 10)` would put the last hours of an
    /// evening on tomorrow and disagree with the menu's "Today". `DayBoundaries` stays the only
    /// place that conversion happens. Thirty days is a few thousand rows.
    public func summary(days: Int, timeZone: TimeZone = .current, now: Date = Date()) throws -> [DailySpend] {
        guard days > 0, let window = LLMCallStore.window(days: days, timeZone: timeZone, now: now) else {
            return []
        }
        let (start, end) = window

        let rows = try db.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT created_at, purpose, cost_usd, error
                FROM llm_calls
                WHERE created_at >= ? AND created_at < ?
                """, arguments: [start, end])
        }

        // day -> purpose -> tally, so an absent purpose stays absent rather than becoming a zero.
        var byDay: [String: (cost: Double, calls: Int, failures: Int, purposes: [LLMPurpose: PurposeSpend])] = [:]
        var days = LocalDays(timeZone: timeZone)
        for row in rows {
            let day = days.day(of: row["created_at"])
            let cost: Double = row["cost_usd"] ?? 0
            let failed = (row["error"] as String?) != nil
            guard let purpose = LLMPurpose(rawValue: row["purpose"] ?? "") else { continue }

            var entry = byDay[day] ?? (0, 0, 0, [:])
            entry.cost += cost
            entry.calls += 1
            if failed { entry.failures += 1 }
            var slice = entry.purposes[purpose] ?? PurposeSpend(purpose: purpose)
            slice.costUsd += cost
            slice.calls += 1
            if failed { slice.failures += 1 }
            entry.purposes[purpose] = slice
            byDay[day] = entry
        }

        return byDay
            .map { day, entry in
                DailySpend(
                    day: day,
                    costUsd: entry.cost,
                    calls: entry.calls,
                    failures: entry.failures,
                    // Stable order, so the Settings table's columns never move between refreshes.
                    purposes: LLMPurpose.allCases.compactMap { entry.purposes[$0] }
                )
            }
            .sorted { $0.day > $1.day }
    }

    /// Mean cost of a *successful* call for one purpose over the last `days` days, or nil when
    /// there has never been one. Failures are excluded: they cost nothing and would drag the
    /// estimate towards zero exactly when the provider is unhappy.
    /// Calls through a Claude or ChatGPT plan are excluded for the same reason: they are always
    /// $0, and the estimate is what one more *paid* call costs.
    public func averageCost(
        purpose: LLMPurpose, days: Int, timeZone: TimeZone = .current, now: Date = Date()
    ) throws -> Double? {
        guard days > 0, let window = LLMCallStore.window(days: days, timeZone: timeZone, now: now) else {
            return nil
        }
        let (start, end) = window
        return try db.writer.read { db in
            try Double.fetchOne(db, sql: """
                SELECT AVG(cost_usd) FROM llm_calls
                WHERE purpose = ? AND error IS NULL AND created_at >= ? AND created_at < ?
                  AND provider NOT IN (?, ?)
                """, arguments: [purpose.rawValue, start, end, ClaudeDescriber.provider, CodexDescriber.provider])
        }
    }

    /// Today's summaries per provider (Settings → Usage): how many calls went out, how many
    /// screenshots they summarized, the tokens sent and returned, and what they cost. Successful
    /// calls only: a failed one summarized nothing. Keyed by `llm_calls.provider`.
    ///
    /// Returned tokens are the output plus thinking, except for ChatGPT: by OpenAI's convention
    /// its `output_tokens` already include the reasoning ones, which `CodexDescriber` also keeps
    /// apart in `thought_tokens`, so adding them would count them twice (C3).
    public func summaryUsage(from: Date, to: Date) throws -> [String: ProviderUsage] {
        let rows = try db.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT provider, COUNT(*) AS calls, COALESCE(SUM(frames), 0) AS frames,
                       COALESCE(SUM(cost_usd), 0) AS cost,
                       COALESCE(SUM(prompt_tokens), 0) AS sent,
                       COALESCE(SUM(output_tokens), 0)
                         + CASE WHEN provider = ? THEN 0 ELSE COALESCE(SUM(thought_tokens), 0) END AS returned,
                       COALESCE(SUM(cached_tokens), 0) AS cached
                FROM llm_calls
                WHERE purpose = ? AND error IS NULL AND created_at >= ? AND created_at < ?
                GROUP BY provider
                """, arguments: [CodexDescriber.provider, LLMPurpose.describe.rawValue, from, to])
        }
        var usage: [String: ProviderUsage] = [:]
        for row in rows {
            let provider: String = row["provider"]
            usage[provider] = ProviderUsage(
                calls: row["calls"], screenshots: row["frames"], costUSD: row["cost"],
                promptTokens: row["sent"], outputTokens: row["returned"], cachedTokens: row["cached"]
            )
        }
        return usage
    }

    /// The same, over the last `days` **local** days including today: Usage's "7 days" (C3).
    public func summaryUsage(
        days: Int, timeZone: TimeZone = .current, now: Date = Date()
    ) throws -> [String: ProviderUsage] {
        guard days > 0, let window = LLMCallStore.window(days: days, timeZone: timeZone, now: now) else {
            return [:]
        }
        return try summaryUsage(from: window.start, to: window.end)
    }

    /// Summaries per **local** day and provider for the last `days` days, for Usage's 30-day
    /// chart (C4): calls, screenshots and tokens from successful calls, dollars from every one.
    /// Grouped in Swift, like `summary(days:)`, for the same daylight-saving reason. Returned
    /// tokens follow `summaryUsage`: ChatGPT's reasoning is already inside its output.
    public func providerDays(
        days: Int, timeZone: TimeZone = .current, now: Date = Date()
    ) throws -> [String: [String: ProviderUsage]] {
        guard days > 0, let window = LLMCallStore.window(days: days, timeZone: timeZone, now: now) else {
            return [:]
        }
        let rows = try db.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT created_at, provider, frames, cost_usd, prompt_tokens, output_tokens,
                       thought_tokens, cached_tokens, error
                FROM llm_calls
                WHERE purpose = ? AND created_at >= ? AND created_at < ?
                """, arguments: [LLMPurpose.describe.rawValue, window.start, window.end])
        }
        var byDay: [String: [String: ProviderUsage]] = [:]
        var days = LocalDays(timeZone: timeZone)
        for row in rows {
            let day = days.day(of: row["created_at"])
            let provider: String = row["provider"]
            var usage = byDay[day]?[provider] ?? ProviderUsage()
            usage.costUSD += (row["cost_usd"] as Double?) ?? 0
            if (row["error"] as String?) == nil {
                let thought = provider == CodexDescriber.provider ? 0 : ((row["thought_tokens"] as Int?) ?? 0)
                usage.calls += 1
                usage.screenshots += (row["frames"] as Int?) ?? 0
                usage.promptTokens += (row["prompt_tokens"] as Int?) ?? 0
                usage.outputTokens += ((row["output_tokens"] as Int?) ?? 0) + thought
                usage.cachedTokens += (row["cached_tokens"] as Int?) ?? 0
            }
            byDay[day, default: [:]][provider] = usage
        }
        return byDay
    }

    /// Names the local day of one date after another. Formatting a date is slow and thousands of
    /// calls share a day, so each day is worked out once and then only compared with.
    struct LocalDays {
        let timeZone: TimeZone
        private var known: [(start: Date, end: Date, day: String)] = []

        init(timeZone: TimeZone) { self.timeZone = timeZone }

        mutating func day(of date: Date) -> String {
            if let hit = known.last(where: { date >= $0.start && date < $0.end }) { return hit.day }
            let day = DayBoundaries.dayString(date, timeZone: timeZone)
            if let range = DayBoundaries.range(day: day, timeZone: timeZone) { known.append((range.start, range.end, day)) }
            return day
        }
    }

    /// The half-open instant range covering the last `days` **local** days, ending at tomorrow's
    /// midnight. Calendar arithmetic rather than `days * 86 400`, so the oldest day is whole
    /// across a daylight-saving change.
    static func window(days: Int, timeZone: TimeZone, now: Date) -> (start: Date, end: Date)? {
        let today = DayBoundaries.dayString(now, timeZone: timeZone)
        guard let end = DayBoundaries.range(day: today, timeZone: timeZone)?.end else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let todayStart = DayBoundaries.range(day: today, timeZone: timeZone)?.start,
              let start = calendar.date(byAdding: .day, value: -(days - 1), to: todayStart)
        else { return nil }
        return (start, end)
    }
}
