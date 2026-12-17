import Foundation
import Testing

@testable import WorklensCore

/// The motion system's numbers, held to the owner's rule for it (D1): springs that barely
/// overshoot, a press that only shrinks, and a short crossfade under Reduce Motion.
@Suite("Motion tokens (D1)")
struct MotionTokenTests {
    @Test("there are exactly the seven named tokens")
    func sevenTokens() {
        #expect(MotionToken.allCases.map(\.rawValue) == [
            "hover", "press", "select", "layout", "lift", "number", "entrance",
        ])
    }

    @Test("no token travels more than 1 % past its target")
    func barelyOvershoots() {
        for token in MotionToken.allCases {
            #expect(token.curve.overshoot < 0.01, "\(token) overshoots \(token.curve.overshoot)")
        }
    }

    @Test("most of the tokens are springs")
    func mostlySprings() {
        let springs = MotionToken.allCases.filter {
            if case .spring = $0.curve { return true }
            return false
        }
        #expect(springs.count == 5)
    }

    @Test("a hover wash arrives in 100 ms and leaves in 180 ms (D3)")
    func washInFasterThanOut() {
        #expect(MotionToken.washDuration(entering: true) == 0.10)
        #expect(MotionToken.washDuration(entering: false) == 0.18)
        #expect(MotionToken.washIn < MotionToken.washOut)
        // Both stay quicker than the selection's own spring, so a wash never trails the highlight.
        guard case let .spring(response, _) = MotionToken.select.curve else {
            Issue.record("select is a spring")
            return
        }
        #expect(MotionToken.washOut < response)
    }

    @Test("every press shrinks and never grows past its frame")
    func pressOnlyShrinks() {
        for scale in [MotionToken.pressScale, MotionToken.railPressScale, MotionToken.chevronPressScale] {
            #expect(scale < 1)
            #expect(scale >= 0.9)
        }
        #expect(MotionToken.pressScale == 0.97)
    }

    @Test("Reduce Motion collapses to a crossfade of about 0.15 s")
    func reducedCrossfade() {
        #expect(MotionToken.reducedDuration == 0.15)
    }

    @Test("an ease and a critically damped spring never overshoot")
    func overshootMaths() {
        #expect(MotionCurve.easeOut(duration: 0.3).overshoot == 0)
        #expect(MotionCurve.spring(response: 0.4, dampingFraction: 1).overshoot == 0)
        // An underdamped spring's first peak: exp(-ζπ / √(1 − ζ²)); ζ = 0.5 is about 16.3 %.
        let half = MotionCurve.spring(response: 0.4, dampingFraction: 0.5).overshoot
        #expect(abs(half - 0.163) < 0.001)
    }
}

/// The title nudge at the end of the reader's list (D2).
@Suite("Reader nudge (D2)")
struct ReaderNudgeTests {
    @Test("an older step that cannot be taken nudges toward the leading ‹")
    func olderLeads() {
        var nudge = ReaderNudge()
        nudge.bump(step: 1)
        #expect(nudge.direction == -1)
        #expect(nudge.count == 1)
    }

    @Test("a newer step that cannot be taken nudges toward the trailing ›")
    func newerTrails() {
        var nudge = ReaderNudge()
        nudge.bump(step: -1)
        #expect(nudge.direction == 1)
    }

    @Test("every bump plays the nudge again, even the same way twice")
    func everyBumpCounts() {
        var nudge = ReaderNudge()
        nudge.bump(step: -1)
        let once = nudge
        nudge.bump(step: -1)
        #expect(nudge.count == 2)
        #expect(nudge != once)
    }

    @Test("a zero step is not a step")
    func zeroIsNothing() {
        var nudge = ReaderNudge()
        nudge.bump(step: 0)
        #expect(nudge == ReaderNudge())
    }
}
