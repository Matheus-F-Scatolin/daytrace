import Foundation

/// A9: where a click on a Daytrace banner lands, and the one button a banner may carry.
///
/// Until this only three banners went anywhere — Screen Recording, the replaced database and the
/// first summary — and every other one (sign-in ending, budget reached, pause ended, summaries
/// stopped, a source or Google needing you) posted with no category, so a click activated a
/// windowless menu-bar app and nothing opened. Every banner now names a route: its category is
/// the route, so the click handler needs nothing else, and `Notifier.post` will not take a banner
/// without one.
///
/// A click opens the reader on the page that fixes it and pulses the row there. Three routes add
/// a button where one helps: Open Connections… on a sign-in banner, Raise to $2.50 on the budget
/// banner (the amount is `CostTracker.suggestedRaise` at post time, never a fixed figure), and
/// Pause 15 more minutes when a pause ends. The last two run without opening anything.
public enum NotificationRoute: String, CaseIterable, Sendable {
    /// Screen Recording went: a click opens its pane in System Settings.
    case screenRecording
    /// The database was replaced: a click shows the old one in Finder.
    case database
    /// The reader on Today: the first summary, and capture coming back after a grant returned.
    case today
    /// Settings → Connections, on the summary rows: a plan's sign-in, screenshots waiting,
    /// summaries that stopped.
    case connections
    /// Settings → Usage, on the daily budget.
    case budget
    /// Settings → General, on the status line, with Pause 15 more minutes: the pause ran out.
    case pauseEnded
    /// Settings → General, on the status line: still paused, Daytrace updating.
    case status
    /// Settings → Connections, on the sources: a source, or Google, needs signing in again.
    case sources

    /// The notification category. The first three keep the identifiers they were registered
    /// under before, so a banner already sitting in Notification Center still routes.
    public var category: String {
        switch self {
        case .screenRecording: return "dev.worklens.permission"
        case .database: return "dev.worklens.database"
        case .today: return "dev.worklens.today"
        default: return "dev.worklens.route." + rawValue
        }
    }

    /// The route a delivered banner's category names, or nil for one no build registered.
    public init?(category: String) {
        guard let route = NotificationRoute.allCases.first(where: { $0.category == category }) else {
            return nil
        }
        self = route
    }

    /// The Settings row a click lands on, or nil for the three routes that go elsewhere.
    public var target: SettingsTarget? {
        switch self {
        case .screenRecording, .database, .today: return nil
        case .connections: return SettingsTarget(.providers)
        case .budget: return SettingsTarget(.budget)
        case .pauseEnded, .status: return SettingsTarget(.status)
        case .sources: return SettingsTarget(.sources)
        }
    }

    /// The button the banner carries, or nil.
    public var action: BannerAction? {
        switch self {
        case .database: return .showInFinder
        case .connections: return .openConnections
        case .budget: return .raiseBudget
        case .pauseEnded: return .pauseMore
        case .screenRecording, .today, .status, .sources: return nil
        }
    }
}

/// A9: a banner's one button.
public enum BannerAction: String, CaseIterable, Sendable {
    case showInFinder
    case openConnections
    /// Raises today's budget to the amount in the banner's `userInfo`, without opening anything.
    case raiseBudget
    /// Pauses for another fifteen minutes, without opening anything.
    case pauseMore

    /// The action identifier. `showInFinder` keeps the one it had.
    public var identifier: String {
        switch self {
        case .showInFinder: return "dev.worklens.show-in-finder"
        default: return "dev.worklens.action." + rawValue
        }
    }

    public init?(identifier: String) {
        guard let action = BannerAction.allCases.first(where: { $0.identifier == identifier }) else {
            return nil
        }
        self = action
    }

    /// Whether pressing it brings Daytrace forward. The raise and the pause are done where you
    /// are; the other two open something, so they have to.
    public var opensAWindow: Bool {
        switch self {
        case .showInFinder, .openConnections: return true
        case .raiseBudget, .pauseMore: return false
        }
    }

    /// What the button says. `raiseTo` is the amount the raise sets, known at post time.
    public func title(raiseTo: Double? = nil, locale: Locale = Format.fixed) -> String {
        switch self {
        case .showInFinder: return L10n.string("Show in Finder")
        case .openConnections: return L10n.string("Open Connections\u{2026}")
        case .raiseBudget:
            guard let raiseTo else { return L10n.string("Raise today's budget") }
            return L10n.format("Raise to %@", Format.money(raiseTo, locale: locale))
        case .pauseMore: return L10n.string("Pause 15 more minutes")
        }
    }

    /// The `userInfo` key that carries the raise.
    public static let amountKey = "amount"
    /// The `userInfo` key that carries the local day the budget banner was posted on.
    public static let dayKey = "day"

    /// The amount the budget banner's Raise button may set now, or nil. A banner sits in
    /// Notification Center past midnight, and its button raises *today's* budget: pressed the
    /// next day it would raise a day that has not reached anything, to a figure worked out from
    /// another day's spend. Nil then, and the click opens Usage instead. A banner with no day
    /// (posted before the day was stored) is treated the same way.
    /// Whether the pause-ended banner's "Pause 15 more minutes" should leave things as they are.
    /// The banner outlives the pause it reports: pressed after you paused for longer, or stopped
    /// capturing, a fresh fifteen-minute pause would cut that short and start capturing sooner.
    public static func pauseMoreLeavesAlone(_ state: SchedulerState, now: Date, seconds: TimeInterval) -> Bool {
        switch state {
        case .stopped, .paused(until: nil): return true
        case let .paused(until: end?): return end.timeIntervalSince(now) >= seconds
        default: return false
        }
    }

    public static func raise(amount: String?, postedOn day: String?, today: String) -> Double? {
        guard let day, day == today, let amount = amount.flatMap(Double.init), amount > 0 else {
            return nil
        }
        return amount
    }
}
