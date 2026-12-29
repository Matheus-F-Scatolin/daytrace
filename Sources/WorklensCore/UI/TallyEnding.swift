import Foundation

/// How the menu's tally line ends (A8): in the words of the way today was summarized.
///
/// Before this the line always ended in money, so on a Claude or ChatGPT plan it read
/// `$0.00 of $1.50` all day. Now, with a plan in the order:
///
/// - Claude speaks from the last plan reading (`ClaudePlanReading`, the one Settings → Usage's
///   card shows): `Claude plan · 34% of the 5-hour window`, then `· Daytrace leaves it at 80%`
///   within ten points of the threshold, and `· ChatGPT summarizes until 17:40` once it is there.
///   The percentage is the whole plan, your own chats included, so the words name the plan and
///   never Daytrace's share. A reading past its reset says nothing.
/// - ChatGPT reports no fill, so it counts today's summaries: `ChatGPT plan · 212 summaries today`.
/// - Dollars stay only when Gemini spent them. With no plan in the order the money clause is
///   unchanged, `$0.42 of $2.00`.
public struct TallyEnding: Equatable, Sendable {
    /// The clauses after the time ones, joined with ` · ` by `TodaySnapshot.tallyLine(ending:)`.
    public var clauses: [String]
    /// How full the Claude window the clause names is, 0…1, for the small meter beside it.
    public var meter: Double?
    /// What the percentage counts and when the window resets, for the row's tooltip.
    public var help: String?

    public init(clauses: [String], meter: Double? = nil, help: String? = nil) {
        self.clauses = clauses
        self.meter = meter
        self.help = help
    }

    /// Within this many points under the threshold, the clause says where Daytrace leaves the plan.
    public static let nearThreshold = 10

    public static func make(
        order: [SummaryProvider],
        summaries: [String: ProviderUsage],
        spendUSD: Double,
        budgetUSD: Double,
        reading: ClaudePlanReading?,
        model: String? = nil,
        stops: PlanStops,
        skips: [SummaryNotices.Skip] = [],
        now: Date,
        timeZone: TimeZone = .current,
        locale: Locale = Format.fixed
    ) -> TallyEnding {
        let money = TodaySnapshot.budgetLine(spendUSD: spendUSD, budgetUSD: budgetUSD, locale: locale)
        guard UsageSummary.hasPlan(order) else { return TallyEnding(clauses: [money]) }
        var ending = TallyEnding(clauses: [])
        for provider in order {
            if provider == .claude, let claude = claude(
                order: order, reading: reading, model: model, stops: stops, skips: skips,
                now: now, timeZone: timeZone, locale: locale
            ) {
                ending = claude
                break
            }
            if provider == .codex, let count = summaries[SummaryProvider.codex.rawValue]?.screenshots, count > 0 {
                ending = TallyEnding(clauses: [L10n.plural(
                    count: count, one: "ChatGPT plan · %lld summary today", other: "ChatGPT plan · %lld summaries today")])
                break
            }
        }
        // Less than half a cent shows as $0.00, which is no spend worth naming.
        if spendUSD >= 0.005 { ending.clauses.append(money) }
        return ending
    }

    /// The Claude clause: the window Daytrace is stopped by, else the fullest one the reading
    /// still speaks for; nil without one. A cap on a model that does not summarize is not one.
    static func claude(
        order: [SummaryProvider], reading: ClaudePlanReading?, model: String?, stops: PlanStops,
        skips: [SummaryNotices.Skip], now: Date, timeZone: TimeZone, locale: Locale
    ) -> TallyEnding? {
        guard let reading else { return nil }
        let fresh = reading.windows(for: model).filter { window in window.resetsAt.map { $0 > now } ?? true }
        let hold = PlanHeadroom.hold(reading.rateLimits, observedAt: reading.observedAt, stops: stops, now: now)
        guard let window = fresh.first(where: { $0.name == hold?.window })
            ?? fresh.max(by: { $0.utilization < $1.utilization }) else { return nil }
        let fraction = min(max(window.utilization, 0), 1)
        let percent = Int((fraction * 100).rounded())
        let shown = Format.percent(percent, locale: locale)

        var text = windowClause(window.name, shown)
        if let hold {
            let when = Format.clockOrDay(hold.until, now: now, timeZone: timeZone, locale: locale)
            let next = SummaryNotices.next(after: .claude, order: order, skips: skips, now: now)
            text = next.map {
                L10n.format("Claude plan · %@ · %@ summarizes until %@", shown, SummaryConnection.name($0), when)
            } ?? L10n.format("Claude plan · %@ · nothing is summarized until %@", shown, when)
        } else if case let .at(stop)? = stops.stop(for: window.name), stop < 100, percent >= stop - nearThreshold {
            text = L10n.format(
                "Claude plan · %@ · Daytrace leaves it at %@", shown, Format.percent(stop, locale: locale))
        }

        let whole = L10n.string("Your whole Claude plan, including your own chats, not only Daytrace.")
        let help = window.resetsAt.map {
            "\(whole) \(PlanMeter.resetLine($0, past: false, now: now, timeZone: timeZone, locale: locale))."
        } ?? whole
        return TallyEnding(clauses: [text], meter: fraction, help: help)
    }

    /// `Claude plan · 34% of the 5-hour window`, by the window the plan named.
    static func windowClause(_ name: String, _ shown: String) -> String {
        switch name {
        case "five_hour": L10n.format("Claude plan · %@ of the 5-hour window", shown)
        case "seven_day": L10n.format("Claude plan · %@ of this week's window", shown)
        default: L10n.format("Claude plan · %@ of a usage window", shown)
        }
    }
}
