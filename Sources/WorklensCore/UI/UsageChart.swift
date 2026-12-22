import Foundation

/// Settings → Usage's 30-day chart, worked out in full whenever the ledger is read, so opening the
/// page or moving the pointer across it computes nothing: every bar's segments, height, card and
/// spoken value in every unit, and every unit's axis, are here already.
public struct UsageChart: Sendable, Equatable {
    /// One day's bar in every unit.
    public struct Bar: Sendable, Equatable, Identifiable {
        public let day: String
        public let isToday: Bool
        /// Under the bar every seventh day and on today: `20 Nov`, `Today`; nil elsewhere.
        public let axisLabel: String?
        /// What VoiceOver calls the day.
        public let spokenDay: String
        public let segments: [UsageSummary.Metric: [UsageSummary.Segment]]
        public let totals: [UsageSummary.Metric: Double]
        public let tooltips: [UsageSummary.Metric: UsageSummary.Tooltip]
        public var id: String { day }

        public func segments(_ metric: UsageSummary.Metric) -> [UsageSummary.Segment] { segments[metric] ?? [] }
        public func total(_ metric: UsageSummary.Metric) -> Double { totals[metric] ?? 0 }

        /// UX 42: something was summarized or spent on the day, so a click on it opens it on Today.
        public var opensDay: Bool { totals.values.contains { $0 > 0 } }

        /// What VoiceOver calls opening it: `Open Thursday, December 18`.
        public func openLabel(timeZone: TimeZone = .current, locale: Locale = .autoupdatingCurrent) -> String {
            ReaderShellCopy.openDay(ReaderShellCopy.dayTitle(day, timeZone: timeZone, locale: locale))
        }

        /// The card's figures read out: `57 screenshots, Claude plan 57 screenshots`.
        public func spokenValue(_ metric: UsageSummary.Metric) -> String {
            guard let tip = tooltips[metric] else { return "" }
            if let empty = tip.empty { return empty }
            return ([tip.value] + tip.rows.map { "\($0.label) \($0.value)" }).joined(separator: ", ")
        }
    }

    /// Oldest first, ending with today.
    public let bars: [Bar]
    /// Each unit's axis stops, 0 first.
    public let ticks: [UsageSummary.Metric: [Double]]
    /// Each unit's axis labels, one per stop.
    public let tickLabels: [UsageSummary.Metric: [String]]
    /// The summarizers the legend names, in stack order.
    public let legend: [String]

    public static let empty = UsageChart(bars: [], ticks: [:], tickLabels: [:], legend: [])

    init(bars: [Bar], ticks: [UsageSummary.Metric: [Double]], tickLabels: [UsageSummary.Metric: [String]], legend: [String]) {
        self.bars = bars
        self.ticks = ticks
        self.tickLabels = tickLabels
        self.legend = legend
    }

    public init(
        history: [DailySpend], providers: [String: [String: ProviderUsage]], today: String,
        order: [SummaryProvider], timeZone: TimeZone = .current, locale: Locale = .autoupdatingCurrent
    ) {
        let days = UsageSummary.days(history, providers: providers, today: today, timeZone: timeZone)
        let stack = UsageSummary.stackOrder(days)
        let metrics = UsageSummary.Metric.allCases
        var ticks: [UsageSummary.Metric: [Double]] = [:]
        var labels: [UsageSummary.Metric: [String]] = [:]
        for metric in metrics {
            let peak = days.map { UsageSummary.total($0, metric: metric) }.max() ?? 0
            let stops = UsageSummary.ticks(peak: peak, metric: metric)
            ticks[metric] = stops
            labels[metric] = stops.map { UsageSummary.tickLabel($0, metric: metric, locale: locale) }
        }
        bars = days.enumerated().map { index, day in
            let isToday = day.day == today
            let date = DayBoundaries.range(day: day.day, timeZone: timeZone)?.start
            let axisLabel: String? = isToday
                ? L10n.string("Today")
                : index % 7 == 1 ? date.map { Format.shortDate($0, timeZone: timeZone, locale: locale) } ?? day.day : nil
            var segments: [UsageSummary.Metric: [UsageSummary.Segment]] = [:]
            var totals: [UsageSummary.Metric: Double] = [:]
            var tooltips: [UsageSummary.Metric: UsageSummary.Tooltip] = [:]
            for metric in metrics {
                segments[metric] = UsageSummary.segments(day, metric: metric, order: stack)
                totals[metric] = UsageSummary.total(day, metric: metric)
                tooltips[metric] = UsageSummary.tooltip(
                    day, metric: metric, order: stack, today: today, timeZone: timeZone, locale: locale)
            }
            return Bar(
                day: day.day, isToday: isToday, axisLabel: axisLabel,
                spokenDay: tooltips[.screenshots]?.title ?? day.day,
                segments: segments, totals: totals, tooltips: tooltips
            )
        }
        self.ticks = ticks
        tickLabels = labels
        legend = UsageSummary.legend(days, order: order)
    }
}
