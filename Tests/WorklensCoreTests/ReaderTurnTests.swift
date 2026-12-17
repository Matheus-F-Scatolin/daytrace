import Foundation
import Testing

@testable import WorklensCore

/// E1: which way a turned page slides, and the reader's motion numbers.
@Suite("Reader turns (E1)")
struct ReaderTurnTests {
    @Test("an older day or week is a turn to the ‹ side, a newer one to the › side")
    func direction() {
        #expect(ReaderTurn.between(.day("2026-12-16"), .day("2026-12-15")) == .older)
        #expect(ReaderTurn.between(.day("2026-12-15"), .day("2026-12-16")) == .newer)
        #expect(ReaderTurn.between(.week("2026-12-14"), .week("2026-12-07")) == .older)
        #expect(ReaderTurn.between(.week("2026-12-07"), .week("2026-12-14")) == .newer)
        // Across a month and a year: the strings still sort by date.
        #expect(ReaderTurn.between("2027-01-01", "2026-12-31") == .older)
    }

    @Test("the same page, a first page or a day turning into a week does not slide")
    func noTurn() {
        #expect(ReaderTurn.between(.day("2026-12-16"), .day("2026-12-16")) == .none)
        #expect(ReaderTurn.between(nil, .day("2026-12-16")) == .none)
        #expect(ReaderTurn.between(.day("2026-12-16"), nil) == .none)
        #expect(ReaderTurn.between(.day("2026-12-16"), .week("2026-12-14")) == .none)
        // A title with no page yet does not slide its first day in.
        #expect(ReaderTurn.between("", "2026-12-16") == .none)
        #expect(ReaderTurn.between("2026-12-16", "") == .none)
        #expect(ReaderTurn.none.sign == 0)
    }

    @Test("an older page arrives from the leading side")
    func sign() {
        #expect(ReaderTurn.older.sign == 1)
        #expect(ReaderTurn.newer.sign == -1)
    }

    @Test("the bars' spring barely overshoots, and every turn is short")
    func numbers() {
        #expect(ReaderMotion.barMorph.overshoot < 0.01)
        for duration in [
            ReaderMotion.titleDuration, ReaderMotion.weekDuration, ReaderMotion.barColourFade,
            ReaderMotion.pageOut, ReaderMotion.turningDelay,
        ] {
            #expect(duration > 0 && duration <= 0.25)
        }
        // A page out is quicker than the shared crossfade that stands in for every motion.
        #expect(ReaderMotion.pageOut < MotionToken.reducedDuration)
        #expect(ReaderMotion.weekSlide < ReaderMotion.titleSlide)
    }
}
