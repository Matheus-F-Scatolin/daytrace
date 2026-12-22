import Foundation

/// E4: the line under the Today page's title that says screenshots are still waiting for a
/// summary, so a day whose summaries fell behind reads as *behind* rather than short or empty.
///
/// Two counts from `DayIndexEntry` and nothing else: `pending` (waiting) and `onHold` (the
/// budget stopped them), never `frames - described`, which also counts every skipped and failed
/// screenshot. Only counts are said, never what a screenshot shows.
///
/// When something is in the way, the line names it and points at the Settings section that
/// fixes it. The cause comes from the summaries status — what is set up, the describe queue's
/// health and the notices `SummaryNotices` raised — not from capture's state: pausing capture
/// stops nothing that summarizes, so a pause is never named as the reason screenshots wait.
public struct ReaderWaiting: Equatable, Sendable {
    /// Where the line's link goes.
    public enum Link: String, Equatable, Sendable {
        /// Settings → Connections: nothing set up, a key refused, a sign-in or a plan in the way.
        case connections
        /// Settings → Usage: the day's budget is spent.
        case usage

        public var section: SettingsSection {
            switch self {
            case .connections: return .connections
            case .usage: return .usage
            }
        }

        public var label: String {
            switch self {
            case .connections: return L10n.string("Open Connections")
            case .usage: return L10n.string("Open Usage")
            }
        }
    }

    /// What is holding the waiting screenshots back.
    public struct Cause: Equatable, Sendable {
        public let text: String
        public let link: Link
        /// Summarizing has stopped, rather than gone slower: the dot turns from accent to warn.
        public let isProblem: Bool

        public init(text: String, link: Link, isProblem: Bool) {
            self.text = text
            self.link = link
            self.isProblem = isProblem
        }
    }

    public let pending: Int
    public let onHold: Int
    public let cause: Cause?

    public init(pending: Int, onHold: Int, cause: Cause?) {
        self.pending = pending
        self.onHold = onHold
        self.cause = cause
    }

    /// The summary issues whose sentence explains a backlog: who took over, until when.
    static let summaryIssues: [SetupIssue] = [.claudeSignedOut, .codexSignedOut, .subscriptionLimit]

    /// The line for one day, or nil when there is nothing to say.
    ///
    /// On hold is said on today only: the day rollover retires older waiting screenshots as on
    /// hold, and a raise releases only today's, so on an older day the words would promise
    /// something no setting can do.
    public static func of(
        entry: DayIndexEntry?,
        isToday: Bool,
        summariesSetUp: Bool,
        health: DescribeHealth,
        notices: [Notice],
        overBudget: Bool,
        anythingSummarizes: Bool = true
    ) -> ReaderWaiting? {
        guard let entry else { return nil }
        let pending = max(0, entry.pending)
        let onHold = isToday ? max(0, entry.onHold) : 0
        guard pending > 0 || onHold > 0 else { return nil }
        let cause = pending > 0
            ? Self.cause(
                summariesSetUp: summariesSetUp, health: health, notices: notices, overBudget: overBudget,
                anythingSummarizes: anythingSummarizes)
            : nil
        return ReaderWaiting(pending: pending, onHold: onHold, cause: cause)
    }

    /// What is in the way, worst first: nothing to summarize with, a key refused, a sign-in or
    /// a plan, the queue failing for another reason, then the budget. A hold (offline for a
    /// minute) clears itself and is not named.
    ///
    /// `anythingSummarizes` is whether a way in the order can still summarize
    /// (`SummaryAlerts.summarizing`): a plan at its limit with another way taking over is a
    /// slowdown, the same limit with nothing after it is summarizing stopped.
    static func cause(
        summariesSetUp: Bool, health: DescribeHealth, notices: [Notice], overBudget: Bool,
        anythingSummarizes: Bool = true
    ) -> Cause? {
        // An issue's notice is removed when its condition clears, so a dismissed one is still
        // true: the menu stops repeating it, the reason has not gone.
        let issues = notices.filter { $0.kind == .problem && $0.issue != nil }
        func isOpen(_ issue: SetupIssue) -> Bool { issues.contains { $0.issue == issue } }

        if !summariesSetUp || isOpen(.noSummarizer) {
            return Cause(text: Copy.nothingSetUp, link: .connections, isProblem: true)
        }
        if isOpen(.keyRejected) || health.isKeyRejection {
            return Cause(text: Copy.keyRejected, link: .connections, isProblem: true)
        }
        // The newest, so the sentence is the one `SummaryNotices` wrote last.
        let summary = issues
            .filter { notice in notice.issue.map { summaryIssues.contains($0) } ?? false }
            .max { $0.at < $1.at }
        if let summary {
            return Cause(
                text: summary.message, link: .connections,
                isProblem: health.isFailing || !anythingSummarizes
            )
        }
        if health.isFailing {
            return Cause(text: Copy.notWorking, link: .connections, isProblem: true)
        }
        if overBudget {
            return Cause(text: Copy.budgetSpent, link: .usage, isProblem: false)
        }
        return nil
    }

    /// A backlog this size or smaller clears within minutes, by itself.
    public static let backlogFloor = 20

    /// Whether the line is worth a place under the chart: something is in the way, the budget is
    /// holding screenshots, or the backlog is long. A few waiting is every ordinary minute.
    public var showsUnderChart: Bool { cause != nil || onHold > 0 || pending > Self.backlogFloor }

    // MARK: Words

    /// `38 screenshots waiting for a summary`.
    public var waitingLine: String? {
        guard pending > 0 else { return nil }
        return L10n.plural(
            count: pending,
            one: "%lld screenshot waiting for a summary",
            other: "%lld screenshots waiting for a summary"
        )
    }

    /// `6 screenshots on hold until the budget allows them`.
    public var onHoldLine: String? {
        guard onHold > 0 else { return nil }
        return L10n.plural(
            count: onHold,
            one: "%lld screenshot on hold until the budget allows it",
            other: "%lld screenshots on hold until the budget allows them"
        )
    }

    /// Under a page with nothing drawn yet, when nothing is in the way: that it fills in.
    public static let fillsIn = L10n.string("Your day fills in here as each one is summarized.")

    enum Copy {
        static let nothingSetUp = L10n.string("Nothing is set up to summarize them yet.")
        static let keyRejected = L10n.string(
            "The API key was rejected, so nothing is summarized until it is fixed.")
        static let notWorking = L10n.string("Summarizing is not working right now.")
        static let budgetSpent = L10n.string(
            "Today's budget is spent: they are summarized after midnight, or once you raise it.")
    }
}
