import Foundation

/// The arithmetic of dragging one row of a vertical list to a new place (B1), apart from any view
/// so a test can hold it: where the lifted row may go, which place it is over, how far each
/// neighbour slides aside to make room, and how far the row still has to travel to settle.
///
/// Rows are measured once, when the drag starts; `heights` are in list order, top to bottom,
/// with no gaps between them (the Settings rows draw their own hairlines).
public struct ReorderDrag: Equatable, Sendable {
    public let heights: [Double]
    /// The index of the row being dragged, in the list as it was when the drag began.
    public let from: Int

    public init(heights: [Double], from: Int) {
        self.heights = heights
        self.from = min(max(from, 0), max(heights.count - 1, 0))
    }

    /// The top of row `index` before anything moved.
    public func top(_ index: Int) -> Double {
        heights.prefix(max(0, min(index, heights.count))).reduce(0, +)
    }

    private var height: Double { heights.indices.contains(from) ? heights[from] : 0 }

    /// The pointer's vertical travel, held inside the list: the row stops at the first row's top
    /// and at the last row's bottom.
    public func clamped(_ translation: Double) -> Double {
        let total = heights.reduce(0, +)
        let lowest = -top(from)
        let highest = total - height - top(from)
        return min(max(translation, lowest), highest)
    }

    /// The place the row would drop into for this travel. A neighbour gives way as soon as the
    /// lifted row's leading edge passes its middle: the bottom edge going down, the top edge going
    /// up. So the first and last places are always reachable, whatever the rows' heights.
    public func target(for translation: Double) -> Int {
        let upper = top(from) + clamped(translation)
        let lower = upper + height
        var place = 0
        for index in heights.indices where index != from {
            let middle = top(index) + heights[index] / 2
            if middle < (index < from ? upper : lower) { place += 1 }
        }
        return place
    }

    /// How far row `index` slides while the lifted row is over `target`: up by the lifted row's
    /// height when the lifted row passed it going down, down when it passed going up, else 0.
    public func shift(of index: Int, target: Int) -> Double {
        guard index != from else { return 0 }
        if from < target, index > from, index <= target { return -height }
        if from > target, index >= target, index < from { return height }
        return 0
    }

    /// Where the lifted row comes to rest for `target`, measured from where it started.
    public func settleOffset(target: Int) -> Double {
        let others = heights.indices.filter { $0 != from }
        let before = others.prefix(max(0, min(target, others.count)))
        return before.reduce(0) { $0 + heights[$1] } - top(from)
    }

    /// The list's indices in their new order for `target`: the lifted row taken out and put
    /// back at that place.
    public func order(target: Int) -> [Int] {
        var order = heights.indices.filter { $0 != from }
        guard heights.indices.contains(from) else { return Array(heights.indices) }
        order.insert(from, at: min(max(target, 0), order.count))
        return order
    }
}
