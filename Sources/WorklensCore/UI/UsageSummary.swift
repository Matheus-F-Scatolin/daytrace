import Foundation

/// Settings → Usage (#286): today's spend against the budget, and the 30-day bar chart. The page
/// draws bars; which days there are, what each is made of and where the axis stops are here.
public enum UsageSummary {
    /// One bar: a local day, what summaries and reports cost on it, and anything else.
    public struct Day: Sendable, Equatable, Identifiable {
        public let day: String
        public let summariesUSD: Double
        public let reportsUSD: Double
        public let otherUSD: Double
        public var id: String { day }
        public var totalUSD: Double { summariesUSD + reportsUSD + otherUSD }

        public init(day: String, summariesUSD: Double, reportsUSD: Double, otherUSD: Double) {
            self.day = day
            self.summariesUSD = summariesUSD
            self.reportsUSD = reportsUSD
            self.otherUSD = otherUSD
        }
    }

    /// `count` consecutive local days ending with `today`, oldest first. A day the ledger has no
    /// row for is a zero bar, so the chart's spacing is the calendar's and a quiet weekend shows
    /// as a gap rather than disappearing.
    public static func days(
        _ history: [DailySpend], today: String, count: Int = 30, timeZone: TimeZone = .current
    ) -> [Day] {
        let byDay = Dictionary(history.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        return (0..<count).reversed().compactMap { back in
            guard let day = DayBoundaries.shift(day: today, by: -back, timeZone: timeZone) else { return nil }
            guard let spend = byDay[day] else {
                return Day(day: day, summariesUSD: 0, reportsUSD: 0, otherUSD: 0)
            }
            // `costUsd` is the ledger's total; whatever no named purpose accounts for is "other",
            // so the three always add up to the day.
            let other = max(0, spend.costUsd - spend.describeUSD - spend.reportsUSD)
            return Day(day: day, summariesUSD: spend.describeUSD, reportsUSD: spend.reportsUSD, otherUSD: other)
        }
    }

    /// The axis stops: 0 and three more at a round step, the top one at or above the tallest
    /// bar. `[0, 0.5, 1, 1.5]` for a month that peaked at $1.42. The step is never under a cent,
    /// so a month of fractions of a cent still labels its axis in whole cents that fit.
    public static func ticks(for days: [Day]) -> [Double] {
        let peak = days.map(\.totalUSD).max() ?? 0
        guard peak > 0 else { return [0, 0.25, 0.5, 0.75] }
        let raw = peak / 3
        let magnitude = pow(10, floor(log10(raw)))
        let step = max(0.01, [1, 2, 2.5, 5, 10].map { $0 * magnitude }.first { $0 >= raw } ?? raw)
        return (0...3).map { Double($0) * step }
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
