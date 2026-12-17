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
