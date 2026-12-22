import CoreGraphics
import Foundation

/// How the Weeks grid answers the pointer: when its card shows and where it sits, how long the
/// legend waits before it dims the grid, and the wash that says which day you came back from.
/// The numbers live here, in seconds, so a test holds them and the views do not retype them.
public enum WeekHover {
    // MARK: The card

    /// The first card waits this long, so a pointer crossing the grid does not flash one…
    public static let cardDelay = 0.12
    /// …and stays this long after the pointer leaves a block, so crossing the gap to the next
    /// one glides the card there instead of closing it.
    public static let cardHold = 0.09
    public static let cardFadeOut = 0.18
    /// The clear space kept between the card and the edges of what is on screen, and between the
    /// card and its block's column.
    public static let cardMargin: CGFloat = 8

    /// How long the card waits before it follows the pointer: arriving on a block, or leaving one.
    public static func cardWait(arriving: Bool, isUp: Bool) -> Double {
        guard arriving else { return cardHold }
        return isUp ? 0 : cardDelay
    }

    /// Where the card's top left corner goes, in the grid's own space: level with its block and
    /// to the right of the column, sliding up only as far as it has to, and changing sides when
    /// the right has no room. `visible` is the part of the grid's space the scroll view shows.
    public static func cardOrigin(
        size: CGSize, blockTop: CGFloat, columnStart: CGFloat, columnEnd: CGFloat, visible: CGRect
    ) -> CGPoint {
        let right = columnEnd + cardMargin
        let x = right + size.width > visible.maxX - cardMargin ? columnStart - cardMargin - size.width : right
        // The top wins when the card is taller than the space: its heading is what is read first.
        let y = max(visible.minY + cardMargin, min(blockTop, visible.maxY - cardMargin - size.height))
        return CGPoint(x: x, y: y)
    }

    // MARK: The legend

    /// How long the pointer rests on a legend entry before the grid dims for it. Once an entry
    /// has the grid, the next one takes it at once.
    public static let legendRest = 0.10
    /// The gap between two entries is crossed in less than this, so the grid stays dimmed over it.
    public static let legendHold = 0.05
    public static let dimIn = 0.12
    public static let dimOut = 0.18

    public static func legendWait(arriving: Bool, isFocused: Bool) -> Double {
        guard arriving else { return isFocused ? legendHold : 0 }
        return isFocused ? 0 : legendRest
    }

    // MARK: The day you came back from

    public static let returnWashIn = 0.12
    public static let returnWashHold = 0.40
    public static let returnWashOut = 0.45
}

extension WeekCalendar {
    /// The apps a card names, and what it says about the ones it leaves out.
    public struct CardApps: Sendable, Equatable {
        public var named: [Waterfall.Item]
        /// `6 more` and their minutes together, or nil when every app is named.
        public var rest: (count: Int, minutes: Int)?

        public static func == (lhs: CardApps, rhs: CardApps) -> Bool {
            lhs.named == rhs.named && lhs.rest?.count == rhs.rest?.count && lhs.rest?.minutes == rhs.rest?.minutes
        }
    }

    /// The most apps a card names one by one, and how many it names when there are more: a list
    /// one app over the limit would trade one row for another.
    public static let cardAppLimit = 5
    public static let cardAppsNamed = 4

    public static func cardApps(_ apps: [Waterfall.Item]) -> CardApps {
        guard apps.count > cardAppLimit else { return CardApps(named: apps, rest: nil) }
        let rest = apps.dropFirst(cardAppsNamed)
        return CardApps(
            named: Array(apps.prefix(cardAppsNamed)),
            rest: (rest.count, rest.reduce(0) { $0 + $1.minutes })
        )
    }

    /// The times a block's card says: `shown` is the piece the grid draws, the same words as the
    /// block's own label. A meeting's chip can leave part of the block undrawn; the card's minutes
    /// still count that part, so `also` names it: `Also 09:00-09:20`. Nil when nothing is left out.
    public static func cardTimes(
        _ block: Block, drawn: Placement.Span?, meetings: [Meeting]
    ) -> (shown: String, also: String?) {
        guard let drawn else { return (range(block.start, block.end), nil) }
        var left = [
            Placement.Span(start: block.start, end: drawn.start),
            Placement.Span(start: drawn.end, end: block.end),
        ]
        // A meeting's own minutes are the meeting's, not the block's.
        for meeting in meetings {
            left = left.flatMap { piece -> [Placement.Span] in
                guard meeting.start < piece.end, meeting.end > piece.start else { return [piece] }
                return [
                    Placement.Span(start: piece.start, end: meeting.start),
                    Placement.Span(start: meeting.end, end: piece.end),
                ]
            }
        }
        let times = left.filter { $0.end - $0.start >= 1 }.map { range($0.start, $0.end) }
        return (range(drawn.start, drawn.end), times.isEmpty ? nil : ReaderShellCopy.also(times.joined(separator: ", ")))
    }
}

extension WeekCalendar.Week {
    /// What the legend names, in order: the week's top apps, Others when a block is drawn as
    /// Others, and the meeting swatch.
    public var legend: [WeekCalendar.LegendKey] {
        let hasOthers = days.contains { $0.blocks.contains { $0.category == .others } }
        return top.map { .category(.app($0.name)) } + (hasOthers ? [.category(.others)] : []) + [.meeting]
    }

    /// A kept legend entry once this week is the one on screen: still kept when this week has it
    /// too, so one app can be followed from week to week, and let go when it does not.
    public func keeping(_ kept: WeekCalendar.LegendKey?) -> WeekCalendar.LegendKey? {
        kept.flatMap { legend.contains($0) ? $0 : nil }
    }
}
