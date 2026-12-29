import Foundation

/// The Today page's chart: where the day's active time went, as a waterfall (reader redesign).
///
/// The three apps with the most minutes and everything else as **Others**, biggest bar first, each
/// floating from where the one before it ended, and a **Total** bar that rises from zero to the day's active
/// time. When the day has active time no app on screen accounts for — a call taken away from the
/// Mac, which the calendar still counts — a **Meetings** bar carries it, so the stack always lands
/// on the total rather than stopping short of it for no stated reason.
///
/// While nothing can summarize, a **Waiting** bar before Total carries the time recorded since
/// (`adding(waiting:back:now:)`).
///
/// Measured facts only: minutes, a share of the day, three numbers. No bar is better than another.
public struct Waterfall: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case app, others, meetings, waiting, total
    }

    /// One app, or one row inside Others, with its minutes.
    public struct Item: Sendable, Equatable, Hashable {
        public var name: String
        public var minutes: Int
        /// The app key the stats counted it under (`gcal`), which is what picks its colour: a
        /// taxonomy can name an app anything, and the colour must not move when it does.
        public var key: String?

        public init(name: String, minutes: Int, key: String? = nil) {
            self.name = name
            self.minutes = minutes
            self.key = key
        }
    }

    public struct Step: Sendable, Equatable, Identifiable {
        public var kind: Kind
        public var name: String
        /// Where the bar starts and ends on the minute axis.
        public var from: Int
        public var to: Int
        /// Set on app bars only.
        public var colorHex: UInt32?
        /// The app key the bar was counted under, on app bars only: what its summary is found by.
        public var key: String? = nil
        public var id: String { "\(kind.rawValue):\(name)" }
        public var minutes: Int { to - from }
    }

    /// The bars, left to right: the top apps, Others and Meetings (when there is any), biggest
    /// first, then Total.
    public var steps: [Step]
    /// What Others is made of, most minutes first.
    public var others: [Item]
    public var activeMinutes: Int
    public var longestFocusMinutes: Int?
    public var contextSwitches: Int
    /// What you were doing in each app, by app key: the summary of its longest stretch that day
    /// (#357). The tooltip says it under the bar's heading. Empty when the day's blocks were not
    /// read, and then the tooltip carries the share alone.
    public var summaries: [String: String] = [:]
    /// I2: up to `momentLimit` of what you were doing in each app, by app key, in the order you
    /// did them: the summaries of its longest stretches that day. A bar with two or more says
    /// them all, each with the time it started, rather than the one in `summaries`.
    public var moments: [String: [Moment]] = [:]
    /// The detail window (`WaterfallDetail`): every screen stretch of the day by app key, in
    /// time order, each with its summary when it has one. Away and idle blocks are left out.
    public var stretches: [String: [Stretch]] = [:]
    /// What the reader calls each app key in `stretches`, for the apps inside Others and the
    /// rows of Total, which no bar names.
    public var names: [String: String] = [:]
    /// The detail window's Meetings bar: the day's meetings, oldest first, each with its title.
    /// A meeting the calendar and Granola both have is listed once.
    public var meetings: [Stretch] = []
    /// The detail window's Meetings bar: the stretches of meetings no screen block covers, which
    /// is the time the Meetings bar counts. Disjoint, oldest first.
    public var offScreen: [Stretch] = []
    /// The Waiting bar's stretches, oldest first, and what its card says. Empty and nil without
    /// the bar.
    public var waiting: [Stretch] = []
    public var waitingMeaning: String?
    /// The longest focus block itself, so the fact that names its length can also say when it
    /// was and in what. Nil on a day without one, or a chart drawn from bare numbers.
    public var focus: FocusBlock?
    /// Every app's colour by key: the bars', and what the detail window's strip and legend use.
    public var colors: [String: UInt32] = [:]
    /// The day drawn, so a time on the evening before can say which day it was.
    public var day: String?

    /// One screen block: when it ran and what it was summarized as.
    public struct Stretch: Sendable, Equatable {
        public var start: Date
        public var end: Date
        public var text: String?

        public init(start: Date, end: Date, text: String? = nil) {
            self.start = start
            self.end = end
            self.text = text
        }
    }

    /// I2: one summary and when its stretch started.
    public struct Moment: Sendable, Equatable {
        public var start: Date
        public var text: String

        public init(start: Date, text: String) {
            self.start = start
            self.text = text
        }
    }

    /// I2: how many summaries an app bar's tooltip lists at most.
    public static let momentLimit = 3

    /// Below this, the gap between the apps and the active time is rounding, not a meeting.
    public static let meetingsFloor = 5

    public init(
        apps: [Item],
        activeMinutes: Int,
        longestFocusMinutes: Int?,
        contextSwitches: Int,
        topCount: Int = 3,
        week: AppColors = AppColors(),
        offScreenMinutes: Int? = nil
    ) {
        let mostFirst: (Item, Item) -> Bool = { $0.minutes == $1.minutes ? $0.name < $1.name : $0.minutes > $1.minutes }
        let counted = apps.filter { $0.minutes > 0 }
        // `other` is not an app: it is the describer's word for one it could not name, or the
        // aggregator's tail of apps past its limit. It goes inside Others, with the apps past the
        // top, so the chart never draws an "Other" bar beside the "Others" one.
        let isOther: (Item) -> Bool = { $0.key == StatsAggregator.otherKey }
        let sorted = counted.filter { !isOther($0) }.sorted(by: mostFirst)
        let top = Array(sorted.prefix(topCount))
        // The leftovers come last whatever their size: they are not an app beside the others.
        var rest = Array(sorted.dropFirst(topCount)) + counted.filter(isOther)
        // What the apps leave of the active time is meetings with nothing on screen, never more
        // than there were (`offScreenMinutes`), and switches too short for a stretch of their own.
        let gap = activeMinutes - (top + rest).reduce(0) { $0 + $1.minutes }
        let meetingMinutes = offScreenMinutes.map { min(gap, $0) } ?? gap
        if gap - meetingMinutes >= Waterfall.meetingsFloor {
            rest.append(Item(name: ReaderShellCopy.shortSwitches, minutes: gap - meetingMinutes))
        }
        // The week's top apps first, so the colours Weeks names never move, then biggest first.
        let id: (Item) -> String = { $0.key ?? $0.name }
        let weekTop = week.order.prefix(WeekCalendar.topAppCount)
        let leaders = weekTop.flatMap { name in sorted.filter { $0.name == name } }
        let colors = AppPalette.assign((leaders + sorted).map { (id($0), $0.name) }, preferring: week.byKey)
        // Every bar but Total, biggest first, so a Meetings bar or Others can open the chart.
        var bars: [(kind: Kind, name: String, minutes: Int, colorHex: UInt32?, key: String?)] = top.map {
            (.app, $0.name, $0.minutes, colors[id($0)], $0.key)
        }
        let othersMinutes = rest.reduce(0) { $0 + $1.minutes }
        // An Others with nothing in it is not drawn: a flat "Others 0m" bar says nothing.
        if othersMinutes > 0 {
            bars.append((.others, ReaderShellCopy.others, othersMinutes, nil, nil))
        }
        if meetingMinutes >= Waterfall.meetingsFloor {
            bars.append((.meetings, ReaderShellCopy.meetings, meetingMinutes, nil, nil))
        }
        let ordered = bars.enumerated()
            .sorted { a, b in
                a.element.minutes == b.element.minutes ? a.offset < b.offset : a.element.minutes > b.element.minutes
            }
            .map(\.element)
        var steps: [Step] = []
        var cumulative = 0
        for bar in ordered {
            steps.append(Step(
                kind: bar.kind, name: bar.name, from: cumulative, to: cumulative + bar.minutes,
                colorHex: bar.colorHex, key: bar.key
            ))
            cumulative += bar.minutes
        }
        steps.append(Step(kind: .total, name: ReaderShellCopy.total, from: 0, to: activeMinutes))
        self.steps = steps
        self.others = rest
        self.activeMinutes = activeMinutes
        self.longestFocusMinutes = longestFocusMinutes
        self.contextSwitches = contextSwitches
        self.colors = colors
    }

    /// An app's colour, on its bar and everywhere the detail window draws it.
    public func colorHex(forKey key: String) -> UInt32 {
        colors[key] ?? AppPalette.hex(forApp: names[key] ?? key, key: key)
    }

    /// The day's chart from its stats, apps named the way the rest of the reader names them.
    /// Nil for a day with no active time — there is nothing to draw.
    ///
    /// - Parameter blocks: the day's blocks, for what each bar's tooltip says you were doing.
    ///   A real day and the sample week both come through here, with the store's blocks.
    /// - Parameter week: the colours of the week the day is in.
    /// - Parameter now: cuts a calendar meeting still running or still to come at this moment,
    ///   as the stats do, so today's strip and times stop at now.
    public static func of(
        _ stats: DailyStats, labels: TimelineLabels, blocks: [ActivityBlock] = [],
        week: AppColors = AppColors(), now: Date? = nil
    ) -> Waterfall? {
        guard stats.activeMinutes > 0 else { return nil }
        let blocks = StatsAggregator.clippedToNow(blocks, now: now)
        let apps = stats.byApp.map { slice -> Item in
            Item(name: name(of: slice, labels: labels), minutes: slice.minutes, key: slice.key)
        }
        let (meetings, offScreen) = meetingStretches(of: blocks)
        let offScreenSeconds = offScreen.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
        var chart = Waterfall(
            apps: apps,
            activeMinutes: stats.activeMinutes,
            longestFocusMinutes: stats.longestFocusBlock?.minutes,
            contextSwitches: stats.contextSwitches,
            week: week,
            offScreenMinutes: blocks.isEmpty ? nil : StatsAggregator.minutes(offScreenSeconds)
        )
        chart.day = stats.day
        chart.summaries = summaries(of: blocks)
        chart.moments = moments(of: blocks)
        chart.stretches = stretches(of: blocks)
        chart.names = Dictionary(uniqueKeysWithValues: chart.stretches.keys.map { ($0, ReaderShellCopy.appName($0, labels: labels)) })
        (chart.meetings, chart.offScreen) = (meetings, offScreen)
        chart.focus = stats.longestFocusBlock
        if let key = chart.focus?.appKey { chart.names[key] = ReaderShellCopy.appName(key, labels: labels) }
        // The apps the stats folded into one row have no item of their own, and still a stretch.
        // They pick after the ones that have.
        let folded = chart.stretches.keys.filter { chart.colors[$0] == nil && $0 != StatsAggregator.otherKey }
        chart.colors = AppPalette.assign(
            (chart.colors.keys.sorted() + folded.sorted()).map { ($0, chart.names[$0] ?? $0) },
            preferring: week.byKey.merging(chart.colors) { $1 })
        return chart
    }

    /// The day's meetings and the part of them with no app on screen. A meeting block (calendar,
    /// Granola) counts as active time; where no screen block sits under it, that time is the
    /// Meetings bar's. Away and idle blocks are left out, as in `stretches(of:)`.
    public static func meetingStretches(of blocks: [ActivityBlock]) -> (meetings: [Stretch], offScreen: [Stretch]) {
        let active = blocks.filter { !StatsAggregator.isInactive($0) && $0.endAt > $0.startAt }
        let meetingBlocks = active.filter { $0.source != .screen }.sorted { $0.startAt < $1.startAt }
        var meetings: [Stretch] = []
        var seen = Set<String>()
        for block in meetingBlocks {
            let title = block.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = title?.isEmpty == false ? title : nil
            let id = "\(block.startAt.timeIntervalSince1970)|\(text?.lowercased() ?? "")"
            guard seen.insert(id).inserted else { continue }
            meetings.append(Stretch(start: block.startAt, end: block.endAt, text: text))
        }
        let covered = union(active.filter { $0.source == .screen }.map { Stretch(start: $0.startAt, end: $0.endAt) })
        let offScreen = union(meetingBlocks.map { Stretch(start: $0.startAt, end: $0.endAt) })
            .flatMap { subtract(covered, from: $0) }
        return (meetings, offScreen)
    }

    /// Overlapping stretches merged into disjoint ones, in order.
    static func union(_ stretches: [Stretch]) -> [Stretch] {
        var merged: [Stretch] = []
        for stretch in stretches.filter({ $0.end > $0.start }).sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, stretch.start <= last.end {
                merged[merged.count - 1].end = max(last.end, stretch.end)
            } else {
                merged.append(Stretch(start: stretch.start, end: stretch.end))
            }
        }
        return merged
    }

    /// What is left of `stretch` once the disjoint, ordered `holes` are cut out of it.
    static func subtract(_ holes: [Stretch], from stretch: Stretch) -> [Stretch] {
        var left: [Stretch] = []
        var cursor = stretch.start
        for hole in holes where hole.end > cursor && hole.start < stretch.end {
            if hole.start > cursor { left.append(Stretch(start: cursor, end: hole.start)) }
            cursor = max(cursor, hole.end)
        }
        if cursor < stretch.end { left.append(Stretch(start: cursor, end: stretch.end)) }
        return left
    }

    /// Every screen block by app key, oldest first. A block's summary is kept only when it says
    /// something; away and idle blocks are left out, as in `summaries(of:)`.
    public static func stretches(of blocks: [ActivityBlock]) -> [String: [Stretch]] {
        var byApp: [String: [Stretch]] = [:]
        for block in blocks where block.source == .screen && !StatsAggregator.isInactive(block) {
            guard block.endAt > block.startAt else { continue }
            let text = block.summaryMd?.trimmingCharacters(in: .whitespacesAndNewlines)
            byApp[block.appKey, default: []].append(
                Stretch(start: block.startAt, end: block.endAt, text: text?.isEmpty == false ? text : nil)
            )
        }
        return byApp.mapValues { $0.sorted { $0.start < $1.start } }
    }

    /// For each app key, the summary of the longest screen block with one, the earlier of two
    /// the same length. Away and idle blocks say nothing about an app and are left out.
    public static func summaries(of blocks: [ActivityBlock]) -> [String: String] {
        var best: [String: ActivityBlock] = [:]
        for block in blocks where block.source == .screen && !StatsAggregator.isInactive(block) {
            guard let text = block.summaryMd?.trimmingCharacters(in: .whitespacesAndNewlines),
                !text.isEmpty
            else { continue }
            let length = block.endAt.timeIntervalSince(block.startAt)
            if let kept = best[block.appKey] {
                let keptLength = kept.endAt.timeIntervalSince(kept.startAt)
                if keptLength > length || (keptLength == length && kept.startAt <= block.startAt) {
                    continue
                }
            }
            best[block.appKey] = block
        }
        return best.compactMapValues { block in
            block.summaryMd?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// I2: for each app key, the summaries of its `limit` longest screen stretches, in time
    /// order. The same sentence twice is said once (the longer stretch's), and away and idle
    /// blocks are left out, as in `summaries(of:)`.
    public static func moments(of blocks: [ActivityBlock], limit: Int = momentLimit) -> [String: [Moment]] {
        var byApp: [String: [ActivityBlock]] = [:]
        for block in blocks where block.source == .screen && !StatsAggregator.isInactive(block) {
            guard let text = block.summaryMd?.trimmingCharacters(in: .whitespacesAndNewlines),
                !text.isEmpty
            else { continue }
            byApp[block.appKey, default: []].append(block)
        }
        return byApp.mapValues { blocks in
            let longestFirst = blocks.sorted { lhs, rhs in
                let left = lhs.endAt.timeIntervalSince(lhs.startAt)
                let right = rhs.endAt.timeIntervalSince(rhs.startAt)
                return left == right ? lhs.startAt < rhs.startAt : left > right
            }
            var said = Set<String>()
            var kept: [Moment] = []
            for block in longestFirst where kept.count < limit {
                let text = block.summaryMd?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard said.insert(text).inserted else { continue }
                kept.append(Moment(start: block.startAt, text: text))
            }
            return kept.sorted { $0.start < $1.start }
        }
    }

    /// I2: what an app bar's tooltip lists, oldest first, when there are two or more to say;
    /// empty for any other bar, and for an app with one summary or none (its `summary(for:)`).
    public func moments(for step: Step) -> [Moment] {
        guard step.kind == .app, let key = step.key, let list = moments[key], list.count > 1 else { return [] }
        return list
    }

    /// What you were doing in an app bar's app, or nil for any other bar or an app with no summary.
    public func summary(for step: Step) -> String? {
        guard step.kind == .app, let key = step.key else { return nil }
        return summaries[key]
    }

    /// The bar the tour's moment stop opens (#357): the biggest app bar that says what you were
    /// doing, else the biggest app bar, else the first. Bars are biggest first, so on a scattered
    /// evening Others or Meetings can lead, and the stop promises an app with a sentence in it.
    /// Nil only for a chart with no bars.
    public var momentIndex: Int? {
        guard !steps.isEmpty else { return nil }
        return steps.firstIndex { summary(for: $0) != nil }
            ?? steps.firstIndex { $0.kind == .app } ?? 0
    }

    /// `StatsAggregator` folds the apps past its limit into one `other (N more)` row; that row is
    /// named here as what it is.
    static func name(of slice: Slice, labels: TimelineLabels) -> String {
        if slice.key == StatsAggregator.otherKey, slice.name.hasPrefix("other (") {
            let digits = slice.name.filter(\.isNumber)
            return ReaderShellCopy.moreApps(Int(digits) ?? 0)
        }
        return ReaderShellCopy.appName(slice.key, labels: labels)
    }

    // MARK: Reading the chart (E2)

    /// The bar whose column holds `x`, on a plot `width` wide: the whole column, gaps included,
    /// so the pointer crossing between two bars, or over a bar one point tall, never finds
    /// nothing. Nil only for a chart with no bars or no width.
    public func column(atX x: Double, width: Double) -> Int? {
        guard !steps.isEmpty, width > 0 else { return nil }
        let index = Int((x / width * Double(steps.count)).rounded(.down))
        return min(steps.count - 1, max(0, index))
    }

    /// The bar ← or → lands on from `index` (nil: none open yet, so the first or last bar),
    /// stopping at either end rather than wrapping.
    public func bar(from index: Int?, by offset: Int) -> Int? {
        guard !steps.isEmpty else { return nil }
        let start = index ?? (offset > 0 ? -1 : steps.count)
        return min(steps.count - 1, max(0, start + offset))
    }

    /// Whether focus landing on the chart gives it ← →, by the key pressed just then: Tab, either
    /// way round, and nothing else. A click, or a window coming to the front, leaves them the days'.
    public static func takesKeys(focusedBy keyCode: UInt16?) -> Bool { keyCode == 48 }

    /// Where a bar went when the same day was read again: the slot that now holds `step`, or the
    /// Others bar when its app was folded into it. Nil when the bar is gone.
    public func index(following step: Step) -> Int? {
        if let same = steps.firstIndex(where: { $0.id == step.id }) { return same }
        guard step.kind == .app, others.contains(where: { $0.name == step.name }) else { return nil }
        return steps.firstIndex { $0.kind == .others }
    }

    /// Whether a bar Weeks pinned lets go: once the pointer has moved, by more than a hand
    /// resting on the mouse does, and is over another column.
    public static func releasesPin(_ pinned: Int, column: Int, travelled: Double) -> Bool {
        column != pinned && travelled >= pinSlack
    }

    /// In points: a pointer that moved less than this since the pin has not moved.
    public static let pinSlack = 1.5

    // MARK: The longest focus block

    /// The bar the longest focus block belongs to: its app's, or Others when no bar names it.
    public var focusBar: Int? {
        guard let focus else { return nil }
        return steps.firstIndex { $0.kind == .app && $0.key == focus.appKey }
            ?? steps.firstIndex { $0.kind == .others }
    }

    /// When the longest focus block ran: `09:30-10:45`, or `Monday 23:30-01:00`.
    public func focusRange(timeZone: TimeZone, locale: Locale = Format.fixed) -> String? {
        guard let focus else { return nil }
        return clock(focus.start, timeZone: timeZone, locale: locale)
            + "-" + clock(focus.end, timeZone: timeZone, locale: locale)
    }

    /// Whether the focus block's clock times span more than the minutes it counts: short switches
    /// to other apps inside it are left out, as they are of its app's bar.
    public var focusSkips: Bool {
        guard let focus else { return false }
        return focus.end.timeIntervalSince(focus.start) / 60 - Double(focus.minutes) >= 1
    }

    /// `23:40`, or `Monday 23:40` when that is not on the day drawn: a stretch that ran over
    /// midnight belongs to the day it ended in, and its start read as this evening's.
    func clock(_ date: Date, timeZone: TimeZone, locale: Locale) -> String {
        let clock = Format.clock(date, timeZone: timeZone, locale: locale)
        guard let day, let range = DayBoundaries.range(day: day, timeZone: timeZone),
              date < range.start || date > range.end else { return clock }
        return "\(Format.weekday(date, timeZone: timeZone, locale: locale)) \(clock)"
    }

    /// The first start and the last end of the day's active time: `09:00 to 17:10`.
    public func dayRange(timeZone: TimeZone, locale: Locale = Format.fixed) -> String? {
        let all = stretches.values.flatMap { $0 } + meetings + waiting
        guard let start = all.map(\.start).min(), let end = all.map(\.end).max() else { return nil }
        return L10n.format(
            "%1$@ to %2$@",
            clock(start, timeZone: timeZone, locale: locale),
            clock(end, timeZone: timeZone, locale: locale)
        )
    }

    // MARK: The axis

    private var tallest: Int { max(steps.map(\.to).max() ?? 0, activeMinutes) }

    /// How far apart the gridlines are: a quarter of an hour on a day up to an hour long, half
    /// an hour up to two, an hour up to four, then two hours. An hour's day on a two-hour step
    /// had a single line, at zero.
    public var tickStep: Int {
        switch tallest {
        case ...60: return 15
        case ...120: return 30
        case ...240: return 60
        default: return 120
        }
    }

    /// The top of the axis: on a short day the tallest bar rounded up to a gridline, so it fills
    /// the plot; past four hours the bar plus a little headroom, rounded up to an hour.
    public var scaleMinutes: Int {
        guard tallest > 240 else {
            return max(tickStep, (tallest + tickStep - 1) / tickStep * tickStep)
        }
        return Int((Double(tallest) / 60 + 0.4).rounded(.up)) * 60
    }

    /// The gridlines, zero included.
    public var ticks: [Int] { Array(stride(from: 0, through: scaleMinutes, by: tickStep)) }

    /// A gridline's label: `15m`, `1h 30m`, `2h`. Zero takes the unit of the lines above it.
    public func tickLabel(_ minutes: Int) -> String {
        if minutes == 0 { return tickStep < 60 ? "0m" : "0h" }
        return minutes.isMultiple(of: 60) ? Waterfall.hours(minutes) : Waterfall.duration(minutes)
    }

    // MARK: Words

    public static func duration(_ minutes: Int) -> String {
        minutes > 0 ? StatsAggregator.duration(minutes) : "0m"
    }

    public static func hours(_ minutes: Int) -> String { "\(minutes / 60)h" }

    /// `Active time`, `Longest focus block`, `Context switches` and their values.
    public var facts: [(label: String, value: String)] {
        [
            (ReaderShellCopy.activeTime, Waterfall.duration(activeMinutes)),
            (ReaderShellCopy.longestFocus, longestFocusMinutes.map(Waterfall.duration) ?? L10n.string("none")),
            (ReaderShellCopy.contextSwitches, String(contextSwitches)),
        ]
    }

    /// A whole percentage of the day's active time.
    public func percent(_ step: Step) -> Int {
        guard activeMinutes > 0 else { return 0 }
        return Int((Double(step.minutes) / Double(activeMinutes) * 100).rounded())
    }

    /// What a bar's tooltip lists under its heading: Others its apps.
    /// App and Meetings bars carry a sentence instead (`sentence(for:)`), and Total the day's
    /// start and end (`dayRange`): the three facts are already printed above the chart.
    public func rows(for step: Step) -> [(label: String, value: String)] {
        switch step.kind {
        case .others: return others.map { ($0.name, Waterfall.duration($0.minutes)) }
        case .app, .meetings, .waiting, .total: return []
        }
    }

    public func sentence(for step: Step) -> String? {
        switch step.kind {
        case .app: return ReaderShellCopy.share(percent(step))
        case .meetings: return ReaderShellCopy.share(percent(step)) + "\n" + ReaderShellCopy.meetingsMeaning
        case .waiting: return waitingMeaning
        case .others, .total: return nil
        }
    }
}
