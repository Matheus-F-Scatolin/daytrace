import Foundation
import Testing
@testable import WorklensCore

/// E8: what the rail's lens says about capture.
@Suite("Reader lens")
struct ReaderLensTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let locale = Locale(identifier: "en_GB")
    /// 00:26:40 UTC: two hours on is 02:26, nowhere near midnight.
    private let now = Date(timeIntervalSince1970: 1_789_000_000)

    private func lens(_ state: SchedulerState) -> ReaderLens {
        ReaderLens.of(state, now: now, timeZone: utc, locale: locale)
    }

    @Test("capturing breathes, and over budget is still capturing")
    func capturing() {
        #expect(lens(.running) == ReaderLens(mode: .capturing))
        #expect(lens(.budgetExceeded) == ReaderLens(mode: .capturing))
        #expect(lens(.running).isLive)
    }

    @Test("idle, locked and asleep rest with the dot still")
    func resting() {
        for state in [SchedulerState.idle, .locked, .asleep] {
            #expect(lens(state).mode == .resting)
            #expect(lens(state).isLive)
            #expect(lens(state).caption.isEmpty)
        }
    }

    @Test("stopped and no permission are off, with a word under the lens")
    func off() {
        #expect(lens(.stopped) == ReaderLens(mode: .off, caption: ["Stopped"]))
        #expect(lens(.permissionMissing) == ReaderLens(mode: .off, caption: ["Not capturing"]))
        #expect(!lens(.stopped).isLive)
    }

    @Test("a pause says until when, in the menu's four answers")
    func paused() throws {
        #expect(lens(.paused(until: nil)).caption == ["Paused", "until you resume"])
        #expect(lens(.paused(until: now.addingTimeInterval(15 * 60))).caption == ["Paused", "15 minutes left"])
        #expect(lens(.paused(until: now.addingTimeInterval(30))).caption == ["Paused", "1 minute left"])

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let midnight = try #require(calendar.nextDate(
            after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime
        ))
        #expect(lens(.paused(until: midnight)).caption == ["Paused", "until tomorrow"])

        let later = now.addingTimeInterval(2 * 3600)
        let clock = Format.clock(later, timeZone: utc, locale: locale)
        #expect(lens(.paused(until: later)).caption == ["Paused", "until \(clock)"])
        #expect(lens(.paused(until: later)).mode == .paused)
        #expect(!lens(.paused(until: later)).isLive)
    }
}
