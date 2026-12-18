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

    @Test("the words fade through while the card is still travelling, and nothing lingers")
    func order() {
        // Out and back in within the card's own spring (about 0.4 s), so the card never
        // arrives blank and never carries the old words to the new stop.
        #expect(TourMotion.contentFadeOut < TourMotion.contentFadeIn)
        #expect(TourMotion.contentFadeOut + TourMotion.contentFadeIn <= 0.4)
        #expect(TourMotion.panelFade <= 0.25 && TourMotion.panelDrop == 6)
    }
}
