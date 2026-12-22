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
            thresholdPercent: 80, now: now, timeZone: utc))
        #expect(meter.windows.map(\.label) == ["5-hour window", "This week"])
        #expect(meter.windows.map(\.value) == ["34%", "61%"])
        #expect(meter.windows[0].resetLine == "Resets at 15:40")
        #expect(meter.windows[1].resetLine == "Resets Friday 15:10")
        #expect(meter.windows.allSatisfy { !$0.atThreshold && $0.note == nil })
        #expect(meter.threshold == 0.8)
        #expect(meter.footnote == "Counts all your Claude use, not only Daytrace's. As of 14:02.")
    }

    @Test("a window at the tick says Daytrace is leaving the rest to you, unless the strip says it")
    func atThreshold() throws {
        let windows = [ClaudePlanReading.Window(name: "five_hour", utilization: 0.82, resetsAt: now.addingTimeInterval(3600))]
        let meter = try #require(PlanMeter.claude(reading(windows), thresholdPercent: 80, now: now, timeZone: utc))
        #expect(meter.windows[0].atThreshold)
        #expect(meter.windows[0].note == "Daytrace is leaving the rest to you")
        let quiet = try #require(PlanMeter.claude(reading(windows), thresholdPercent: 80, sayWhy: false, now: now, timeZone: utc))
        #expect(quiet.windows[0].atThreshold)
        #expect(quiet.windows[0].note == nil)
        let full = try #require(PlanMeter.claude(reading(windows), thresholdPercent: 100, now: now, timeZone: utc))
        #expect(full.threshold == nil, "at 100% nothing is held back, so there is no tick")
        #expect(!full.windows[0].atThreshold)
    }

    @Test("a window past its reset is a stale reading, never 0%")
    func stale() throws {
        let meter = try #require(PlanMeter.claude(
            reading([.init(name: "five_hour", utilization: 0.9, resetsAt: now.addingTimeInterval(-60))]),
            thresholdPercent: 80, now: now, timeZone: utc))
        let window = meter.windows[0]
        #expect(window.stale)
        #expect(window.value == "No reading")
        #expect(window.fraction == 0)
        #expect(!window.atThreshold)
        #expect(window.resetLine == "Reset at 14:01; the next summary brings a new reading")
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
        let meter = try #require(PlanMeter.claude(stored, thresholdPercent: 80, now: now, timeZone: utc))
        #expect(meter.windows.map(\.label).suffix(2) == ["Another limit", "This week, Opus"])
        #expect(meter.windows.last?.resetLine == "")
    }

    @Test("no reading, no meter")
    func noReading() {
        #expect(PlanMeter.claude(nil, thresholdPercent: 80, now: now) == nil)
        #expect(PlanMeter.claude(reading([]), thresholdPercent: 80, now: now) == nil)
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

@Suite("Plan threshold handle (C5)")
struct PlanThresholdTests {
    @Test("a click on the knob moves nothing, even between two stops; a drag keeps its offset (UX 60)")
    func heldKnob() {
        // 73 from the file, on a strip 600 wide: its knob is at 438, pressed 4 to the right.
        #expect(PlanThreshold.held(x: 442, offset: 4, width: 600, moved: false) == nil)
        #expect(PlanThreshold.held(x: 442, offset: 4, width: 600, moved: true) == 73)
        #expect(PlanThreshold.held(x: 0, offset: 4, width: 600, moved: true) == 50)
        #expect(PlanThreshold.held(x: 900, offset: 4, width: 600, moved: true) == 100)
        #expect(PlanThreshold.held(x: 442, offset: 4, width: 0, moved: true) == nil)
    }

    @Test("a press holds the knob, picks a stop, or does nothing (UX 60)")
    func press() {
        // The strip as the card draws it: 600 wide, the knob's centre at 32, ticks from 24 down.
        func press(_ x: Double, _ y: Double, value: Int = 80) -> PlanThreshold.Press {
            PlanThreshold.press(x: x, y: y, width: 600, value: value, knobY: 32, stopsY: 24)
        }
        #expect(press(486, 34) == .grab(offset: 6))
        #expect(press(470, 26) == .grab(offset: -10))
        // On 60's number, and just inside its reach.
        #expect(press(360, 48) == .go(60))
        #expect(press(374, 24) == .go(60))
        // Between stops, over the label, left of the first stop, and the stop it is on already.
        #expect(press(390, 48) == .nothing)
        #expect(press(360, 12) == .nothing)
        #expect(press(20, 40) == .nothing)
        #expect(press(480, 50) == .nothing)
        #expect(PlanThreshold.press(x: 0, y: 32, width: 0, value: 80, knobY: 32, stopsY: 24) == .nothing)
    }

    @Test("the knob, its words and the 100 stay on the track, over one another (C12)")
    func insideTheTrack() {
        #expect(PlanThreshold.position(80, width: 600) == 480)
        #expect(PlanThreshold.position(100, width: 600) == 592)
        // Centred where there is room, against the end where there is not.
        #expect(PlanThreshold.labelStart(center: 480, labelWidth: 80, width: 600) == 440)
        #expect(PlanThreshold.labelStart(center: 592, labelWidth: 80, width: 600) == 520)
        #expect(PlanThreshold.labelStart(center: 10, labelWidth: 80, width: 600) == 0)
        // Taken hold of where it is drawn, and it stays under the pointer from there.
        let press = PlanThreshold.press(x: 580, y: 32, width: 600, value: 100, knobY: 32, stopsY: 24)
        #expect(press == .grab(offset: -12))
        #expect(PlanThreshold.held(x: 568, offset: -12, width: 600, moved: true).map { PlanThreshold.position($0, width: 600) } == 580)
    }

    @Test("a position along the meter snaps to the nearest stop, never below 50 or above 100")
    func snaps() {
        #expect(PlanThreshold.snap(0) == 50)
        #expect(PlanThreshold.snap(54.9) == 50)
        #expect(PlanThreshold.snap(55.1) == 60)
        #expect(PlanThreshold.snap(83) == 80)
        #expect(PlanThreshold.snap(97) == 100)
        #expect(PlanThreshold.snap(140) == 100)
        #expect(PlanThreshold.snap(.nan) == PlanHeadroom.defaultPercent)
        #expect(PlanThreshold.stops == PlanHeadroom.choices(current: 80))
    }

    @Test("a key moves one stop, stays put at either end, and leaves a value between stops for the next one")
    func steps() {
        #expect(PlanThreshold.step(from: 80, by: 1) == 90)
        #expect(PlanThreshold.step(from: 80, by: -1) == 70)
        #expect(PlanThreshold.step(from: 100, by: 1) == 100)
        #expect(PlanThreshold.step(from: 50, by: -1) == 50)
        #expect(PlanThreshold.step(from: 75, by: 1) == 80)
        #expect(PlanThreshold.step(from: 75, by: -1) == 70)
        #expect(PlanThreshold.step(from: 30, by: -1) == 50)
        #expect(PlanThreshold.step(from: 60, by: 2) == 80)
        #expect(PlanThreshold.step(from: 60, by: 0) == 60)
    }

    @Test("the handle and the sentence under the windows")
    func words() {
        #expect(PlanThreshold.handleLabel(80) == "Up to 80%")
        #expect(PlanThreshold.caption(80) == "Daytrace uses the 5-hour window and this week's up to 80%; the other 20% of each is left for your own work.")
        #expect(PlanThreshold.caption(100) == "Daytrace uses the 5-hour window and this week's until your plan says one is at its limit.")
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
