import Foundation

/// Privacy's "What leaves this Mac" card (F2): the sentence that says where a screenshot goes,
/// built from your order of ways to summarize rather than naming Gemini for everyone.
///
/// It says what PRIVACY.md's "Privacy in 30 seconds" says: the service you connect summarizes
/// each screenshot, and with more than one connected the first in your order that answers does,
/// the others seeing nothing until it cannot. A Claude plan first also steps aside once a usage
/// window passes its stop (`PlanStops`), which the sentence names.
public enum LeavesThisMac {
    /// `order` is the providers in effect, in the order they are tried
    /// (`SummaryProviders.effective`); `stops` is where Daytrace stops in each window of a Claude plan.
    public static func sentence(
        order: [SummaryProvider], stops: PlanStops, locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard let first = order.first else {
            return L10n.string("Nothing goes out for a summary until you connect a way to summarize on Connections.")
        }
        let lead = L10n.format("Each screenshot or window text goes to %@, once, for a one-sentence summary.", how(first))
        let rest = Array(order.dropFirst())
        guard !rest.isEmpty else { return lead }
        let others = join(rest.map(name), locale: locale)
        let plan = first == .claude ? share(stops, locale: locale) : nil
        let tail: String
        switch (rest.count == 1, plan) {
        case (true, nil):
            tail = L10n.format("%@ sees nothing unless %@ cannot answer.", others, name(first))
        case let (true, plan?):
            tail = L10n.format("%@ sees nothing unless %@ cannot answer or your plan passes %@.", others, name(first), plan)
        case (false, nil):
            tail = L10n.format("%@ see nothing unless %@ cannot answer, and then only the next in your order.", others, name(first))
        case let (false, plan?):
            tail = L10n.format(
                "%@ see nothing unless %@ cannot answer or your plan passes %@, and then only the next in your order.",
                others, name(first), plan)
        }
        return lead + " " + tail
    }

    /// Privacy's one row (Privacy B): where a screenshot goes now, in one line. The service in
    /// use is the first in `order`, the order the summarizer tries them in.
    public static func headline(order: [SummaryProvider]) -> String {
        guard let first = order.first else { return L10n.string("Nothing goes out for a summary") }
        return L10n.format("Screenshots go to %@", how(first))
    }

    /// The line under `headline`: how often, and who else might see one and when.
    public static func subline(order: [SummaryProvider], stops: PlanStops, locale: Locale = .autoupdatingCurrent) -> String {
        guard let first = order.first else {
            return L10n.string("Until you connect a way to summarize on Connections, nothing is sent anywhere.")
        }
        let lead = L10n.string("One at a time, for a one-sentence summary.")
        let rest = Array(order.dropFirst())
        guard !rest.isEmpty else { return lead + " " + L10n.string("Nothing else is tried.") }
        let others = rest.count == 1
            ? name(rest[0])
            : L10n.format("%1$@ or %2$@", name(rest[0]), rest.dropFirst().map(name).joined(separator: ", "))
        let plan = first == .claude ? share(stops, locale: locale) : nil
        let tail = plan.map {
            L10n.format("%1$@ only if %2$@ cannot answer or your plan passes %3$@.", others, name(first), $0)
        } ?? L10n.format("%1$@ only if %2$@ cannot answer.", others, name(first))
        return lead + " " + tail
    }

    /// The share of the plan past which the next one sees screenshots: `80%`, or by window when the
    /// two stops differ. Nil with no stop below 100%, where the plan itself can no longer answer.
    static func share(_ stops: PlanStops, locale: Locale) -> String? {
        func below(_ stop: PlanStop) -> String? {
            stop.percent < 100 ? Format.percent(stop.percent, locale: locale) : nil
        }
        switch (below(stops.fiveHour), below(stops.week)) {
        case (nil, nil): return nil
        case let (five?, nil): return L10n.format("%@ of the 5-hour window", five)
        case let (nil, week?): return L10n.format("%@ of the week", week)
        case let (five?, week?):
            return five == week ? five : L10n.format("%1$@ of the 5-hour window or %2$@ of the week", five, week)
        }
    }

    /// The provider's own name: Claude, ChatGPT, Gemini. Names, the same in every language.
    public static func name(_ provider: SummaryProvider) -> String {
        switch provider {
        case .claude: return "Claude"
        case .codex: return "ChatGPT"
        case .gemini: return "Gemini"
        }
    }

    /// How a screenshot reaches it.
    static func how(_ provider: SummaryProvider) -> String {
        switch provider {
        case .claude: return L10n.string("Claude, through your Claude plan")
        case .codex: return L10n.string("ChatGPT, through your ChatGPT plan")
        case .gemini: return L10n.string("Google's Gemini API, with your key")
        }
    }

    private static func join(_ names: [String], locale: Locale) -> String {
        let formatter = ListFormatter()
        formatter.locale = locale
        return formatter.string(from: names) ?? names.joined(separator: ", ")
    }
}
