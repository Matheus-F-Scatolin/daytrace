import Foundation

/// Where the highlight sits in a Settings floating menu (C2a), and whether it shows.
///
/// The menu opens with the highlight hidden when it was clicked open, and on the choice in force
/// when a key opened it. The pointer moves the highlight to the row under it and hides it when it
/// leaves; the arrow keys, Home and End move it from wherever it last was. The first arrow press
/// after the highlight was hidden only shows it where it stood, so a keyboard user sees where they
/// are before anything moves, as the prototype does.
public struct MenuCursor: Equatable, Sendable {
    /// How many rows the menu has.
    public let count: Int
    /// The row the highlight is on, or was on last. Always a row while `count` is above 0.
    public private(set) var index: Int
    /// False while nothing is highlighted: clicked open, or the pointer just left.
    public private(set) var visible: Bool

    /// `chosen` is the row of the choice in force, if it is one of the rows. `showing` is true
    /// when a key opened the menu.
    public init(count: Int, chosen: Int?, showing: Bool) {
        self.count = max(0, count)
        let start = chosen.map { min(max($0, 0), max(count - 1, 0)) } ?? 0
        index = start
        visible = showing && count > 0
    }

    /// The highlighted row, or nil when nothing is highlighted.
    public var highlighted: Int? { visible ? index : nil }

    /// An arrow key: `delta` rows down (positive) or up, stopping at the ends. A hidden highlight
    /// only reappears.
    public mutating func move(by delta: Int) {
        guard count > 0 else { return }
        if visible {
            index = min(max(index + delta, 0), count - 1)
        }
        visible = true
    }

    /// Home.
    public mutating func moveToStart() {
        guard count > 0 else { return }
        index = 0
        visible = true
    }

    /// End.
    public mutating func moveToEnd() {
        guard count > 0 else { return }
        index = count - 1
        visible = true
    }

    /// The pointer is over `row`, or over no row (`nil`): between rows, on the footer, or gone.
    /// Leaving keeps `index`, so the next arrow press starts from the row last pointed at.
    public mutating func hover(_ row: Int?) {
        guard let row, (0..<count).contains(row) else {
            visible = false
            return
        }
        index = row
        visible = true
    }

    /// What Return picks: the highlighted row, or the choice in force when nothing is highlighted
    /// (which picks nothing new and only closes the menu). Nil when there is neither.
    public func target(chosen: Int?) -> Int? {
        highlighted ?? chosen.flatMap { (0..<count).contains($0) ? $0 : nil }
    }
}
