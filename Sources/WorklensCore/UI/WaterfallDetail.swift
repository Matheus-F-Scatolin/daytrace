import Foundation

/// What the detail window says about one Today bar (Today detail A): a click on a bar opens a
/// window for it, with a strip of the day showing when you were in it and every moment in full,
/// rather than unfolding all of it inside the tooltip.
///
/// An app bar is its own app; Others is every app no bar names; Total is every app; Meetings is
/// meeting time with no app on screen: its stretches are those, and its moments the day's meetings.
public struct WaterfallDetail: Sendable, Equatable {
    /// A stretch drawn on the strip. `key` is the app's, so Total can colour each one as its app.
    public struct Segment: Sendable, Equatable, Identifiable {
        public var start: Date
        public var end: Date
        public var key: String
        public var id: String { WaterfallDetail.id(key, start) }
    }

    /// One summary in the list, with when its stretch started and which app it was in.
    public struct Moment: Sendable, Equatable, Identifiable {
        /// The app and the start, so a row keeps its identity when the day is read again and
        /// moments arrive, leave or change places around it (UX 2, UX 20).
        public var id: String
        public var start: Date
        /// When the stretch that starts here ended: touching stretches with this same sentence
        /// count as one. What a move to another project covers (UX 25).
        public var end: Date
        public var text: String
        public var key: String
        public var app: String
        /// Later stretches that say the same sentence and so have no row of their own.
        public var later: [Waterfall.Stretch] = []

        /// Seconds of this moment inside a time, its later stretches included.
        func overlap(_ from: Date, _ to: Date) -> TimeInterval {
            ([Waterfall.Stretch(start: start, end: end)] + later).reduce(0) { total, stretch in
                total + max(0, min(stretch.end, to).timeIntervalSince(max(stretch.start, from)))
            }
        }
    }

    /// An app of Others or Total in the legend above the strip, with its time that day (UX 23).
    public struct LegendEntry: Sendable, Equatable, Identifiable {
        public var key: String
        public var name: String
        public var minutes: Int
        public var id: String { key }
        /// What the legend calls it: its short name, or all of it where the short one would be easy
        /// to take for a neighbour's (`Web browser / Claude` beside `Claude Desktop`).
        public var label: String

        init(key: String, name: String, minutes: Int) {
            self.key = key
            self.name = name
            self.minutes = minutes
            label = Self.shortName(name)
        }

        /// The name where room is short: `Web browser / GitHub` is `GitHub`.
        private static func shortName(_ name: String) -> String {
            guard let slash = name.range(of: " / ") else { return name }
            let rest = name[slash.upperBound...].trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? name : rest
        }

        /// The entries with their full names back where two short ones are the same, or one opens
        /// the other.
        static func labelled(_ entries: [LegendEntry]) -> [LegendEntry] {
            let short = entries.map { shortName($0.name).lowercased() }
            func opens(_ one: String, _ other: String) -> Bool { other == one || other.hasPrefix(one + " ") }
            return entries.enumerated().map { index, entry in
                let confused = short.indices.contains { other in
                    other != index && (opens(short[index], short[other]) || opens(short[other], short[index]))
                }
                var entry = entry
                if confused { entry.label = entry.name }
                return entry
            }
        }
    }

    public let step: Waterfall.Step
    /// When you were in it, oldest first: touching stretches of one app drawn as one.
    public let segments: [Segment]
    /// Every summary, oldest first. The same sentence twice in a row for one app is said once.
    public let moments: [Moment]
    /// The apps gathered here, most time first. Empty for a bar that is one app, or Meetings.
    public let legend: [LegendEntry]
    /// Others with nothing in it but switches too short for a stretch: no strip, no list.
    private let onlyShortSwitches: Bool

    /// Two stretches of one app this close are one on the strip and in the count.
    public static let joinGap: TimeInterval = 60

    /// The key the Meetings bar's stretches and moments carry: it is not an app.
    public static let meetingsKey = "meetings"
    /// The Waiting bar's, which is not one either.
    public static let waitingKey = "waiting"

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
                    moments.append(Moment(
                        id: Self.id(key, stretch.start), start: stretch.start, end: stretch.end,
                        text: text, key: key, app: app
                    ))
                } else {
                    let last = moments.count - 1
                    if moments[last].later.isEmpty,
                       stretch.start.timeIntervalSince(moments[last].end) <= Self.joinGap {
                        moments[last].end = max(moments[last].end, stretch.end)
                    } else {
                        moments[last].later.append(stretch)
                    }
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
                moments.append(Moment(
                    id: Self.id(Self.meetingsKey, meeting.start), start: meeting.start, end: meeting.end,
                    text: text, key: Self.meetingsKey, app: step.name
                ))
            }
        }
        if step.kind == .waiting || step.kind == .total {
            for stretch in chart.waiting {
                segments.append(Segment(start: stretch.start, end: stretch.end, key: Self.waitingKey))
                guard let text = stretch.text else { continue }
                moments.append(Moment(
                    id: Self.id(Self.waitingKey, stretch.start), start: stretch.start, end: stretch.end,
                    text: text, key: Self.waitingKey, app: chart.names[Self.waitingKey] ?? ReaderShellCopy.waiting
                ))
            }
        }
        self.segments = segments.sorted { $0.start < $1.start }
        var seen: [String: Int] = [:]
        self.moments = moments
            .sorted { $0.start == $1.start ? $0.key < $1.key : $0.start < $1.start }
            .map { moment in
                // Two meetings can start together: the second one says so in its id.
                var named = moment
                let count = seen[moment.id, default: 0]
                seen[moment.id] = count + 1
                if count > 0 { named.id += "#\(count)" }
                return named
            }
        legend = Self.legend(of: step, keys: keys, in: chart)
        onlyShortSwitches = step.kind == .others && segments.isEmpty
            && chart.others.allSatisfy { $0.key == nil && $0.name == ReaderShellCopy.shortSwitches }
    }

    private static func id(_ key: String, _ start: Date) -> String {
        "\(key)@\(Int(start.timeIntervalSince1970))"
    }

    /// Each gathered app with the minutes the chart counted for it, or, for one the stats folded
    /// into `N more apps`, the length of its own stretches.
    private static func legend(of step: Waterfall.Step, keys: [String], in chart: Waterfall) -> [LegendEntry] {
        guard step.kind == .others || step.kind == .total else { return [] }
        var counted: [String: Int] = [:]
        for item in chart.others {
            // `3 more apps` carries the unrecognised app's key, and its minutes are not that app's.
            guard let key = item.key, item.name == chart.names[key] ?? item.name else { continue }
            counted[key] = item.minutes
        }
        for bar in chart.steps where bar.kind == .app { if let key = bar.key { counted[key] = bar.minutes } }
        let entries = keys.compactMap { key -> LegendEntry? in
            let seconds = (chart.stretches[key] ?? []).reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
            let minutes = counted[key] ?? Int((seconds / 60).rounded())
            guard minutes > 0 else { return nil }
            return LegendEntry(key: key, name: chart.names[key] ?? TimelineLabels.humanize(key), minutes: minutes)
        }
        .sorted {
            // The unrecognised time last, as in the Others list.
            let (left, right) = ($0.key == StatsAggregator.otherKey, $1.key == StatsAggregator.otherKey)
            if left != right { return right }
            return $0.minutes == $1.minutes ? $0.name < $1.name : $0.minutes > $1.minutes
        }
        let waiting = step.kind == .total ? chart.steps.first { $0.kind == .waiting } : nil
        return LegendEntry.labelled(entries) + (waiting.map {
            [LegendEntry(key: Self.waitingKey, name: $0.name, minutes: $0.minutes)]
        } ?? [])
    }

    /// The moment whose start is nearest a time, among one app's when `key` is given: what the
    /// strip's marker snaps to (UX 22).
    public func nearest(to date: Date, key: String? = nil) -> Moment? {
        moments
            .filter { key == nil || $0.key == key }
            .min { abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date)) }
    }

    /// The moment that fills most of a time, or nil when none touches it (UX 26). A Weeks block
    /// is drawn in 30-minute slots, so nothing has to start when it does. Among one app's when
    /// `key` is given, so a click on an app inside Others never lands on its neighbour.
    public func moment(covering stretch: WaterfallFocus.Stretch, key: String? = nil) -> Moment? {
        let moments = moments.filter { key == nil || $0.key == key }
        if let title = stretch.title,
           let same = moments.first(where: { $0.text == title && $0.overlap(stretch.start, stretch.end) > 0 }) {
            return same
        }
        var best: (moment: Moment, seconds: TimeInterval)?
        for moment in moments {
            let seconds = moment.overlap(stretch.start, stretch.end)
            if seconds > (best?.seconds ?? 0) { best = (moment, seconds) }
        }
        return best?.moment
    }

    /// Others and Total gather several apps, so each moment names its own.
    public var tagsApps: Bool { step.kind == .others || step.kind == .total }

    /// The app keys a bar stands for.
    static func keys(for step: Waterfall.Step, in chart: Waterfall) -> [String] {
        let all = chart.stretches.keys.sorted()
        switch step.kind {
        case .app: return step.key.map { [$0] } ?? []
        case .total: return all
        case .meetings, .waiting: return []
        case .others:
            let named = Set(chart.steps.compactMap { $0.kind == .app ? $0.key : nil })
            return all.filter { !named.contains($0) }
        }
    }

    /// What the Meetings bar counts, since its minutes, the strip and the list measure different
    /// things. Nil for every other bar.
    public var note: String? { step.kind == .meetings ? ReaderShellCopy.meetingsNote : nil }

    /// `7 moments in 6 stretches, from 09:10 to 17:16`; nil when it has no stretches. A time on
    /// the evening before names its day.
    /// With `key`, only that app's: what the legend keeps is what is counted.
    public func subtitle(
        in chart: Waterfall, key: String? = nil, timeZone: TimeZone, locale: Locale = Format.fixed
    ) -> String? {
        let segments = segments.filter { key == nil || $0.key == key }
        let moments = moments.filter { key == nil || $0.key == key }
        guard let first = segments.first, let last = segments.map(\.end).max() else { return nil }
        return L10n.format(
            "%1$@ in %2$@, from %3$@ to %4$@",
            step.kind == .meetings
                ? L10n.plural(count: moments.count, one: "%lld meeting", other: "%lld meetings")
                : L10n.plural(count: moments.count, one: "%lld moment", other: "%lld moments"),
            L10n.plural(count: segments.count, one: "%lld stretch", other: "%lld stretches"),
            chart.clock(first.start, timeZone: timeZone, locale: locale),
            chart.clock(last, timeZone: timeZone, locale: locale)
        )
    }

    /// What the list says when it has nothing in it.
    public var emptyLine: String {
        if onlyShortSwitches {
            return L10n.string("Switches to other apps too short to list.")
        }
        return step.kind == .meetings
            ? L10n.string("Time in meetings with no app on screen, so there is nothing to list.")
            : L10n.string("Nothing here was summarized on this day.")
    }
}

/// The day under the detail window's strip: from the hour before the day's first stretch to the
/// hour after its last, with an hour label every one, two or three hours from the start.
public struct DayStrip: Sendable, Equatable {
    public let start: Date
    public let end: Date
    /// Hours between two labels.
    public let every: Int

    /// The whole day's stretches, every app, so each bar's strip is drawn to the same scale.
    /// Nil with none.
    public init?(chart: Waterfall, timeZone: TimeZone) {
        let all = chart.stretches.values.flatMap { $0 } + chart.offScreen + chart.waiting
        guard let first = all.map(\.start).min(), let last = all.map(\.end).max() else { return nil }
        self.init(from: first, to: last, timeZone: timeZone)
    }

    public init(from first: Date, to last: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let floor = calendar.dateInterval(of: .hour, for: first)?.start ?? first
        // Never rounded up to the next label: that drew today's strip hours past now.
        let hours = max(1, Int((max(last, first).timeIntervalSince(floor) / 3600).rounded(.up)))
        let every = hours <= 6 ? 1 : hours <= 12 ? 2 : 3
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

    /// The hours labelled above the strip, from its start.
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
    /// What a click on Weeks landed on, when the window was opened from the bar it pinned: the
    /// window scrolls to it and lights its row (UX 26).
    public var landing: WaterfallFocus.Stretch?
    /// The app inside Others that click was about, which the legend opens on (UX 23).
    public var keptApp: String?
    /// Goes up with each opening and each landing, so the same block clicked again lands again.
    public var opening = 0
    /// UX 19: the moment ⌘F opened the window on, which it scrolls to and washes once. Gone as
    /// soon as the window steps to another bar.
    public var found: FoundMoment?

    public init(
        day: String, chart: Waterfall, index: Int, focusIndex: Int? = nil,
        landing: WaterfallFocus.Stretch? = nil, keptApp: String? = nil, found: FoundMoment? = nil
    ) {
        self.day = day
        self.chart = chart
        self.index = index
        self.focusIndex = focusIndex
        self.landing = landing
        self.keptApp = keptApp
        self.found = found
    }

    /// The same bar on the same day, read again (UX 2, UX 20): the bar is found by its app, since
    /// its place in the row can change. Nil when the day no longer has it.
    public func refreshed(with chart: Waterfall) -> WaterfallDetailRequest? {
        guard self.chart.steps.indices.contains(index),
              let found = chart.index(following: self.chart.steps[index]),
              WaterfallDetail(chart: chart, index: found)?.step.minutes ?? 0 > 0
        else { return nil }
        var next = self
        next.chart = chart
        next.index = found
        next.focusIndex = focusIndex.flatMap {
            self.chart.steps.indices.contains($0) ? chart.index(following: self.chart.steps[$0]) : nil
        }
        return next
    }

    /// The focus block to mark on the strip, on the bar it was opened from.
    public var markedFocus: FocusBlock? { focusIndex == index ? chart.focus : nil }

    public var detail: WaterfallDetail? { WaterfallDetail(chart: chart, index: index) }

    /// The key of the app the window opens on, when `keptApp` is one of `detail`'s.
    public func keptKey(in detail: WaterfallDetail) -> String? {
        keptApp.flatMap { name in detail.legend.first { $0.name == name }?.key }
    }

    /// The moment the window opens on, never one that `keptApp` folds away.
    public func landed(in detail: WaterfallDetail) -> WaterfallDetail.Moment? {
        landing.flatMap { detail.moment(covering: $0, key: keptKey(in: detail)) }
    }

    /// The moment the strip's marker stands on as the window opens: the one landed on from Weeks, or
    /// the one ⌘F found.
    public func marked(in detail: WaterfallDetail) -> WaterfallDetail.Moment? {
        if let landed = landed(in: detail) { return landed }
        return found?.row(in: detail).flatMap { row in detail.moments.first { $0.id == row } }
    }

    /// The bar `offset` along, going round from the last to the first and back.
    public func stepped(by offset: Int) -> WaterfallDetailRequest {
        var next = self
        next.index = neighbour(offset) ?? index
        next.landing = nil
        next.keptApp = nil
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
