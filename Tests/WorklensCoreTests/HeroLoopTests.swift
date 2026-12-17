import Foundation
import Testing

@testable import WorklensCore

/// The README hero's timeline (I3): `render-demo` draws every frame from it, so the loop has to
/// start and end on the same picture and every curve has to land where the app's does.
@Suite("README hero loop (I3)")
struct HeroLoopTests {
    @Test("the loop is 9.2 seconds at 25 frames a second")
    func length() {
        #expect(HeroLoop.frameCount == 230)
    }

    @Test("it opens on a flat Today, crossfades back into one and ends on the picture it opened on")
    func seamless() {
        let first = HeroLoop.frame(0)
        #expect(first == HeroLoop.Frame(scene: .today, elapsed: 0, pinned: false, crossfade: nil))
        #expect(HeroLoop.barRise(index: 0, elapsed: first.elapsed) == 0)
        // The way back is a crossfade into that flat Today…
        let back = HeroLoop.frame(at: HeroLoop.toTodayAt + 0.1)
        #expect(back.scene == .today && back.elapsed == 0)
        #expect((back.crossfade ?? 0) > 0 && (back.crossfade ?? 1) < 1)
        // …which has settled by the last frame, so the next turn starts where this one ends.
        #expect(HeroLoop.frame(HeroLoop.frameCount - 1) == first)
        #expect(HeroLoop.frame(HeroLoop.frameCount) == first)
    }

    @Test("Today, then its bar opened up, then Weeks, then its block opened up")
    func order() {
        let frames = (0..<HeroLoop.frameCount).map(HeroLoop.frame)
        var stages: [String] = []
        for frame in frames {
            let stage = "\(frame.scene)\(frame.pinned ? "+pin" : "")"
            if stages.last != stage { stages.append(stage) }
        }
        #expect(stages == ["today", "today+pin", "weeks", "weeks+pin", "weeks", "today"])
    }

    @Test("every bar has risen before the tooltip opens")
    func risenBeforePin() {
        let pin = HeroLoop.frame(at: HeroLoop.todayPinAt)
        #expect(pin.pinned)
        for index in 0..<6 {
            #expect(HeroLoop.barRise(index: index, elapsed: pin.elapsed) == 1)
        }
    }

    @Test("every block has filled in before one opens up")
    func filledBeforePin() {
        let pin = HeroLoop.frame(at: HeroLoop.weeksPinAt)
        #expect(pin.pinned)
        #expect(HeroLoop.blockFill(column: 6, block: 8, elapsed: pin.elapsed) > 0.99)
    }

    @Test("the bars rise on the Today page's curve, one after another")
    func rise() {
        #expect(HeroLoop.barRise(index: 0, elapsed: 0.25) > 0.8)
        #expect(HeroLoop.barRise(index: 1, elapsed: 0.09) == 0)
        #expect(HeroLoop.barRise(index: 2, elapsed: 0.25) < HeroLoop.barRise(index: 1, elapsed: 0.25))
        // Monotonic, and never past the top.
        var last = 0.0
        for step in 0...60 {
            let value = HeroLoop.barRise(index: 0, elapsed: Double(step) / 100)
            #expect(value >= last && value <= 1)
            last = value
        }
    }

    @Test("a cubic bezier hits its ends and the linear one is the identity")
    func bezier() {
        let linear = CubicBezier(x1: 1.0 / 3, y1: 1.0 / 3, x2: 2.0 / 3, y2: 2.0 / 3)
        for x in [0.1, 0.25, 0.5, 0.9] {
            #expect(abs(linear.value(at: x) - x) < 1e-6)
        }
        #expect(HeroLoop.riseCurve.value(at: -1) == 0)
        #expect(HeroLoop.riseCurve.value(at: 2) == 1)
    }

    @Test("the entrance curve is the entrance token's spring: no overshoot, all but settled in 0.4 s")
    func entrance() {
        #expect(HeroLoop.entrance(0) == 0)
        #expect(HeroLoop.entrance(0.4) > 0.98)
        #expect(HeroLoop.entrance(0.5) > 0.99)
        var last = 0.0
        for step in 0...80 {
            let value = HeroLoop.entrance(Double(step) / 100)
            #expect(value >= last && value <= 1)
            last = value
        }
    }

    @Test("the block that opens up is the day's longest, the earliest of equals")
    func pinnedBlock() {
        func block(_ start: Double, _ end: Double, _ name: String) -> WeekCalendar.Block {
            WeekCalendar.Block(category: .app(name), start: start, end: end, apps: [])
        }
        let monday = WeekCalendar.Day(
            day: "2026-10-05", label: "Mon 5", activeMinutes: 400, isToday: false,
            blocks: [block(540, 570, "Claude Desktop"), block(570, 660, "Claude Desktop"),
                     block(900, 990, "Web browser"), block(660, 690, "Codex")],
            meetings: [], nowMinute: nil
        )
        let week = WeekCalendar.Week(monday: "2026-10-05", title: "", line: "", top: [], days: [monday])
        let chosen = HeroLoop.pinnedBlock(in: week, day: "2026-10-05")
        #expect(chosen?.start == 570)
        #expect(HeroLoop.pinnedBlock(in: week, day: "2026-10-06") == nil)
    }
}
