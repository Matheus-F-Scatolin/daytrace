import Foundation
import Testing

@testable import WorklensCore

@Suite("Tour card motion (G7)")
struct TourMotionTests {
    @Test("one segment per stop, filled up to the one on screen")
    func segments() {
        #expect(TourMotion.segments(index: 0, count: 5) == [true, false, false, false, false])
        #expect(TourMotion.segments(index: 2, count: 5) == [true, true, true, false, false])
        #expect(TourMotion.segments(index: 4, count: 5) == Array(repeating: true, count: 5))
        #expect(TourMotion.segments(index: 0, count: 0).isEmpty)
    }

    @Test("the bar has as many segments as the tour has stops")
    func matchesStops() {
        let state = TourState(index: 1)
        let bar = TourMotion.segments(index: state.index, count: TourState.stops.count)
        #expect(bar.count == TourState.stops.count)
        #expect(bar.filter { $0 }.count == 2)
    }

    @Test("forward nudges right, back nudges left")
    func direction() {
        #expect(TourMotion.direction(from: 1, to: 2) == 1)
        #expect(TourMotion.direction(from: 3, to: 2) == -1)
        #expect(TourMotion.direction(from: 2, to: 2) == 0)
    }

    @Test("the lines come in 40 ms apart, the title first")
    func stagger() {
        #expect(TourMotion.fadeInDelay(0) == 0)
        #expect(abs(TourMotion.fadeInDelay(1) - 0.04) < 1e-9)
        #expect(abs(TourMotion.fadeInDelay(3) - 0.12) < 1e-9)
        #expect(TourMotion.fadeInDelay(-1) == 0)
    }

    @Test("the old words are gone before the new ones arrive, and nothing lingers")
    func order() {
        #expect(TourMotion.contentFadeOut < TourMotion.settle)
        #expect(TourMotion.settle + TourMotion.fadeInDelay(4) + TourMotion.contentFadeIn < 1)
        #expect(TourMotion.panelFade <= 0.25 && TourMotion.panelDrop == 6)
    }
}
