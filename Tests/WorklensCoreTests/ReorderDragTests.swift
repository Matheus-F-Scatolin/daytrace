import Testing
@testable import WorklensCore

@Suite("Dragging a row to a new place (B1)")
struct ReorderDragTests {
    /// Three rows, the middle one taller, as a Gemini row with a note might be.
    let heights: [Double] = [56, 80, 56]

    @Test("the lifted row stays inside the list")
    func clamped() {
        let drag = ReorderDrag(heights: heights, from: 0)
        #expect(drag.clamped(-40) == 0)
        #expect(drag.clamped(500) == 136)
        #expect(drag.clamped(30) == 30)
        let last = ReorderDrag(heights: heights, from: 2)
        #expect(last.clamped(-500) == -136)
        #expect(last.clamped(10) == 0)
    }

    @Test("a neighbour gives way once the lifted row's leading edge passes its middle")
    func target() {
        let drag = ReorderDrag(heights: heights, from: 0)
        #expect(drag.target(for: 0) == 0)
        // Going down, the bottom edge (56 at rest) has to pass the second row's middle, 96.
        #expect(drag.target(for: 39) == 0)
        #expect(drag.target(for: 41) == 1)
        #expect(drag.target(for: 400) == 2, "the last place is reachable with equal heights")
        let up = ReorderDrag(heights: heights, from: 2)
        // Going up, the top edge (136 at rest) has to pass the second row's middle, 96.
        #expect(up.target(for: -10) == 2)
        #expect(up.target(for: -41) == 1)
        #expect(up.target(for: -500) == 0, "and so is the first")
    }

    @Test("neighbours slide aside by the lifted row's height")
    func shift() {
        let down = ReorderDrag(heights: heights, from: 0)
        #expect(down.shift(of: 1, target: 1) == -56)
        #expect(down.shift(of: 2, target: 1) == 0)
        #expect(down.shift(of: 2, target: 2) == -56)
        #expect(down.shift(of: 0, target: 2) == 0, "the lifted row follows the pointer instead")
        let up = ReorderDrag(heights: heights, from: 1)
        #expect(up.shift(of: 0, target: 0) == 80)
        #expect(up.shift(of: 2, target: 0) == 0)
    }

    @Test("the drop settles where the new order puts it")
    func settleAndOrder() {
        let drag = ReorderDrag(heights: heights, from: 0)
        #expect(drag.settleOffset(target: 0) == 0)
        #expect(drag.settleOffset(target: 1) == 80)
        #expect(drag.settleOffset(target: 2) == 136)
        #expect(drag.order(target: 2) == [1, 2, 0])
        let up = ReorderDrag(heights: heights, from: 2)
        #expect(up.settleOffset(target: 0) == -136)
        #expect(up.order(target: 0) == [2, 0, 1])
        #expect(up.order(target: 2) == [0, 1, 2])
    }
}
