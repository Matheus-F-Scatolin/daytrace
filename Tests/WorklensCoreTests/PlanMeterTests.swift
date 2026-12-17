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

    @Test("an unknown window is labelled plainly, not dropped, and sorts after the known two")
    func unknownWindow() throws {
        let limits = ClaudeRateLimits(status: "allowed", windows: [
            "seven_day_opus": .init(utilization: 0.1, resetsAt: nil, status: nil),
            "seven_day": .init(utilization: 0.2, resetsAt: nil, status: nil),
            "five_hour": .init(utilization: 0.3, resetsAt: nil, status: nil),
        ])
        let stored = ClaudePlanReading(limits, observedAt: now)
        #expect(stored.windows.map(\.name) == ["five_hour", "seven_day", "seven_day_opus"])
        let meter = try #require(PlanMeter.claude(stored, thresholdPercent: 80, now: now, timeZone: utc))
        #expect(meter.windows.last?.label == "Another limit")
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
