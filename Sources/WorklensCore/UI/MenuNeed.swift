import Foundation

/// A4: one thing the menu says needs you, with where it came from so the menu knows what a click
/// on it does.
///
/// The menu used to pick one attention row from a fixed chain (the grant, then the first open
/// problem, then a source, then the summaries line), so a failing summary queue that put "!" on
/// the icon could be explained by an assistant that lost its link, and nothing said more was
/// open. `MenuModel.needs` is the whole list instead, what stops work first; the menu draws the
/// first and counts the rest.
public struct MenuNeed: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// Screen Recording is off: nothing is captured.
        case screenRecording
        /// The summary queue: failing, or holding until a retry.
        case summaries
        /// An open problem notice.
        case notice(Notice)
        /// One or more context sources want reconnecting.
        case integrations
    }

    public let source: Source
    /// What the menu draws.
    public let line: MenuLine
    /// True when a whole stage of the work has stopped: what earns the "!" on the icon, and what
    /// goes to the top of the list.
    public let blocksWork: Bool

    public init(source: Source, line: MenuLine, blocksWork: Bool) {
        self.source = source
        self.line = line
        self.blocksWork = blocksWork
    }

    /// The notice behind it, when there is one.
    public var notice: Notice? {
        if case let .notice(notice) = source { return notice }
        return nil
    }

    /// Worst first: what stops work, then everything else, each group in the order given. The
    /// order the caller built (the grant, the summaries, the problems by severity, the sources)
    /// holds inside each group.
    public static func ordered(_ needs: [MenuNeed]) -> [MenuNeed] {
        needs.filter(\.blocksWork) + needs.filter { !$0.blocksWork }
    }

    /// `2 more need you…`: the row under the first need, which opens Settings → General with
    /// every one of them listed. Nil when there is nothing more.
    public static func moreLine(_ count: Int, locale: Locale = Format.fixed) -> String? {
        guard count > 0 else { return nil }
        return count == 1
            ? L10n.string("1 more needs you\u{2026}")
            : L10n.format("%@ more need you\u{2026}", Format.count(count, locale: locale))
    }
}
