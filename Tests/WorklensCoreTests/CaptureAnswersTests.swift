import Foundation
import Testing
@testable import WorklensCore

@Suite("Pausing and capturing from the menu")
struct CaptureAnswersTests {
    private let utc = TimeZone(identifier: "UTC")!
    /// 2026-09-10 00:26:40 UTC.
    private let now = Date(timeIntervalSince1970: 1_789_000_000)

    private func offered(_ state: SchedulerState, at date: Date? = nil) -> [PauseChoice] {
        PauseChoice.offered(while: state, now: date ?? now, timeZone: utc)
    }

    @Test("capturing offers every pause")
    func capturingOffersAll() {
        #expect(offered(.running) == PauseChoice.allCases)
        #expect(offered(.idle) == PauseChoice.allCases)
    }

    @Test("while paused only a pause that ends later is offered")
    func onlyLonger() {
        #expect(offered(.paused(until: now.addingTimeInterval(50 * 60))) == [.oneHour, .untilTomorrow, .untilResumed])
        #expect(offered(.paused(until: now.addingTimeInterval(5 * 60))) == PauseChoice.allCases)
        #expect(offered(.paused(until: now.addingTimeInterval(3 * 3600))) == [.untilTomorrow, .untilResumed])
        #expect(offered(.paused(until: nil)).isEmpty)
    }

    @Test("a few seconds more is not longer")
    func justChosen() {
        let until = now.addingTimeInterval(15 * 60)
        #expect(!offered(.paused(until: until), at: now.addingTimeInterval(5)).contains(.fifteenMinutes))
    }

    @Test("paused until tomorrow leaves only Until I resume, until midnight is near")
    func untilTomorrow() throws {
        let midnight = try #require(PauseChoice.untilTomorrow.end(from: now, timeZone: utc))
        #expect(MenuModel.isMidnight(midnight, timeZone: utc))
        #expect(offered(.paused(until: midnight)) == [.untilResumed])
        #expect(offered(.paused(until: midnight), at: midnight.addingTimeInterval(-1200)) == [.oneHour, .untilResumed])
    }

    @Test("a skipped Capture now says why, and one that worked says nothing")
    func captureNow() throws {
        #expect(MenuModel.captureNowHUD(.describedPending) == nil)
        #expect(MenuModel.captureNowHUD(.budgetSkipped) == nil)
        let error = try #require(MenuModel.captureNowHUD(.error))
        #expect(error == (.warning, "Couldn't capture"))
        let unchanged = try #require(MenuModel.captureNowHUD(.unchanged))
        #expect(unchanged == (.info, "Nothing new on this screen"))
        let blocked = try #require(MenuModel.captureNowHUD(.blocked))
        #expect(blocked == (.info, "Not captured: on your never-capture list"))
        for decision in [TickDecision.locked, .noText, .hostUnknown, .noWindow, .focusChanged, .idle, .paused, .tooSoon] {
            let line = try #require(MenuModel.captureNowHUD(decision))
            #expect(line.glyph == .info)
            #expect(line.text.count <= 42)
        }
    }

    @Test("the lens says what a click does")
    func lensClick() {
        let british = Locale(identifier: "en_GB")
        func click(_ row: MenuModel.CaptureRow, _ state: SchedulerState) -> [String?] {
            let click = ReaderLens.click(row, state, timeZone: utc, locale: british)
            return [click.title, click.until]
        }
        #expect(click(.pause, .running) == ["Pause", nil])
        #expect(click(.start, .stopped) == ["Start", nil])
        #expect(click(.resume, .paused(until: nil)) == ["Resume", nil])
        #expect(click(.resume, .paused(until: now.addingTimeInterval(1200))) == ["Resume", "until 00:46"])
        #expect(click(.resume, .paused(until: now.addingTimeInterval(86_400 - 1600))) == ["Resume", "until tomorrow"])
    }
}
