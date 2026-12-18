import Foundation

/// Privacy's "What leaves this Mac" card (F2): the sentence that says where a screenshot goes,
/// built from your order of ways to summarize rather than naming Gemini for everyone.
///
/// It says what PRIVACY.md's "Privacy in 30 seconds" says: the service you connect summarizes
/// each screenshot, and with more than one connected the first in your order that answers does,
/// the others seeing nothing until it cannot. A Claude plan first also steps aside once a usage
/// window passes the headroom (`PlanHeadroom`), which the sentence names.
public enum LeavesThisMac {
    /// `order` is the providers in effect, in the order they are tried
    /// (`SummaryProviders.effective`); `headroomPercent` is `SUBSCRIPTION_HEADROOM_PERCENT`.
    public static func sentence(
        order: [SummaryProvider], headroomPercent: Int, locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard let first = order.first else {
            return L10n.string("Nothing goes out for a summary until you connect a way to summarize on Connections.")
        }
        let lead = L10n.format("Each screenshot or window text goes to %@, once, for a one-sentence summary.", how(first))
        let rest = Array(order.dropFirst())
        guard !rest.isEmpty else { return lead }
        let others = join(rest.map(name), locale: locale)
        let plan = Format.percent(headroomPercent, locale: locale)
        // At 100% nothing is held back (`PlanHeadroom`): only the plan's own limit stops it.
        let stepsAside = first == .claude && headroomPercent < 100
        let tail: String
        switch (rest.count == 1, stepsAside) {
        case (true, false):
            tail = L10n.format("%@ sees nothing unless %@ cannot answer.", others, name(first))
        case (true, true):
            tail = L10n.format("%@ sees nothing unless %@ cannot answer or your plan passes %@.", others, name(first), plan)
        case (false, false):
            tail = L10n.format("%@ see nothing unless %@ cannot answer, and then only the next in your order.", others, name(first))
        case (false, true):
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
    public static func subline(order: [SummaryProvider], headroomPercent: Int, locale: Locale = .autoupdatingCurrent) -> String {
        guard let first = order.first else {
            return L10n.string("Until you connect a way to summarize on Connections, nothing is sent anywhere.")
        }
        let lead = L10n.string("One at a time, for a one-sentence summary.")
        let rest = Array(order.dropFirst())
        guard !rest.isEmpty else { return lead + " " + L10n.string("Nothing else is tried.") }
        let others = rest.count == 1
            ? name(rest[0])
            : L10n.format("%1$@ or %2$@", name(rest[0]), rest.dropFirst().map(name).joined(separator: ", "))
        let tail = first == .claude && headroomPercent < 100
            ? L10n.format(
                "%1$@ only if %2$@ cannot answer or your plan passes %3$@.",
                others, name(first), Format.percent(headroomPercent, locale: locale))
            : L10n.format("%1$@ only if %2$@ cannot answer.", others, name(first))
        return lead + " " + tail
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
