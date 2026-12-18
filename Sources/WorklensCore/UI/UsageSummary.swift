import Foundation

/// Settings → Usage (#286): today's spend against the budget, and the 30-day bar chart. The page
/// draws bars; which days there are, what each is made of and where the axis stops are here.
public enum UsageSummary {
    /// One bar: a local day, what summaries and reports cost on it, and anything else, plus each
    /// summarizer's share of it (C4).
    public struct Day: Sendable, Equatable, Identifiable {
        public let day: String
        public let summariesUSD: Double
        public let reportsUSD: Double
        public let otherUSD: Double
        /// Keyed by `llm_calls.provider`: describe calls only.
        public let providers: [String: ProviderUsage]
        public var id: String { day }
        public var totalUSD: Double { summariesUSD + reportsUSD + otherUSD }

        public init(
            day: String, summariesUSD: Double, reportsUSD: Double, otherUSD: Double,
            providers: [String: ProviderUsage] = [:]
        ) {
            self.day = day
            self.summariesUSD = summariesUSD
            self.reportsUSD = reportsUSD
            self.otherUSD = otherUSD
            self.providers = providers
        }
    }

    /// `count` consecutive local days ending with `today`, oldest first. A day the ledger has no
    /// row for is a zero bar, so the chart's spacing is the calendar's and a quiet weekend shows
    /// as a gap rather than disappearing.
    public static func days(
        _ history: [DailySpend], providers: [String: [String: ProviderUsage]] = [:], today: String,
        count: Int = 30, timeZone: TimeZone = .current
    ) -> [Day] {
        let byDay = Dictionary(history.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        return (0..<count).reversed().compactMap { back in
            guard let day = DayBoundaries.shift(day: today, by: -back, timeZone: timeZone) else { return nil }
            let split = providers[day] ?? [:]
            guard let spend = byDay[day] else {
                return Day(day: day, summariesUSD: 0, reportsUSD: 0, otherUSD: 0, providers: split)
            }
            // `costUsd` is the ledger's total; whatever no named purpose accounts for is "other",
            // so the three always add up to the day.
            let other = max(0, spend.costUsd - spend.describeUSD - spend.reportsUSD)
            return Day(
                day: day, summariesUSD: spend.describeUSD, reportsUSD: spend.reportsUSD, otherUSD: other,
                providers: split)
        }
    }

    // MARK: The chart's unit (C4)

    /// What the 30 bars measure. Screenshots by default: on a plan every day is $0.
    public enum Metric: String, CaseIterable, Sendable {
        case screenshots
        case tokens
        case dollars

        public var title: String {
            switch self {
            case .screenshots: L10n.string("Screenshots")
            case .tokens: L10n.string("Tokens")
            case .dollars: L10n.string("Dollars")
            }
        }
    }

    /// The stack key for a day's dollars that no summarizer accounts for: reports from before
    /// they were cut, and anything else.
    public static let otherKey = "other"

    /// One part of a stacked bar.
    public struct Segment: Sendable, Equatable, Identifiable {
        public let key: String
        public let value: Double
        public var id: String { key }
    }

    /// The order the bars stack in, bottom up: Claude, ChatGPT, Gemini, then any other
    /// summarizer in the window, then `otherKey`. The same for every day, so a colour never
    /// changes place between bars.
    public static func stackOrder(_ days: [Day]) -> [String] {
        let known = SummaryProviders.defaultOrder.map(\.rawValue)
        let extra = Set(days.flatMap(\.providers.keys)).subtracting(known).sorted()
        return known + extra + [otherKey]
    }

    /// One provider's share of a day in `metric`.
    public static func value(_ usage: ProviderUsage?, metric: Metric) -> Double {
        guard let usage else { return 0 }
        switch metric {
        case .screenshots: return Double(usage.screenshots)
        case .tokens: return Double(usage.promptTokens + usage.outputTokens)
        case .dollars: return usage.costUSD
        }
    }

    /// The day's bar, one segment per key in `order` (zero ones included, so each keeps its
    /// identity as the unit changes). In dollars, `otherKey` holds what no summarizer accounts for.
    public static func segments(_ day: Day, metric: Metric, order: [String]) -> [Segment] {
        let providerUSD = day.providers.values.reduce(0) { $0 + $1.costUSD }
        return order.map { key in
            if key == otherKey {
                // Below a millionth of a dollar is rounding between the two sums, not spend.
                let rest = day.totalUSD - providerUSD
                return Segment(key: key, value: metric == .dollars && rest > 0.000_001 ? rest : 0)
            }
            return Segment(key: key, value: value(day.providers[key], metric: metric))
        }
    }

    /// How tall the day's bar is in `metric`.
    public static func total(_ day: Day, metric: Metric) -> Double {
        switch metric {
        case .dollars: return max(day.totalUSD, day.providers.values.reduce(0) { $0 + $1.costUSD })
        default: return day.providers.values.reduce(0) { $0 + value($1, metric: metric) }
        }
    }

    /// The axis stops: 0, then a round step (1, 2 or 5 of a power of ten, never under a cent or
    /// under one) up to the first stop at or above the tallest bar, at least three of them. No
    /// 2.5 step, so a peak near $0.07 labels `$0.02 $0.04 $0.06 $0.08` rather than half cents
    /// that round off their gridlines.
    public static func ticks(peak: Double, metric: Metric) -> [Double] {
        guard peak > 0 else {
            switch metric {
            case .dollars: return [0, 0.25, 0.5, 0.75]
            case .screenshots: return [0, 10, 20, 30]
            case .tokens: return [0, 10_000, 20_000, 30_000]
            }
        }
        let least = metric == .dollars ? 0.01 : 1
        let raw = peak / 4
        let magnitude = pow(10, floor(log10(max(raw, least))))
        let step = max(least, [1, 2, 5, 10].map { $0 * magnitude }.first { $0 >= raw } ?? raw)
        let count = max(3, Int((peak / step - 1e-9).rounded(.up)))
        return (0...count).map { (Double($0) * step * 1_000_000).rounded() / 1_000_000 }
    }

    /// The bar under the pointer. `x` is in the chart's own space, where bar `i` fills
    /// `leading + i * step ..< leading + (i + 1) * step`; a pointer over the axis or past the
    /// last bar settles on the nearest one. Nil with no bars or no width.
    public static func barIndex(atX x: Double, leading: Double, step: Double, count: Int) -> Int? {
        guard count > 0, step > 0, x.isFinite else { return nil }
        let raw = ((x - leading) / step).rounded(.down)
        return Int(min(Double(count - 1), max(0, raw)))
    }

    /// The dollar axis for a set of days.
    public static func ticks(for days: [Day]) -> [Double] {
        ticks(peak: days.map(\.totalUSD).max() ?? 0, metric: .dollars)
    }

    /// An axis label: `$0.04`, `150`, `400k`.
    public static func tickLabel(_ value: Double, metric: Metric, locale: Locale = .autoupdatingCurrent) -> String {
        switch metric {
        case .dollars: return Format.money(value, locale: locale)
        case .screenshots: return Format.count(Int(value.rounded()), locale: locale)
        case .tokens: return Format.tokens(Int(value.rounded()), locale: locale)
        }
    }

    /// A figure in words: `193 screenshots`, `547k tokens`, `$0.07`.
    public static func amount(_ value: Double, metric: Metric, locale: Locale = .autoupdatingCurrent) -> String {
        switch metric {
        case .dollars: return Format.money(value, locale: locale)
        case .screenshots:
            return L10n.plural(count: Int(value.rounded()), one: "%lld screenshot", other: "%lld screenshots")
        case .tokens: return L10n.format("%@ tokens", Format.tokens(Int(value.rounded()), locale: locale))
        }
    }

    /// The hover over one bar: the day, its total, and a row per summarizer that did anything.
    public struct Tooltip: Sendable, Equatable {
        public struct Row: Sendable, Equatable {
            public let key: String
            public let label: String
            public let value: String
        }

        public let title: String
        public let value: String
        public let rows: [Row]
        /// `Nothing summarized` for a quiet day, nil otherwise.
        public let empty: String?
    }

    public static func tooltip(
        _ day: Day, metric: Metric, order: [String], today: String,
        timeZone: TimeZone = .current, locale: Locale = .autoupdatingCurrent
    ) -> Tooltip {
        let title = label(day: day.day, today: today, timeZone: timeZone, locale: locale)
        let active = order.filter { key in
            guard let usage = day.providers[key] else { return false }
            return usage.screenshots > 0 || usage.costUSD > 0
        }
        guard !active.isEmpty || day.totalUSD > 0 else {
            return Tooltip(title: title, value: "", rows: [], empty: L10n.string("Nothing summarized"))
        }
        var rows = active.map { key in
            let onPlan = metric == .dollars && SummaryProvider(rawValue: key)?.tool != nil
            return Tooltip.Row(
                key: key, label: providerTitle(key),
                value: onPlan
                    ? L10n.string("on your plan")
                    : amount(value(day.providers[key], metric: metric), metric: metric, locale: locale))
        }
        if metric == .dollars {
            // Anything that rounds to $0.0000 is the sums' rounding, not spend.
            if day.reportsUSD >= 0.000_05 {
                rows.append(.init(key: otherKey, label: L10n.string("Reports"), value: Format.money(day.reportsUSD, locale: locale)))
            }
            if day.otherUSD >= 0.000_05 {
                rows.append(.init(key: otherKey, label: L10n.string("Other"), value: Format.money(day.otherUSD, locale: locale)))
            }
        }
        return Tooltip(
            title: title, value: amount(total(day, metric: metric), metric: metric, locale: locale),
            rows: rows, empty: nil)
    }

    /// The summarizers the legend names: those in the order and any that summarized in the
    /// window, in stack order.
    public static func legend(_ days: [Day], order: [SummaryProvider]) -> [String] {
        let named = Set(order.map(\.rawValue))
        let busy = Set(days.flatMap { $0.providers.filter { $0.value.calls > 0 || $0.value.costUSD > 0 }.keys })
        return stackOrder(days).filter { $0 != otherKey && (named.contains($0) || busy.contains($0)) }
    }

    /// Under the big figure: `of a $2.00 daily budget · $1.58 left`, or what is over, or that no
    /// budget is set.
    public static func budgetLine(spent: Double, budget: Double, locale: Locale = .autoupdatingCurrent) -> String {
        guard budget > 0 else { return L10n.string("spent today · no daily budget") }
        let money = { Format.money($0, locale: locale) }
        if spent > budget {
            return L10n.format("spent today of a %@ daily budget · over budget", money(budget))
        }
        return L10n.format("spent today of a %@ daily budget · %@ left", money(budget), money(budget - spent))
    }

    /// How full the meter is: 0 with no budget, never past 1.
    public static func fraction(spent: Double, budget: Double) -> Double {
        guard budget > 0 else { return 0 }
        return min(1, max(0, spent / budget))
    }

    // MARK: The big figure (C2)

    /// What the page leads with. On a plan a call costs $0, so with a plan first in the order the
    /// big figure is the screenshots summarized today; with Gemini first (or alone) it is still
    /// the dollars against the budget.
    public enum Hero: Equatable, Sendable {
        /// `150`, `screenshots summarized today`, and `392k tokens sent and 31k returned, on your
        /// Claude plan` once that plan has summarized something today.
        case screenshots(count: Int, line: String, tokens: String?)
        /// The dollar figure and its budget line, plus `and 38 screenshots on your Claude plan`
        /// when a plan later in the order summarized some today.
        case dollars(spent: Double, line: String, plans: String?, fraction: Double)

        /// Which of the two, for a transition keyed on the change rather than on the figures.
        public var isScreenshots: Bool {
            if case .screenshots = self { return true }
            return false
        }
    }

    public static func hero(
        order: [SummaryProvider], usage: [String: ProviderUsage], spent: Double, budget: Double,
        locale: Locale = .autoupdatingCurrent
    ) -> Hero {
        if let first = order.first, first.tool != nil {
            let count = usage.values.reduce(0) { $0 + $1.screenshots }
            let line = count == 1
                ? L10n.string("screenshot summarized today")
                : L10n.string("screenshots summarized today")
            var tokens: String?
            if let plan = usage[first.rawValue], plan.calls > 0 {
                tokens = L10n.format(
                    "%@ tokens sent and %@ returned, on your %@ plan",
                    Format.tokens(plan.promptTokens, locale: locale),
                    Format.tokens(plan.outputTokens, locale: locale),
                    SummaryConnection.name(first))
            }
            return .screenshots(count: count, line: line, tokens: tokens)
        }
        let plans = order.filter { $0.tool != nil && (usage[$0.rawValue]?.screenshots ?? 0) > 0 }
        let shots = plans.reduce(0) { $0 + (usage[$1.rawValue]?.screenshots ?? 0) }
        var planLine: String?
        if shots > 0 {
            let counted = L10n.plural(count: shots, one: "%lld screenshot", other: "%lld screenshots")
            planLine = plans.count == 1
                ? L10n.format("and %@ on your %@ plan", counted, SummaryConnection.name(plans[0]))
                : L10n.format("and %@ on your plans", counted)
        }
        return .dollars(
            spent: spent, line: budgetLine(spent: spent, budget: budget, locale: locale),
            plans: planLine, fraction: fraction(spent: spent, budget: budget))
    }

    /// Whether the order has a plan in it: then the budget holds only Gemini, and summarizing
    /// never stops for it.
    public static func hasPlan(_ order: [SummaryProvider]) -> Bool {
        order.contains { $0.tool != nil }
    }

    /// The Gemini group: shown while Gemini is in the order, or once it has spent anything today.
    public static func showsBudget(order: [SummaryProvider], spent: Double) -> Bool {
        order.isEmpty || order.contains(.gemini) || spent > 0
    }

    /// Under "Daily budget": what really happens once it is spent, given the order. A plan ahead
    /// of Gemini keeps summarizing; a plan after it takes over; with no plan, screenshots wait.
    public static func budgetDetail(
        order: [SummaryProvider], override: Double?, locale: Locale = .autoupdatingCurrent
    ) -> String {
        if let override {
            return L10n.format("Raised to %@ for today; back to this tomorrow.", Format.money(override, locale: locale))
        }
        let gemini = order.firstIndex(of: .gemini) ?? order.endIndex
        if let ahead = order[..<gemini].first(where: { $0.tool != nil }) {
            return L10n.format(
                "Gemini pauses here for the day; your %@ plan keeps summarizing.", SummaryConnection.name(ahead))
        }
        if let after = order.first(where: { $0.tool != nil }) {
            return L10n.format("Past it, your %@ plan takes over until tomorrow.", SummaryConnection.name(after))
        }
        return L10n.string("Once it is spent, screenshots wait on hold until tomorrow.")
    }

    /// The chart's hover heading: `Today`, or `Wed 17 Sep`.
    public static func label(
        day: String, today: String, timeZone: TimeZone = .current, locale: Locale = .autoupdatingCurrent
    ) -> String {
        if day == today { return L10n.string("Today") }
        guard let date = DayBoundaries.range(day: day, timeZone: timeZone)?.start else { return day }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return formatter.string(from: date)
    }

    // MARK: Per provider (C3)

    /// The span the provider cards add up: today, or the last seven local days with today.
    public enum Range: String, CaseIterable, Sendable {
        case today
        case week

        public var days: Int { self == .today ? 1 : 7 }

        public var title: String {
            self == .today ? L10n.string("Today") : L10n.string("7 days")
        }
    }

    /// One summarizer's card under "Summaries": its screenshots, the tokens it sent and got back,
    /// the average per screenshot, dollars only where a call costs money, and a bar of the tokens
    /// split into fresh, cached and returned.
    public struct ProviderCard: Sendable, Equatable, Identifiable {
        /// A sentence with one figure in it, split so the figure can be set apart: `392k` `sent`.
        public struct Figure: Sendable, Equatable {
            public let before: String
            public let value: String
            public let after: String
        }

        public struct TooltipRow: Sendable, Equatable {
            public let label: String
            public let value: String
            /// A part of the row above it (`from cache`, under `Sent`).
            public let indented: Bool
        }

        /// The ledger's `provider`.
        public let provider: String
        public let title: String
        public let screenshots: Int
        /// `screenshot` or `screenshots`, beside the big figure.
        public let screenshotsWord: String
        public let figures: [Figure]
        /// `$0.0008` for a summarizer that costs money, nil on a plan.
        public let money: String?
        /// `Nothing summarized today` when there is nothing to show, nil otherwise.
        public let empty: String?
        /// The bar's three parts, as shares of the busiest card's total, so the cards compare.
        public let freshFraction: Double
        public let cachedFraction: Double
        public let returnedFraction: Double
        public let tooltip: [TooltipRow]
        public var id: String { provider }
    }

    /// The card title: `Claude plan`, `ChatGPT plan`, `Gemini API key`.
    public static func providerTitle(_ key: String) -> String {
        switch SummaryProvider(rawValue: key) {
        case .claude: L10n.string("Claude plan")
        case .codex: L10n.string("ChatGPT plan")
        case .gemini: L10n.string("Gemini API key")
        case nil: DescribeHealth.providerName(key)
        }
    }

    /// One card per summarizer in `order`, then any other that summarized in the range (one
    /// taken out of the order since), in the ledger's order.
    public static func providerCards(
        order: [SummaryProvider], usage: [String: ProviderUsage], range: Range,
        locale: Locale = .autoupdatingCurrent
    ) -> [ProviderCard] {
        let known = order.map(\.rawValue)
        let extra = usage.filter { !known.contains($0.key) && $0.value.calls > 0 }.keys.sorted()
        let keys = known + extra
        let busiest = keys.map { key in usage[key].map { $0.promptTokens + $0.outputTokens } ?? 0 }.max() ?? 0
        let share = { (tokens: Int) in busiest > 0 ? min(1, Double(max(0, tokens)) / Double(busiest)) : 0 }
        let tokens = { Format.tokens($0, locale: locale) }
        return keys.map { key in
            let line = usage[key] ?? ProviderUsage()
            let paid = SummaryProvider(rawValue: key)?.tool == nil
            let has = line.calls > 0 && line.screenshots > 0
            var figures: [ProviderCard.Figure] = []
            if has {
                figures = [
                    figure(L10n.string("%@ sent"), tokens(line.promptTokens)),
                    figure(L10n.string("%@ returned"), tokens(line.outputTokens)),
                    figure(L10n.string("about %@ per screenshot"), tokens(line.promptTokens / max(1, line.screenshots))),
                ]
            }
            return ProviderCard(
                provider: key,
                title: providerTitle(key),
                screenshots: line.screenshots,
                screenshotsWord: line.screenshots == 1 ? L10n.string("screenshot") : L10n.string("screenshots"),
                figures: figures,
                money: paid ? Format.money(line.costUSD, locale: locale) : nil,
                empty: has ? nil : (range == .today
                    ? L10n.string("Nothing summarized today")
                    : L10n.string("Nothing summarized in the last 7 days")),
                freshFraction: has ? share(line.promptTokens - line.cachedTokens) : 0,
                cachedFraction: has ? share(line.cachedTokens) : 0,
                returnedFraction: has ? share(line.outputTokens) : 0,
                tooltip: has ? [
                    .init(label: L10n.string("Sent"), value: tokens(line.promptTokens), indented: false),
                    .init(label: L10n.string("from cache"), value: tokens(line.cachedTokens), indented: true),
                    .init(label: L10n.string("Returned"), value: tokens(line.outputTokens), indented: false),
                    .init(label: L10n.string("Calls"), value: Format.count(line.calls, locale: locale), indented: false),
                ] : []
            )
        }
    }

    /// Splits a translated `%@ sent` around its hole, so the view can set the figure apart.
    static func figure(_ format: String, _ value: String) -> ProviderCard.Figure {
        let parts = format.components(separatedBy: "%@")
        return ProviderCard.Figure(
            before: parts.first ?? "", value: value, after: parts.dropFirst().joined(separator: "%@"))
    }
}
