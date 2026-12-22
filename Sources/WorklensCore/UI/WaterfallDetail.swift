import Foundation

/// What the detail window says about one Today bar (Today detail A): a click on a bar opens a
/// window for it, with a strip of the day showing when you were in it and every moment in full,
/// rather than unfolding all of it inside the tooltip.
///
/// An app bar is its own app; Others is every app no bar names; Total is every app; Meetings is
/// meeting time with no app on screen: its stretches are those, and its moments the day's meetings.
public struct WaterfallDetail: Sendable, Equatable {
    /// A stretch drawn on the strip. `key` is the app's, so Total can colour each one as its app.
    public struct Segment: Sendable, Equatable {
        public var start: Date
        public var end: Date
        public var key: String
    }

    /// One summary in the list, with when its stretch started and which app it was in.
    public struct Moment: Sendable, Equatable, Identifiable {
        public var id: Int
        public var start: Date
        public var text: String
        public var key: String
        public var app: String
    }

    public let step: Waterfall.Step
    /// When you were in it, oldest first: touching stretches of one app drawn as one.
    public let segments: [Segment]
    /// Every summary, oldest first. The same sentence twice in a row for one app is said once.
    public let moments: [Moment]

    /// Two stretches of one app this close are one on the strip and in the count.
    public static let joinGap: TimeInterval = 60

    /// The key the Meetings bar's stretches and moments carry: it is not an app.
    public static let meetingsKey = "meetings"

    /// Nil for an index the chart has no bar at.
    public init?(chart: Waterfall, index: Int) {
        guard chart.steps.indices.contains(index) else { return nil }
        let step = chart.steps[index]
        self.step = step
        let keys = Self.keys(for: step, in: chart)
        var segments: [Segment] = []
        var moments: [Moment] = []
        for key in keys {
            let app = chart.names[key] ?? TimelineLabels.humanize(key)
            var lastText: String?
            for stretch in chart.stretches[key] ?? [] {
                if let previous = segments.last, previous.key == key,
                   stretch.start.timeIntervalSince(previous.end) <= Self.joinGap {
                    segments[segments.count - 1].end = max(previous.end, stretch.end)
                } else {
                    segments.append(Segment(start: stretch.start, end: stretch.end, key: key))
                }
                guard let text = stretch.text else { continue }
                if text != lastText {
                    moments.append(Moment(id: 0, start: stretch.start, text: text, key: key, app: app))
                }
                lastText = text
            }
        }
        if step.kind == .meetings {
            for stretch in chart.offScreen {
                if let previous = segments.last, stretch.start.timeIntervalSince(previous.end) <= Self.joinGap {
                    segments[segments.count - 1].end = max(previous.end, stretch.end)
                } else {
                    segments.append(Segment(start: stretch.start, end: stretch.end, key: Self.meetingsKey))
                }
            }
            for meeting in chart.meetings {
                guard let text = meeting.text else { continue }
                moments.append(Moment(id: 0, start: meeting.start, text: text, key: Self.meetingsKey, app: step.name))
            }
        }
        self.segments = segments.sorted { $0.start < $1.start }
        self.moments = moments
            .sorted { $0.start == $1.start ? $0.key < $1.key : $0.start < $1.start }
            .enumerated()
            .map { index, moment in
                var numbered = moment
                numbered.id = index
                return numbered
            }
    }

    /// Others and Total gather several apps, so each moment names its own.
    public var tagsApps: Bool { step.kind == .others || step.kind == .total }

    /// The app keys a bar stands for.
    static func keys(for step: Waterfall.Step, in chart: Waterfall) -> [String] {
        let all = chart.stretches.keys.sorted()
        switch step.kind {
        case .app: return step.key.map { [$0] } ?? []
        case .total: return all
        case .meetings: return []
        case .others:
            let named = Set(chart.steps.compactMap { $0.kind == .app ? $0.key : nil })
            return all.filter { !named.contains($0) }
        }
    }

    /// `7 moments in 6 stretches, from 09:10 to 17:16`; nil when it has no stretches.
    public func subtitle(timeZone: TimeZone, locale: Locale = Format.fixed) -> String? {
        guard let first = segments.first, let last = segments.map(\.end).max() else { return nil }
        return L10n.format(
            "%1$@ in %2$@, from %3$@ to %4$@",
            step.kind == .meetings
                ? L10n.plural(count: moments.count, one: "%lld meeting", other: "%lld meetings")
                : L10n.plural(count: moments.count, one: "%lld moment", other: "%lld moments"),
            L10n.plural(count: segments.count, one: "%lld stretch", other: "%lld stretches"),
            Format.clock(first.start, timeZone: timeZone, locale: locale),
            Format.clock(last, timeZone: timeZone, locale: locale)
        )
    }

    /// What the list says when it has nothing in it.
    public var emptyLine: String {
        step.kind == .meetings
            ? L10n.string("Time in meetings with no app on screen, so there is nothing to list.")
            : L10n.string("Nothing here was summarized on this day.")
    }
}

/// The day under the detail window's strip: from the hour before the day's first stretch to the
/// hour after its last, with an hour label every one, two or three hours, ending on one.
public struct DayStrip: Sendable, Equatable {
    public let start: Date
    public let end: Date
    /// Hours between two labels.
    public let every: Int

    /// The whole day's stretches, every app, so each bar's strip is drawn to the same scale.
    /// Nil with none.
    public init?(chart: Waterfall, timeZone: TimeZone) {
        let all = chart.stretches.values.flatMap { $0 } + chart.offScreen
        guard let first = all.map(\.start).min(), let last = all.map(\.end).max() else { return nil }
        self.init(from: first, to: last, timeZone: timeZone)
    }

    public init(from first: Date, to last: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let floor = calendar.dateInterval(of: .hour, for: first)?.start ?? first
        var hours = max(1, Int((max(last, first).timeIntervalSince(floor) / 3600).rounded(.up)))
        hours = max(hours, 2)
        let every = hours <= 6 ? 1 : hours <= 12 ? 2 : 3
        hours = Int((Double(hours) / Double(every)).rounded(.up)) * every
        start = floor
        end = floor.addingTimeInterval(TimeInterval(hours) * 3600)
        self.every = every
    }

    /// Where `date` falls, 0 at the start and 1 at the end, held inside the strip.
    public func fraction(_ date: Date) -> Double {
        let length = end.timeIntervalSince(start)
        guard length > 0 else { return 0 }
        return min(1, max(0, date.timeIntervalSince(start) / length))
    }

    /// The hours labelled above the strip, start and end included.
    public var marks: [Date] {
        let hours = Int((end.timeIntervalSince(start) / 3600).rounded())
        return stride(from: 0, through: hours, by: every).map { start.addingTimeInterval(TimeInterval($0) * 3600) }
    }
}

/// The detail window's subject: which bar of which day, and the chart it was opened from, so the
/// window keeps reading that day while the reader turns to another.
public struct WaterfallDetailRequest: Sendable, Equatable {
    public var day: String
    public var chart: Waterfall
    public var index: Int
    /// The bar a click on `Longest focus block` opened, whose stretch is marked on the strip.
    /// Kept while the window steps to other bars, so coming back to it marks the block again.
    public var focusIndex: Int?
    /// UX 19: the moment ⌘F opened the window on, which it scrolls to and washes once. Gone as
    /// soon as the window steps to another bar.
    public var found: FoundMoment?

    public init(
        day: String, chart: Waterfall, index: Int, focusIndex: Int? = nil, found: FoundMoment? = nil
    ) {
        self.day = day
        self.chart = chart
        self.index = index
        self.focusIndex = focusIndex
        self.found = found
    }

    /// The focus block to mark on the strip, on the bar it was opened from.
    public var markedFocus: FocusBlock? { focusIndex == index ? chart.focus : nil }

    public var detail: WaterfallDetail? { WaterfallDetail(chart: chart, index: index) }

    /// The bar `offset` along, going round from the last to the first and back.
    public func stepped(by offset: Int) -> WaterfallDetailRequest {
        var next = self
        next.index = neighbour(offset) ?? index
        next.found = nil
        return next
    }

    /// The index `offset` along, round the ends; nil for a chart with no bars.
    public func neighbour(_ offset: Int) -> Int? {
        let count = chart.steps.count
        guard count > 0 else { return nil }
        return ((index + offset) % count + count) % count
    }

    /// The name of the bar `offset` along, for the previous and next buttons.
    public func neighbourName(_ offset: Int) -> String? {
        neighbour(offset).map { chart.steps[$0].name }
    }
}

/// Where a chart's hover card goes: beside its bar at the bar's top, flipping to the bar's left
/// when it would cross the plot's right edge, and held inside the plot from top to bottom.
public enum ChartTooltipPlacement {
    /// The card's leading edge, and whether it went to the left of the bar.
    public static func x(
        barLeading: Double, barWidth: Double, cardWidth: Double, gap: Double, limit: Double, floor: Double = 0
    ) -> (x: Double, flipped: Bool) {
        let right = barLeading + barWidth + gap
        if right + cardWidth <= limit { return (right, false) }
        return (max(floor, barLeading - gap - cardWidth), true)
    }

    /// The card's top: level with the bar's top, but never above `minY` nor below `maxY`.
    public static func y(barTop: Double, cardHeight: Double, minY: Double, maxY: Double) -> Double {
        max(minY, min(barTop, maxY - cardHeight))
    }
}
