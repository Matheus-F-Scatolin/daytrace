import Foundation
import Testing
@testable import WorklensCore

@Suite("Usage plan meter (C1)")
struct PlanMeterTests {
    private let utc = TimeZone(identifier: "UTC")!
    /// Thursday 17 December 2026, 14:02 UTC.
    private let now = Date(timeIntervalSince1970: 1_797_516_120)

    private func reading(_ windows: [ClaudePlanReading.Window]) -> ClaudePlanReading {
        ClaudePlanReading(windows: windows, observedAt: now)
    }

    @Test("two windows with their percentage, reset clock, and the footnote")
    func windows() throws {
        let meter = try #require(PlanMeter.claude(
            reading([
                .init(name: "five_hour", utilization: 0.34, resetsAt: now.addingTimeInterval(98 * 60)),
                .init(name: "seven_day", utilization: 0.61, resetsAt: now.addingTimeInterval(86_400 + 68 * 60)),
            ]),
            stops: PlanStops(), now: now, timeZone: utc))
        #expect(meter.windows.map(\.label) == ["5-hour window", "This week"])
        #expect(meter.windows.map(\.value) == ["34% used", "61% used"])
        #expect(meter.windows[0].resetLine == "Resets at 15:40")
        #expect(meter.windows[1].resetLine == "Resets Friday 15:10")
        #expect(meter.windows.allSatisfy { !$0.atStop && $0.threshold == 0.8 })
        #expect(meter.windows.map(\.setting) == [.fiveHour, .week])
        #expect(meter.windows[0].line == "Resets at 15:40. Past 80%, summaries wait until then.")
        #expect(meter.footnote == "Counts all your Claude use, not only Daytrace's. As of 14:02.")
    }

    @Test("the line under a bar says what happens at its own stop, before it and at it")
    func atStop() throws {
        func window(_ used: Double, _ stop: PlanStop, next: SummaryProvider? = nil, sayWhy: Bool = true) throws -> PlanMeter.Window {
            let windows = [ClaudePlanReading.Window(name: "five_hour", utilization: used, resetsAt: now.addingTimeInterval(3600))]
            let meter = PlanMeter.claude(
                reading(windows), stops: PlanStops(fiveHour: stop, week: .at(50)), next: next, sayWhy: sayWhy, now: now, timeZone: utc)
            return try #require(meter?.windows.first)
        }
        #expect(try window(0.6, .at(80), next: .codex).line == "Resets at 15:02. Past 80%, ChatGPT summarizes until then.")
        let at = try window(0.82, .at(80))
        #expect(at.atStop)
        #expect(at.line == "Resets at 15:02. Summaries wait until then.")
        #expect(try window(0.82, .at(80), next: .gemini).line == "Resets at 15:02. Gemini summarizes until then.")
        #expect(try window(0.82, .at(80), sayWhy: false).line == "Resets at 15:02")

        let end = try window(0.82, .at(100))
        #expect(!end.atStop && end.threshold == nil, "nothing is left out of the bar at 100%")
        #expect(end.line == "Resets at 15:02. At 100%, summaries wait until then.")
        #expect(try window(1, .at(100)).atStop)
        let never = try window(1, .never)
        #expect(!never.atStop && never.threshold == nil)
        #expect(never.line == "Resets at 15:02. Daytrace never stops by itself.")
    }

    @Test("a window past its reset is a stale reading, never 0%")
    func stale() throws {
        let meter = try #require(PlanMeter.claude(
            reading([.init(name: "five_hour", utilization: 0.9, resetsAt: now.addingTimeInterval(-60))]),
            stops: PlanStops(), now: now, timeZone: utc))
        let window = meter.windows[0]
        #expect(window.stale)
        #expect(window.value == "No reading")
        #expect(window.fraction == 0)
        #expect(!window.atStop)
        #expect(window.resetLine == "Reset at 14:01; the next summary brings a new reading")
    }

    @Test("a cap on a model that does not summarize is left out")
    func otherModel() throws {
        let stored = reading([
            .init(name: "five_hour", utilization: 0.3, resetsAt: nil),
            .init(name: "seven_day", utilization: 0.2, resetsAt: nil),
            .init(name: "seven_day_fable", utilization: 0.33, resetsAt: nil),
        ])
        func names(_ model: String?) -> [String]? {
            PlanMeter.claude(stored, model: model, stops: PlanStops(), now: now, timeZone: utc)?.windows.map(\.id)
        }
        #expect(names("sonnet") == ["five_hour", "seven_day"])
        #expect(names(nil) == ["five_hour", "seven_day"])
        #expect(names("fable") == ["five_hour", "seven_day", "seven_day_fable"])
        // Nothing left to draw: the card says a reading is still to come.
        let only = reading([.init(name: "seven_day_fable", utilization: 0.33, resetsAt: nil)])
        #expect(PlanMeter.claude(only, model: "sonnet", stops: PlanStops(), now: now) == nil)
    }

    @Test("other windows are labelled, not dropped, and sort after the known two")
    func unknownWindow() throws {
        let limits = ClaudeRateLimits(status: "allowed", windows: [
            "seven_day_opus": .init(utilization: 0.1, resetsAt: nil, status: nil),
            "seven_day": .init(utilization: 0.2, resetsAt: nil, status: nil),
            "monthly": .init(utilization: 0.4, resetsAt: nil, status: nil),
            "five_hour": .init(utilization: 0.3, resetsAt: nil, status: nil),
        ])
        let stored = ClaudePlanReading(limits, observedAt: now)
        #expect(stored.windows.map(\.name) == ["five_hour", "seven_day", "monthly", "seven_day_opus"])
        let meter = try #require(PlanMeter.claude(
            stored, model: "opus", stops: PlanStops(), now: now, timeZone: utc))
        #expect(meter.windows.map(\.label).suffix(2) == ["Another limit", "This week, Opus"])
        #expect(meter.windows.last?.line == "")
        #expect(meter.windows.map(\.setting) == [.fiveHour, .week, nil, nil])
    }

    @Test("no reading, no meter")
    func noReading() {
        #expect(PlanMeter.claude(nil, stops: PlanStops(), now: now) == nil)
        #expect(PlanMeter.claude(reading([]), stops: PlanStops(), now: now) == nil)
    }

    @Test("the reading survives a round trip through app_state")
    func persisted() throws {
        let db = try Database.inMemory()
        let store = AppStateStore(db)
        #expect(ClaudePlanReading.load(from: store) == nil)
        let kept = reading([.init(name: "five_hour", utilization: 0.34, resetsAt: now.addingTimeInterval(600))])
        try kept.save(in: store)
        #expect(ClaudePlanReading.load(from: store) == kept)
        #expect(try store.get(ClaudePlanReading.stateKey) != nil)
    }
}

@Suite("Usage plan status strip (C6)")
struct PlanStripTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let now = Date(timeIntervalSince1970: 1_797_516_120)

    @Test("headroom and the plan's limit get a strip with Connections' own words; a sign-in does not")
    func strip() throws {
        let until = now.addingTimeInterval(98 * 60)
        let headroom = SummaryNotices.rowProblem(
            .claude, order: [.claude, .codex],
            skips: [.init(provider: .claude, until: until, kind: .headroom(resetsAt: until))],
            now: now, timeZone: utc)
        let room = try #require(PlanMeter.strip(headroom))
        #expect(room.kind == .headroom)
        #expect(room.help == .planHeadroom)
        #expect(room.text == "Daytrace is leaving the rest of your Claude plan for your own work; ChatGPT is summarizing until 15:40.")

        let limit = SummaryNotices.rowProblem(
            .claude, order: [.claude, .codex],
            skips: [.init(provider: .claude, until: until, kind: .usageLimit(resetsAt: until))],
            now: now, timeZone: utc)
        let full = try #require(PlanMeter.strip(limit))
        #expect(full.kind == .limit)
        #expect(full.text == "Your Claude plan hit its limit; ChatGPT is summarizing until 15:40.")

        let signedOut = SummaryNotices.rowProblem(
            .claude, order: [.claude, .codex],
            skips: [.init(provider: .claude, until: until, kind: .signedOut)],
            now: now, timeZone: utc)
        #expect(signedOut != nil)
        #expect(PlanMeter.strip(signedOut) == nil)
    }

    @Test("the strip goes once the window resets")
    func goesAtReset() {
        let until = now.addingTimeInterval(-1)
        let problem = SummaryNotices.rowProblem(
            .claude, order: [.claude, .codex],
            skips: [.init(provider: .claude, until: until, kind: .headroom(resetsAt: until))],
            now: now, timeZone: utc)
        #expect(PlanMeter.strip(problem) == nil)
    }
}

@Suite("ChatGPT plan card (C7)")
struct CodexPlanCardTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let now = Date(timeIntervalSince1970: 1_797_516_120)

    @Test("no limit, no line: the card says the fill is not shared")
    func notShared() {
        #expect(PlanMeter.codexLimitLine(skips: [], now: now, timeZone: utc) == nil)
        #expect(PlanMeter.codexNotShared
            == "ChatGPT doesn't share how full your plan is")
        #expect(!PlanMeter.codexNotShared.contains("%"))
    }

    @Test("at its limit with no reset time, the chain's quarter hour, counted down")
    func limitWithoutReset() {
        let skips = [SummaryNotices.Skip(
            provider: .codex, until: now.addingTimeInterval(DescriberChain.skipFor), kind: .usageLimit(resetsAt: nil))]
        #expect(PlanMeter.codexLimitLine(skips: skips, now: now, timeZone: utc)
            == "At its limit; Daytrace tries again in 15 minutes.")
        #expect(PlanMeter.codexLimitLine(skips: skips, now: now.addingTimeInterval(14 * 60 + 30), timeZone: utc)
            == "At its limit; Daytrace tries again in 1 minute.")
        #expect(PlanMeter.codexLimitLine(skips: skips, now: now.addingTimeInterval(DescriberChain.skipFor), timeZone: utc) == nil)
    }

    @Test("at its limit with a reset time, the clock; other skips and other providers say nothing")
    func limitWithReset() {
        let until = now.addingTimeInterval(98 * 60)
        let skips = [SummaryNotices.Skip(provider: .codex, until: until, kind: .usageLimit(resetsAt: until))]
        #expect(PlanMeter.codexLimitLine(skips: skips, now: now, timeZone: utc)
            == "At its limit; Daytrace tries again at 15:40.")
        let signedOut = [SummaryNotices.Skip(provider: .codex, until: until, kind: .signedOut)]
        #expect(PlanMeter.codexLimitLine(skips: signedOut, now: now, timeZone: utc) == nil)
        let claude = [SummaryNotices.Skip(provider: .claude, until: until, kind: .usageLimit(resetsAt: until))]
        #expect(PlanMeter.codexLimitLine(skips: claude, now: now, timeZone: utc) == nil)
    }

    @Test("token counts at a glance")
    func tokens() {
        #expect(Format.tokens(-3) == "0")
        #expect(Format.tokens(940) == "940")
        #expect(Format.tokens(1_000) == "1k")
        #expect(Format.tokens(2_874) == "2.9k")
        #expect(Format.tokens(9_999) == "10k")
        #expect(Format.tokens(391_983) == "392k")
        #expect(Format.tokens(999_499) == "999k")
        #expect(Format.tokens(999_500) == "1M")
        #expect(Format.tokens(1_240_000) == "1.2M")
        #expect(Format.tokens(12_400_000) == "12M")
        #expect(Format.tokens(2_874, locale: Locale(identifier: "pt_BR")) == "2,9k")
    }
}

@Suite("Plan bar handle")
struct PlanThresholdTests {
    /// A press on a bar 600 wide, moved through `path`, and let go.
    private func release(_ stop: PlanStop, at x: Double, through path: [Double] = []) -> PlanStop {
        var press = PlanHandlePress(x: x, width: 600, stop: stop)
        for x in path { press.move(x: x, width: 600) }
        return press.released
    }

    @Test("a click on the handle changes nothing, except at 100%, where it switches no stop on and off")
    func click() {
        #expect(release(.at(80), at: 484) == .at(80))
        #expect(release(.at(73), at: 438) == .at(73), "a value between stops stays")
        #expect(release(.at(100), at: 592) == .never)
        #expect(release(.never, at: 592) == .at(100))
        #expect(release(.at(100), at: 592, through: [593, 591]) == .never, "a hand that shakes still clicks")
    }

    @Test("a click elsewhere on the bar brings the handle to the nearest stop, and 100% is a stop there")
    func bar() {
        #expect(release(.at(80), at: 365) == .at(60))
        #expect(release(.at(80), at: 20) == .at(50))
        #expect(release(.at(80), at: 598) == .at(100))
        #expect(release(.never, at: 480) == .at(80))
    }

    @Test("a drag goes through the stops from where the handle was taken, and can come back")
    func drag() {
        #expect(release(.at(80), at: 486, through: [430, 366]) == .at(60))
        #expect(release(.at(80), at: 480, through: [540, 599]) == .at(100))
        #expect(release(.at(80), at: 480, through: [420, 480]) == .at(80))
        #expect(release(.never, at: 592, through: [580, 540]) == .at(90))
        #expect(release(.never, at: 592, through: [586]) == .never, "a drag that stays at the end keeps it")
        #expect(release(.at(100), at: 592, through: [540, 592]) == .at(100))
        var press = PlanHandlePress(x: 480, width: 600, stop: .at(80))
        press.move(x: 360, width: 600)
        #expect(press.stop == .at(60) && press.start == .at(80))
        press.move(x: 100, width: 0)
        #expect(press.stop == .at(60))
    }

    @Test("a position along the bar snaps to the nearest stop, and the handle stays on the bar")
    func snaps() {
        #expect(PlanThreshold.snap(0) == 50)
        #expect(PlanThreshold.snap(54.9) == 50)
        #expect(PlanThreshold.snap(55.1) == 60)
        #expect(PlanThreshold.snap(140) == 100)
        #expect(PlanThreshold.snap(.nan) == 80)
        #expect(PlanThreshold.position(80, width: 600) == 480)
        #expect(PlanThreshold.position(100, width: 600) == 592)
    }

    @Test("a key moves one stop, with no stop after 100%, and stays put at either end")
    func steps() {
        #expect(PlanThreshold.step(from: .at(80), by: 1) == .at(90))
        #expect(PlanThreshold.step(from: .at(80), by: -1) == .at(70))
        #expect(PlanThreshold.step(from: .at(100), by: 1) == .never)
        #expect(PlanThreshold.step(from: .never, by: 1) == .never)
        #expect(PlanThreshold.step(from: .never, by: -1) == .at(100))
        #expect(PlanThreshold.step(from: .at(50), by: -1) == .at(50))
        #expect(PlanThreshold.step(from: .at(75), by: 1) == .at(80))
        #expect(PlanThreshold.step(from: .at(75), by: -1) == .at(70))
        #expect(PlanThreshold.step(from: .at(30), by: -1) == .at(50))
        #expect(PlanThreshold.step(from: .at(60), by: 0) == .at(60))
    }

    @Test("the words at the right of the bar's title")
    func words() {
        #expect(PlanThreshold.label(.at(80)) == "Stops at 80%")
        #expect(PlanThreshold.label(.at(100)) == "Stops at 100%")
        #expect(PlanThreshold.label(.never) == "No stop")
    }

    @Test("a kept reading turns back into the windows the describer holds")
    func rateLimits() {
        let reset = Date(timeIntervalSince1970: 1_797_520_000)
        let reading = ClaudePlanReading(
            windows: [.init(name: "five_hour", utilization: 0.85, resetsAt: reset), .init(name: "seven_day", utilization: 0.4, resetsAt: nil)],
            observedAt: Date(timeIntervalSince1970: 1_797_516_000))
        let limits = reading.rateLimits
        #expect(limits.windows["five_hour"]?.utilization == 0.85)
        #expect(limits.windows["five_hour"]?.resetsAt == reset)
        #expect(limits.windows["seven_day"]?.resetsAt == nil)
    }
}
