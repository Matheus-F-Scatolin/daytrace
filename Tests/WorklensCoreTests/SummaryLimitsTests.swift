import Foundation
import Testing
@testable import WorklensCore

// Part 4 of summarizing through a plan: the headroom left in a Claude plan, the budget gating
// only what costs money, screenshots set aside while nothing could summarize, and the
// notifications about a sign-in and a backlog.

private let utc = TimeZone(identifier: "UTC")!
private let t0 = Date(timeIntervalSince1970: 1_795_000_000)

private func window(_ utilization: Double, resetsIn: TimeInterval?) -> ClaudeRateLimits.Window {
    ClaudeRateLimits.Window(
        utilization: utilization, resetsAt: resetsIn.map { t0.addingTimeInterval($0) }, status: "allowed")
}

private func limits(_ windows: [String: ClaudeRateLimits.Window]) -> ClaudeRateLimits {
    ClaudeRateLimits(status: "allowed", windows: windows)
}

private func describeRequest() -> DescribeRequest {
    DescribeRequest(
        imageJPEG: Data([0xFF, 0xD8, 0xFF, 0xE0]), systemInstruction: "s", userPrompt: "u",
        schema: ["type": "object"])
}

private func reply(_ model: String) -> DescribeResponse {
    DescribeResponse(json: "{}", usage: LLMUsage(), costUSD: 0, latencyMs: 1, model: model)
}

/// A link that says whether it costs money and how long it wants to be left alone.
final class LimitStub: VisionDescriber, @unchecked Sendable {
    let provider: String
    let costsMoney: Bool
    private let lock = NSLock()
    private var calls = 0
    private var holdUntil: Date?
    private var full = false
    private let result: Result<DescribeResponse, Error>

    init(_ provider: String, costsMoney: Bool, result: Result<DescribeResponse, Error>? = nil) {
        self.provider = provider
        self.costsMoney = costsMoney
        self.result = result ?? .success(reply(provider))
    }

    var callCount: Int { lock.withLock { calls } }
    func hold(until date: Date?, full: Bool = false) {
        lock.withLock {
            holdUntil = date
            self.full = full
        }
    }
    func planHold(now: Date) -> PlanHeadroom.Hold? {
        lock.withLock { holdUntil.flatMap { $0 > now ? .init(until: $0, window: "five_hour", isFull: full) : nil } }
    }

    func describe(_ request: DescribeRequest) async throws -> DescribeResponse {
        lock.withLock { calls += 1 }
        return try result.get()
    }
}

private struct BrokeGate: CostGate {
    var isOverBudget: Bool { get async { true } }
}

@Suite("Plan headroom")
struct PlanHeadroomTests {
    private func until(
        _ limits: ClaudeRateLimits?, observedAt: Date? = t0, _ stops: PlanStops = PlanStops(), now: Date = t0
    ) -> Date? {
        PlanHeadroom.hold(limits, observedAt: observedAt, stops: stops, now: now)?.until
    }

    @Test("below the stop the plan is used; at it, left alone until that window resets")
    func threshold() {
        #expect(until(limits(["five_hour": window(0.79, resetsIn: 3600)])) == nil)
        #expect(until(limits(["five_hour": window(0.80, resetsIn: 3600)])) == t0.addingTimeInterval(3600))
    }

    @Test("each window goes by its own stop")
    func ownStop() {
        let both = limits(["five_hour": window(0.7, resetsIn: 3600), "seven_day": window(0.7, resetsIn: 86_400)])
        #expect(until(both, PlanStops(fiveHour: .at(60), week: .at(90))) == t0.addingTimeInterval(3600))
        #expect(until(both, PlanStops(fiveHour: .at(90), week: .at(60))) == t0.addingTimeInterval(86_400))
        #expect(until(both, PlanStops(fiveHour: .at(80), week: .never)) == nil)
        // A window not known when this was built goes by the week's; a cap on one model by none.
        #expect(PlanStops(week: .at(60)).stop(for: "monthly") == .at(60))
        #expect(PlanStops().stop(for: "seven_day_opus") == nil)
    }

    @Test("two full windows: the later reset wins; a reading past its reset says nothing")
    func latestWindow() {
        let both = limits(["five_hour": window(0.9, resetsIn: 3600), "seven_day": window(0.85, resetsIn: 86_400)])
        #expect(until(both) == t0.addingTimeInterval(86_400))
        #expect(until(limits(["five_hour": window(0.95, resetsIn: -60)])) == nil)
    }

    @Test("100 stops as the plan runs out, and is told as its limit; no stop never holds back")
    func atTheEnd() throws {
        let end = PlanStops(fiveHour: .at(100), week: .at(100))
        #expect(until(limits(["five_hour": window(0.99, resetsIn: 3600)]), end) == nil)
        let full = limits(["five_hour": window(1, resetsIn: 3600)])
        let hold = try #require(PlanHeadroom.hold(full, observedAt: t0, stops: end, now: t0))
        #expect(hold == .init(until: t0.addingTimeInterval(3600), window: "five_hour", isFull: true))
        #expect(hold.error(.claude) == .usageLimit(.claude, resetsAt: hold.until))
        #expect(until(full, PlanStops(fiveHour: .never, week: .never)) == nil)
        let early = try #require(PlanHeadroom.hold(
            limits(["five_hour": window(0.85, resetsIn: 3600)]), observedAt: t0, stops: PlanStops(), now: t0))
        #expect(early.error(.claude) == .headroom(.claude, resetsAt: early.until))
    }

    @Test("no reading never holds back, and no reset time holds a quarter hour")
    func edges() {
        #expect(until(nil, observedAt: nil) == nil)
        let unknown = limits(["five_hour": window(0.9, resetsIn: nil)])
        #expect(until(unknown) == t0.addingTimeInterval(PlanHeadroom.unknownResetHold))
        #expect(until(unknown, now: t0.addingTimeInterval(PlanHeadroom.unknownResetHold + 1)) == nil)
    }

    @Test("a far-off reset is capped at the chain's longest skip")
    func capped() {
        #expect(until(limits(["seven_day": window(0.9, resetsIn: 30 * 86_400)]))
            == t0.addingTimeInterval(DescriberChain.longestSkip))
    }

    @Test("Settings offers the usual shares and no stop, plus a share the file set")
    func choices() {
        let usual = [50, 60, 70, 80, 90, 100].map(PlanStop.at)
        #expect(PlanStop.choices(current: .at(80)) == usual + [.never])
        #expect(PlanStop.choices(current: .never) == usual + [.never])
        #expect(PlanStop.choices(current: .at(75)).map(\.setting) == ["50", "60", "70", "75", "80", "90", "100", "none"])
    }
}

/// The two settings behind the stops, and how one moves without the other.
@Suite("Plan stop settings")
struct PlanStopSettingTests {
    private func load(_ layer: [String: String]) throws -> Config {
        try Config.load(layers: [layer], cwd: URL(fileURLWithPath: NSTemporaryDirectory()))
    }

    @Test("the week follows the 5-hour setting until it has one of its own")
    func follows() throws {
        #expect(try load([:]).planStops == PlanStops(fiveHour: .at(80), week: .at(80)))
        #expect(try load(["SUBSCRIPTION_HEADROOM_PERCENT": "60"]).planStops == PlanStops(fiveHour: .at(60), week: .at(60)))
        #expect(try load(["SUBSCRIPTION_HEADROOM_PERCENT": "None", "SUBSCRIPTION_WEEK_HEADROOM_PERCENT": "70"]).planStops
            == PlanStops(fiveHour: .never, week: .at(70)))
    }

    @Test("a word that is not none, and a share out of range, are refused", arguments: ["never", "5", "101", "80%"])
    func refused(_ value: String) {
        #expect(throws: ConfigError.self) { try load(["SUBSCRIPTION_HEADROOM_PERCENT": value]) }
        #expect(throws: ConfigError.self) { try load(["SUBSCRIPTION_WEEK_HEADROOM_PERCENT": value]) }
    }

    @Test("moving the 5-hour stop first pins the week where it was; after that each is its own")
    func writes() throws {
        func written(_ window: PlanWindow, _ stop: PlanStop, _ config: Config, weekWritten: Bool = false) -> [String] {
            PlanStops.writes(window, to: stop, in: config, weekWritten: weekWritten).map { "\($0.key)=\($0.value)" }
        }
        let fresh = try load(["SUBSCRIPTION_HEADROOM_PERCENT": "70"])
        #expect(written(.fiveHour, .never, fresh)
            == ["SUBSCRIPTION_HEADROOM_PERCENT=none", "SUBSCRIPTION_WEEK_HEADROOM_PERCENT=70"])
        #expect(written(.week, .at(90), fresh) == ["SUBSCRIPTION_WEEK_HEADROOM_PERCENT=90"])
        #expect(written(.fiveHour, .at(60), fresh, weekWritten: true) == ["SUBSCRIPTION_HEADROOM_PERCENT=60"])
        let own = try load(["SUBSCRIPTION_WEEK_HEADROOM_PERCENT": "90"])
        #expect(written(.fiveHour, .at(60), own) == ["SUBSCRIPTION_HEADROOM_PERCENT=60"])
    }
}

@Suite("DescriberChain limits")
struct DescriberChainLimitTests {
    @Test("a plan past its headroom is skipped, not called, and tried again once it lifts")
    func headroomSkip() async throws {
        let clock = LockedBox(t0)
        let claude = LimitStub("claude", costsMoney: false)
        let gemini = LimitStub("gemini", costsMoney: true)
        claude.hold(until: t0.addingTimeInterval(3600))
        let chain = DescriberChain(
            [.init(claude, model: "sonnet"), .init(gemini, model: "flash-lite")], now: { clock.withLock { $0 } })

        let first = try await chain.describe(describeRequest())
        #expect(first.provider == "gemini")
        #expect(claude.callCount == 0)
        #expect(chain.skipped().contains { $0.provider == .claude && $0.kind == .headroom(resetsAt: t0.addingTimeInterval(3600)) })

        // A status check that finds Claude signed in does not undo the headroom.
        chain.forgetSkip(.claude)
        clock.withLock { $0 = t0.addingTimeInterval(3601) }
        claude.hold(until: nil)
        let second = try await chain.describe(describeRequest())
        #expect(second.provider == "claude")
    }

    @Test("a plan with nothing left is told as its limit, and a sign-in check does not undo it")
    func fullPlanSkip() async throws {
        let until = t0.addingTimeInterval(3600)
        let claude = LimitStub("claude", costsMoney: false)
        claude.hold(until: until, full: true)
        let chain = DescriberChain([.init(claude, model: "sonnet")], now: { t0 })
        await #expect(throws: DescriberChain.Failed.self) { try await chain.describe(describeRequest()) }
        #expect(claude.callCount == 0)
        chain.forgetSkip(.claude)
        #expect(chain.skipped().map(\.kind) == [.usageLimit(resetsAt: until)])
    }

    @Test("over budget, a paid link is passed over without a call and a plan still answers")
    func budgetSkipsPaidOnly() async throws {
        let gemini = LimitStub("gemini", costsMoney: true)
        let claude = LimitStub("claude", costsMoney: false)
        let chain = DescriberChain(
            [.init(gemini, model: "flash-lite"), .init(claude, model: "sonnet")], budget: BrokeGate())
        let response = try await chain.describe(describeRequest())
        #expect(response.provider == "claude")
        #expect(gemini.callCount == 0)
    }

    @Test("when only a budget-stopped link could answer, the chain says so and calls nothing")
    func budgetSpent() async throws {
        let claude = LimitStub("claude", costsMoney: false, result: .failure(SubscriptionError.signedOut(.claude)))
        let gemini = LimitStub("gemini", costsMoney: true)
        let chain = DescriberChain(
            [.init(claude, model: "sonnet"), .init(gemini, model: "flash-lite")], budget: BrokeGate())
        await #expect(throws: (any Error).self) { try await chain.describe(describeRequest()) }
        do {
            _ = try await chain.describe(describeRequest())
        } catch {
            #expect(DescriberChain.isBudgetSpent(error))
        }
        #expect(gemini.callCount == 0)
    }

    @Test("a chain with a plan in it is free; one of paid links only is not")
    func costsMoney() {
        let plan = DescriberChain([
            .init(LimitStub("claude", costsMoney: false), model: "sonnet"),
            .init(LimitStub("gemini", costsMoney: true), model: "flash-lite"),
        ])
        #expect(!plan.costsMoney)
        let paid = DescriberChain([.init(LimitStub("gemini", costsMoney: true), model: "flash-lite")])
        #expect(paid.costsMoney)
    }

    @Test("the scheduler's gate lets describing through when a plan can summarize")
    func summaryBudgetGate() async {
        let plan = LimitStub("claude", costsMoney: false)
        #expect(await SummaryBudgetGate(BrokeGate(), describer: plan).allows(.describe))
        #expect(!(await SummaryBudgetGate(BrokeGate(), describer: nil).allows(.describe)))
        #expect(!(await SummaryBudgetGate(BrokeGate(), describer: LimitStub("gemini", costsMoney: true)).allows(.describe)))
        #expect(await SummaryBudgetGate(BrokeGate(), describer: plan).isOverBudget)
    }
}

@Suite("Plan usage in the ledger")
struct PlanUsageLedgerTests {
    private func call(_ provider: String, cost: Double, frames: Int = 1, error: String? = nil) -> LLMCall {
        LLMCall(provider: provider, model: "m", purpose: .describe, costUsd: cost, error: error, frames: frames, createdAt: t0)
    }

    @Test("a plan's $0 rows never drag the estimate of a paid call down")
    func averageExcludesPlans() throws {
        let db = try Database.inMemory()
        let store = LLMCallStore(db)
        try store.insert(call("gemini", cost: 0.20))
        try store.insert(call(ClaudeDescriber.provider, cost: 0))
        try store.insert(call(CodexDescriber.provider, cost: 0))
        let average = try store.averageCost(purpose: .describe, days: 1, timeZone: utc, now: t0)
        #expect(abs((average ?? 0) - 0.20) < 1e-9)
    }

    @Test("calls and screenshots per provider, successful calls only")
    func summaryUsage() throws {
        let db = try Database.inMemory()
        let store = LLMCallStore(db)
        try store.insert(call("claude", cost: 0, frames: 5))
        try store.insert(call("claude", cost: 0, frames: 3))
        try store.insert(call("claude", cost: 0, frames: 4, error: "signed out"))
        try store.insert(call("gemini", cost: 0.01))
        let usage = try store.summaryUsage(from: t0.addingTimeInterval(-60), to: t0.addingTimeInterval(60))
        #expect(usage["claude"] == ProviderUsage(calls: 2, screenshots: 8, costUSD: 0))
        #expect(usage["gemini"]?.calls == 1)
    }

    @Test("tokens per provider: ChatGPT's reasoning is inside its output, Gemini's thinking is not (C3)")
    func summaryUsageTokens() throws {
        let db = try Database.inMemory()
        let store = LLMCallStore(db)
        try store.insert(LLMCall(
            provider: "codex", model: "m", purpose: .describe,
            promptTokens: 20_000, outputTokens: 1_000, thoughtTokens: 400, cachedTokens: 9_000, frames: 7, createdAt: t0))
        try store.insert(LLMCall(
            provider: "codex", model: "m", purpose: .describe,
            promptTokens: 19_000, outputTokens: 1_500, frames: 7, createdAt: t0))
        try store.insert(LLMCall(
            provider: "codex", model: "m", purpose: .describe,
            promptTokens: 5_000, outputTokens: 10, error: "usage limit", frames: 7, createdAt: t0))
        try store.insert(LLMCall(
            provider: "gemini", model: "m", purpose: .describe,
            promptTokens: 1_600, outputTokens: 90, thoughtTokens: 6, frames: 1, createdAt: t0))
        let usage = try store.summaryUsage(from: t0.addingTimeInterval(-60), to: t0.addingTimeInterval(60))
        #expect(usage["codex"] == ProviderUsage(
            calls: 2, screenshots: 14, costUSD: 0, promptTokens: 39_000, outputTokens: 2_500, cachedTokens: 9_000))
        #expect(usage["gemini"]?.outputTokens == 96)
    }

    @Test("the 7-day range covers today and the six local days before it (C3)")
    func summaryUsageWeek() throws {
        let db = try Database.inMemory()
        let store = LLMCallStore(db)
        for back in [0, 6, 7] {
            try store.insert(LLMCall(
                provider: "claude", model: "m", purpose: .describe, promptTokens: 100,
                frames: 1, createdAt: t0.addingTimeInterval(-Double(back) * 86_400)))
        }
        let week = try store.summaryUsage(days: 7, timeZone: utc, now: t0)
        #expect(week["claude"]?.screenshots == 2)
        #expect(try store.summaryUsage(days: 1, timeZone: utc, now: t0)["claude"]?.screenshots == 1)
    }

    @Test("summaries per local day and provider: dollars from every call, the rest from successful ones (C4)")
    func providerDays() throws {
        let db = try Database.inMemory()
        let store = LLMCallStore(db)
        try store.insert(LLMCall(
            provider: "claude", model: "m", purpose: .describe, promptTokens: 5_000, outputTokens: 400,
            frames: 2, createdAt: t0))
        try store.insert(LLMCall(
            provider: "gemini", model: "m", purpose: .describe, promptTokens: 1_600, outputTokens: 90,
            thoughtTokens: 6, costUsd: 0.0008, frames: 1, createdAt: t0.addingTimeInterval(-86_400)))
        try store.insert(LLMCall(
            provider: "gemini", model: "m", purpose: .describe, costUsd: 0.0001, error: "bad answer",
            frames: 1, createdAt: t0.addingTimeInterval(-86_400)))
        try store.insert(LLMCall(
            provider: "codex", model: "m", purpose: .describe, promptTokens: 9_000, outputTokens: 700,
            thoughtTokens: 300, frames: 3, createdAt: t0))
        let days = try store.providerDays(days: 30, timeZone: utc, now: t0)
        let today = DayBoundaries.dayString(t0, timeZone: utc)
        let yesterday = DayBoundaries.dayString(t0.addingTimeInterval(-86_400), timeZone: utc)
        #expect(days[today]?["claude"] == ProviderUsage(calls: 1, screenshots: 2, promptTokens: 5_000, outputTokens: 400))
        #expect(days[today]?["codex"]?.outputTokens == 700)
        let gemini = days[yesterday]?["gemini"]
        #expect(gemini?.calls == 1)
        #expect(gemini?.screenshots == 1)
        #expect(gemini?.outputTokens == 96)
        #expect(abs((gemini?.costUSD ?? 0) - 0.0009) < 1e-9)
    }

    @Test("naming a day from the days already seen agrees with the formatter, across a clock change (C5)")
    func localDays() throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        // Four days around 1 November 2026, when that day has 25 hours, out of order.
        let start = Date(timeIntervalSince1970: 1_793_318_400)
        var days = LLMCallStore.LocalDays(timeZone: zone)
        for step in 0..<384 {
            let date = start.addingTimeInterval(Double(step * 131 % 384) * 900)
            #expect(days.day(of: date) == DayBoundaries.dayString(date, timeZone: zone))
        }
    }

    @Test("Usage has one card per service, whatever the range (UX 39)")
    func services() {
        let week = ["claude": ProviderUsage(calls: 3, screenshots: 9), "codex": ProviderUsage(calls: 1, screenshots: 2)]
        #expect(UsageSummary.services(order: [.claude, .codex, .gemini], week: week, spent: 0) == ["claude", "codex", "gemini"])
        #expect(UsageSummary.services(order: [.claude], week: week, spent: 0) == ["claude", "codex"])
        #expect(UsageSummary.services(order: [.claude], week: week, spent: 0.01) == ["claude", "gemini", "codex"])
        #expect(UsageSummary.services(order: [], week: [:], spent: 0) == ["gemini"])
    }

    @Test("a service's line, its tooltip, and the cost for a key only (UX 39)")
    func serviceLine() {
        let claude = UsageSummary.serviceLine(
            "claude",
            usage: ProviderUsage(calls: 71, screenshots: 412, promptTokens: 391_983, outputTokens: 31_390, cachedTokens: 27_974),
            range: .today, locale: Format.fixed)
        #expect(claude.figures.map(\.text) == ["412 screenshots", "392k sent", "31k returned"])
        #expect(claude.figures[1].value == "392k")
        #expect(claude.empty == nil)
        #expect(claude.tooltip.map(\.label) == ["Sent", "from cache", "Returned"])
        #expect(claude.tooltip[1].value == "28k")
        #expect(claude.spoken == "412 screenshots, 392k sent, 31k returned, 28k from cache")

        let gemini = UsageSummary.serviceLine(
            "gemini", usage: ProviderUsage(calls: 1, screenshots: 1, costUSD: 0.0008, promptTokens: 1_612, outputTokens: 96),
            range: .week, locale: Format.fixed)
        #expect(gemini.figures[0].text == "1 screenshot")
        #expect(gemini.tooltip.map(\.label) == ["Sent", "Returned", "Cost"])
        #expect(gemini.tooltip.last?.value == "$0.0008")

        #expect(UsageSummary.serviceLine("codex", usage: nil, range: .today).empty == "Nothing summarized today")
        #expect(UsageSummary.serviceLine("codex", usage: ProviderUsage(), range: .week).spoken
            == "Nothing summarized in the last 7 days")
    }
}

@Suite("Screenshots set aside while nothing could summarize")
struct UnavailableScreenshotTests {
    @Test("with no way available they wait 72 hours, not 24, and are set aside as unavailable")
    func seventyTwoHours() async throws {
        let db = try Database.inMemory()
        let cost = CostTracker(db: db, config: Config.defaults(), timeZone: utc, now: { t0 })
        let captures = CaptureStore(db)
        let twoDays = Capture(capturedAt: t0.addingTimeInterval(-2 * 86_400), imagePath: "a.jpg", describeStatus: .pending)
        let fourDays = Capture(capturedAt: t0.addingTimeInterval(-4 * 86_400), imagePath: "b.jpg", describeStatus: .pending)
        for capture in [twoDays, fourDays] { try captures.insert(capture) }

        await cost.setStaleReason(.unavailable)
        #expect(try await cost.markStalePending() == 1)
        #expect(try captures.fetch(id: twoDays.id)?.describeStatus == .pending)
        let aside = try captures.fetch(id: fourDays.id)
        #expect(aside?.describeStatus == .skipped)
        #expect(aside?.skipReason == .unavailable)
    }

    @Test("they go back in the queue while the screenshot is on disk; a budget skip stays")
    func requeue() throws {
        let db = try Database.inMemory()
        let captures = CaptureStore(db)
        let kept = Capture(capturedAt: t0, imagePath: "a.jpg", skipReason: .unavailable, describeStatus: .skipped)
        let gone = Capture(capturedAt: t0, imagePath: nil, skipReason: .unavailable, describeStatus: .skipped)
        let budget = Capture(capturedAt: t0, imagePath: "c.jpg", skipReason: .budget, describeStatus: .skipped)
        for capture in [kept, gone, budget] { try captures.insert(capture) }

        #expect(try captures.requeueUnavailableSkipped() == 1)
        #expect(try captures.fetch(id: kept.id)?.describeStatus == .pending)
        #expect(try captures.fetch(id: gone.id)?.describeStatus == .skipped)
        #expect(try captures.fetch(id: budget.id)?.skipReason == .budget)
    }

    @Test("the reason is budget unless every way in an order with a plan is out of reach")
    func staleReason() {
        let claudeOut = SummaryNotices.Skip(provider: .claude, until: t0.addingTimeInterval(900), kind: .signedOut)
        #expect(SummaryAlerts.staleReason(order: [.claude], skips: [claudeOut], signedOut: [], now: t0) == .unavailable)
        #expect(SummaryAlerts.staleReason(order: [.claude, .gemini], skips: [claudeOut], signedOut: [], now: t0) == .budget)
        #expect(SummaryAlerts.staleReason(order: [.gemini], skips: [], signedOut: [], now: t0) == .budget)
        #expect(SummaryAlerts.staleReason(order: [.claude], skips: [], signedOut: [.claude], now: t0) == .unavailable)
        #expect(SummaryAlerts.staleReason(order: [.claude], skips: [], signedOut: [], now: t0) == .budget)
    }
}

@Suite("Summary alerts")
struct SummaryAlertsTests {
    private func claude(expiresIn: TimeInterval?, login: SubscriptionStatus.Login = .subscription) -> [SubscriptionTool: SubscriptionStatus] {
        [.claude: SubscriptionStatus(
            tool: .claude, executable: "/c", login: login, loginExpiresAt: expiresIn.map { t0.addingTimeInterval($0) })]
    }

    @Test("three days and one day before a sign-in ends, once each; a new sign-in starts over")
    func expiryStages() {
        var memory = SummaryAlerts.Memory()
        let expires = t0.addingTimeInterval(5 * 86_400)
        func run(at now: Date, statuses: [SubscriptionTool: SubscriptionStatus]) -> [SummaryAlerts.Alert] {
            let (alerts, next) = SummaryAlerts.due(
                memory: memory, order: [.claude], statuses: statuses, signedOut: [], waiting: nil, now: now)
            memory = next
            return alerts
        }
        let statuses = [SubscriptionTool.claude: SubscriptionStatus(
            tool: .claude, executable: "/c", login: .subscription, loginExpiresAt: expires)]
        #expect(run(at: t0, statuses: statuses).isEmpty)
        let threeDays = t0.addingTimeInterval(2 * 86_400 + 60)
        #expect(run(at: threeDays, statuses: statuses) == [.signInEnding(.claude, expiresAt: expires)])
        #expect(run(at: threeDays.addingTimeInterval(3600), statuses: statuses).isEmpty)
        let oneDay = t0.addingTimeInterval(4 * 86_400 + 60)
        #expect(run(at: oneDay, statuses: statuses) == [.signInEnding(.claude, expiresAt: expires)])
        #expect(run(at: oneDay.addingTimeInterval(60), statuses: statuses).isEmpty)

        // Signed in again: a new end date, and both warnings are owed again.
        let renewed = expires.addingTimeInterval(2 * 86_400)
        let fresh = [SubscriptionTool.claude: SubscriptionStatus(
            tool: .claude, executable: "/c", login: .subscription, loginExpiresAt: renewed)]
        #expect(run(at: renewed.addingTimeInterval(-2 * 86_400), statuses: fresh)
            == [.signInEnding(.claude, expiresAt: renewed)])
    }

    @Test("a first look inside the last day sends only the one warning")
    func lateFirstLook() {
        let (alerts, memory) = SummaryAlerts.due(
            memory: .init(), order: [.claude], statuses: claude(expiresIn: 3600), signedOut: [], waiting: nil, now: t0)
        #expect(alerts.count == 1)
        let (again, _) = SummaryAlerts.due(
            memory: memory, order: [.claude], statuses: claude(expiresIn: 3600), signedOut: [], waiting: nil,
            now: t0.addingTimeInterval(600))
        #expect(again.isEmpty)
    }

    @Test("signed out once per occurrence, re-armed only by a status check that finds it working")
    func signedOutOnce() {
        var memory = SummaryAlerts.Memory()
        func run(_ signedOut: Set<SubscriptionTool>, _ statuses: [SubscriptionTool: SubscriptionStatus]) -> Int {
            let (alerts, next) = SummaryAlerts.due(
                memory: memory, order: [.claude, .codex], statuses: statuses, signedOut: signedOut, waiting: nil, now: t0)
            memory = next
            return alerts.count
        }
        #expect(run([.codex], [:]) == 1)
        #expect(run([.codex], [:]) == 0)
        // The skip ran out but nothing said it works: still the same occurrence.
        #expect(run([], [:]) == 0)
        #expect(run([.codex], [:]) == 0)
        let working = [SubscriptionTool.codex: SubscriptionStatus(tool: .codex, executable: "/x", login: .subscription)]
        #expect(run([], working) == 0)
        #expect(run([.codex], [:]) == 1)
    }

    @Test("the backlog notifies when it reaches the threshold, and again only after it dropped")
    func backlogLatch() {
        var memory = SummaryAlerts.Memory()
        func run(_ waiting: Int?) -> [SummaryAlerts.Alert] {
            let (alerts, next) = SummaryAlerts.due(
                memory: memory, order: [.claude], statuses: [:], signedOut: [], waiting: waiting, now: t0)
            memory = next
            return alerts
        }
        #expect(run(99).isEmpty)
        #expect(run(100) == [.screenshotsWaiting(100)])
        #expect(run(150).isEmpty)
        #expect(run(nil).isEmpty)
        #expect(run(20).isEmpty)
        #expect(run(120) == [.screenshotsWaiting(120)])
    }

    @Test("a limit that stops summaries notifies once, and again only for the next stop")
    func limitOnce() {
        var memory = SummaryAlerts.Memory()
        let reset = t0.addingTimeInterval(3600)
        let week = t0.addingTimeInterval(3 * 86_400)
        func skip(_ until: Date, known: Bool = true) -> SummaryNotices.Skip {
            .init(provider: .claude, until: until, kind: .usageLimit(resetsAt: known ? until : nil))
        }
        func run(_ skips: [SummaryNotices.Skip], at now: Date, order: [SummaryProvider] = [.claude]) -> [SummaryAlerts.Alert] {
            let (alerts, next) = SummaryAlerts.due(
                memory: memory, order: order, statuses: [:], signedOut: [], waiting: nil, skips: skips, now: now)
            memory = next
            return alerts
        }
        #expect(run([skip(reset)], at: t0, order: [.claude, .gemini]).isEmpty, "something else summarizes")
        #expect(run([skip(reset)], at: t0) == [.limitReached(.init(tool: .claude, until: reset, isHeadroom: false))])
        #expect(run([skip(reset)], at: t0.addingTimeInterval(60)).isEmpty)
        // A relaunch forgets the skip before the reset: still the same stop.
        #expect(run([], at: t0.addingTimeInterval(120)).isEmpty)
        #expect(run([skip(reset)], at: t0.addingTimeInterval(180)).isEmpty)
        // Past the reset, the week's limit is another stop with another time to tell.
        #expect(run([skip(week)], at: reset.addingTimeInterval(5))
            == [.limitReached(.init(tool: .claude, until: week, isHeadroom: false))])
        #expect(run([], at: week.addingTimeInterval(5)).isEmpty)
        #expect(memory.limitUntil == nil)
    }

    @Test("a limit with no reset time is one stop however often the plan is tried again")
    func limitWithoutReset() {
        var memory = SummaryAlerts.Memory()
        var sent = 0
        for quarter in 0..<8 {
            let now = t0.addingTimeInterval(Double(quarter) * 900)
            let skip = SummaryNotices.Skip(
                provider: .claude, until: now.addingTimeInterval(quarter % 2 == 0 ? 900 : -1), kind: .usageLimit(resetsAt: nil))
            let (alerts, next) = SummaryAlerts.due(
                memory: memory, order: [.claude], statuses: [:], signedOut: [], waiting: nil, skips: [skip], now: now)
            memory = next
            sent += alerts.count
        }
        #expect(sent == 1)
    }

    @Test("two plans stopped return when the first of them does, and a signed-out one never does")
    func firstToReturn() {
        let soon = t0.addingTimeInterval(3600), late = t0.addingTimeInterval(86_400)
        let skips: [SummaryNotices.Skip] = [
            .init(provider: .claude, until: late, kind: .headroom(resetsAt: late)),
            .init(provider: .codex, until: soon, kind: .usageLimit(resetsAt: soon)),
        ]
        #expect(SummaryNotices.stopped(order: [.claude, .codex], skips: skips, now: t0)
            == .init(tool: .codex, until: soon, isHeadroom: false))
        #expect(SummaryNotices.stopped(order: [.claude, .codex], skips: skips, signedOut: [.codex], now: t0)
            == .init(tool: .claude, until: late, isHeadroom: true))
        #expect(SummaryNotices.stopped(order: [.claude, .codex, .gemini], skips: skips, now: t0) == nil)
    }

    @Test("the limit's banner says recording goes on and when summaries return")
    func limitBanner() {
        let stop = SummaryNotices.Stop(tool: .claude, until: t0.addingTimeInterval(60), isHeadroom: false)
        let clock = Format.clock(t0.addingTimeInterval(60), timeZone: utc, locale: Format.fixed)
        #expect(NotificationCopy.limitReachedTitle(stop) == "Claude limit reached")
        #expect(NotificationCopy.limitReachedBody(stop, now: t0, timeZone: utc)
            == "Daytrace keeps recording. Summaries catch up on their own after \(clock).")
        let own = SummaryNotices.Stop(tool: .claude, until: t0.addingTimeInterval(60), isHeadroom: true)
        #expect(NotificationCopy.limitReachedTitle(own) == "Claude summaries paused")
        #expect(NotificationCopy.limitReachedBody(own, now: t0, timeZone: utc).contains("for your own work"))
    }

    @Test("a memory written before the limit's banner still decodes")
    func oldMemory() {
        let old = #"{"backlog":true,"expiry":{},"signedOut":["codex"]}"#
        #expect(SummaryAlerts.Memory.decode(old).backlog)
        #expect(SummaryAlerts.Memory.decode(old).signedOut == ["codex"])
    }

    @Test("a plan not in the order says nothing, and its memory is dropped")
    func notInOrder() {
        var memory = SummaryAlerts.Memory()
        memory.signedOut = ["claude"]
        let (alerts, next) = SummaryAlerts.due(
            memory: memory, order: [.gemini], statuses: claude(expiresIn: 3600), signedOut: [.claude], waiting: nil, now: t0)
        #expect(alerts.isEmpty)
        #expect(next.signedOut.isEmpty)
    }

    @Test("the memory survives app_state as JSON, and a garbled value starts clean")
    func memoryRoundTrip() {
        var memory = SummaryAlerts.Memory()
        memory.backlog = true
        memory.signedOut = ["codex"]
        memory.expiry["claude"] = .init(expiresAt: t0, warned: 86_400)
        #expect(SummaryAlerts.Memory.decode(memory.encoded) == memory)
        #expect(SummaryAlerts.Memory.decode("not json") == SummaryAlerts.Memory())
        #expect(SummaryAlerts.Memory.decode(nil) == SummaryAlerts.Memory())
    }

    @Test("an end date that passed is signed out, as is a failed call")
    func signedOutTools() {
        let expired = claude(expiresIn: -60)
        #expect(SummaryAlerts.signedOutTools(order: [.claude], skips: [], statuses: expired, now: t0) == [.claude])
        let skip = SummaryNotices.Skip(provider: .codex, until: t0.addingTimeInterval(900), kind: .signedOut)
        #expect(SummaryAlerts.signedOutTools(order: [.claude, .codex], skips: [skip], statuses: claude(expiresIn: 3600), now: t0)
            == [.codex])
        #expect(SummaryAlerts.summarizing(order: [.claude, .codex], skips: [skip], signedOut: [.codex], now: t0) == .claude)
        #expect(SummaryAlerts.summarizing(order: [.codex], skips: [skip], signedOut: [.codex], now: t0) == nil)
    }

    @Test("ending soon means a plan sign-in inside three days, still ahead")
    func endingSoon() {
        #expect(SummaryAlerts.endingSoon(.claude, statuses: claude(expiresIn: 2 * 86_400), now: t0) != nil)
        #expect(SummaryAlerts.endingSoon(.claude, statuses: claude(expiresIn: 4 * 86_400), now: t0) == nil)
        #expect(SummaryAlerts.endingSoon(.claude, statuses: claude(expiresIn: -1), now: t0) == nil)
        #expect(SummaryAlerts.endingSoon(
            .claude, statuses: claude(expiresIn: 3600, login: .notSubscription(method: "api_key")), now: t0) == nil)
    }

    @Test("a batch still inside its window is never counted as past due")
    func pastDueOutlastsBatches() {
        #expect(SummaryNotices.pastDueAfter > TimeInterval((SummaryBatching.minuteChoices.max() ?? 0) * 60))
    }
}

@Suite("Plan limit copy")
struct PlanLimitCopyTests {
    @Test("the sign-in warning names a weekday, tomorrow or today, never a date")
    func endingBody() {
        let threeDays = NotificationCopy.signInEndingBody(
            .claude, expiresAt: t0.addingTimeInterval(3 * 86_400), now: t0, timeZone: utc)
        #expect(threeDays.contains(Format.weekday(t0.addingTimeInterval(3 * 86_400), timeZone: utc, locale: Format.fixed)))
        #expect(threeDays.contains("claude auth login"))
        #expect(NotificationCopy.signInEndingBody(
            .claude, expiresAt: t0.addingTimeInterval(86_400), now: t0, timeZone: utc).contains("tomorrow"))
    }

    @Test("ran out: names what took over, or says nothing is summarized")
    func endedBody() {
        #expect(NotificationCopy.signInEndedBody(.claude, summarizing: .codex).contains("ChatGPT is summarizing"))
        #expect(NotificationCopy.signInEndedBody(.claude, summarizing: nil).contains("nothing is summarized"))
    }

    @Test("headroom raises the plan notice only when nothing else summarizes")
    func headroomNotice() {
        let skip = SummaryNotices.Skip(
            provider: .claude, until: t0.addingTimeInterval(3600), kind: .headroom(resetsAt: t0.addingTimeInterval(3600)))
        let alone = SummaryNotices.derive(order: [.claude], skips: [skip], now: t0, timeZone: utc)
        #expect(alone[.subscriptionLimit]?.contains("nothing is summarized") == true)
        let covered = SummaryNotices.derive(order: [.claude, .gemini], skips: [skip], now: t0, timeZone: utc)
        #expect(covered[.subscriptionLimit] == nil)
        let row = SummaryNotices.rowProblem(.claude, order: [.claude, .gemini], skips: [skip], now: t0, timeZone: utc)
        #expect(row?.help == .planHeadroom)
        #expect(SummaryNotices.rowProblem(
            .claude, order: [.claude], skips: [skip], now: t0.addingTimeInterval(3601), timeZone: utc) == nil)
    }

    @Test("a clock on the same day, a weekday and a clock on another")
    func clockOrDay() {
        let same = Format.clockOrDay(t0.addingTimeInterval(60), now: t0, timeZone: utc, locale: Format.fixed)
        let later = Format.clockOrDay(t0.addingTimeInterval(2 * 86_400), now: t0, timeZone: utc, locale: Format.fixed)
        #expect(!same.contains(" "))
        #expect(later.hasPrefix(Format.weekday(t0.addingTimeInterval(2 * 86_400), timeZone: utc, locale: Format.fixed)))
        #expect(Format.percent(80) == "80%")
    }

    @Test("the new notice leads to Connections and its own troubleshooting paragraph")
    func endingIssue() {
        #expect(SetupIssue.claudeSignInEnding.action == .openAccountSettings)
        #expect(!SetupIssue.claudeSignInEnding.blocksWork)
        #expect(SetupIssue.claudeSignInEnding.helpLink == .signInEnding)
    }
}
