import Foundation
import Testing

@testable import WorklensCore

/// E7: the skeleton's timing and the once-only arrow hint.
@Suite("Reader loading and the arrow hint (E7)")
struct ReaderLoadingTests {
    @Test("a quick build never shows the skeleton, and the page fades in over it")
    func timing() {
        #expect(ReaderLoading.skeletonDelay == 0.12)
        #expect(ReaderLoading.skeletonFadeIn < ReaderLoading.contentFade)
        #expect(ReaderLoading.shimmerPeriod == 1.3)
    }

    @Test("the shimmer sweeps from the leading edge to the trailing one, then again")
    func shimmer() {
        #expect(ReaderLoading.shimmerPhase(at: 0) == 0)
        #expect(abs(ReaderLoading.shimmerPhase(at: 0.65) - 0.5) < 1e-9)
        #expect(abs(ReaderLoading.shimmerPhase(at: 1.3 + 0.325) - 0.25) < 1e-9)
        #expect(ReaderLoading.shimmerPhase(at: -0.325) >= 0)
    }

    @Test("the hint is due once, and never after it was shown")
    func onceOnly() throws {
        let db = try Database.inMemory()
        let store = AppStateStore(db)
        #expect(ReaderArrowHint.isDue(in: store))
        try ReaderArrowHint.record(in: store)
        #expect(!ReaderArrowHint.isDue(in: store))
        #expect(try store.getDate(ReaderArrowHint.key) != nil)
    }

    @Test("the hint floats for a few seconds and fades both ways")
    func hintTiming() {
        #expect(ReaderArrowHint.visible == 3)
        #expect(ReaderArrowHint.fadeIn > 0 && ReaderArrowHint.fadeOut > 0)
        #expect(ReaderArrowHint.text == "← → to change day")
    }
}
