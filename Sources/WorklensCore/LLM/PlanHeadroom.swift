import Foundation

/// How far into one window of a Claude plan Daytrace goes before it stops by itself.
public enum PlanStop: Hashable, Sendable {
    /// Stop once the window is this many percent used, 10 to 100. At 100 Daytrace stops on its
    /// own as the plan runs out, before a call is refused or spends extra usage.
    case at(Int)
    /// Never stop: only a refusal from the plan itself does (`SubscriptionError.usageLimit`).
    case never

    public static let standard = PlanStop.at(80)
    public static let percentRange = 10...100
    /// `never` in the settings file.
    static let neverValue = "none"

    /// Where the stop sits along the window; `never` sits at its end.
    public var percent: Int {
        switch self {
        case let .at(percent): percent
        case .never: 100
        }
    }

    /// Whether a window used this much (0…1) is at the stop or past it.
    public func isReached(by utilization: Double) -> Bool {
        guard case let .at(percent) = self else { return false }
        return utilization >= Double(percent) / 100 - 1e-9
    }

    /// As the settings file has it: `80`, or `none`.
    public var setting: String {
        switch self {
        case let .at(percent): String(percent)
        case .never: Self.neverValue
        }
    }

    static func parse(_ key: String, _ value: String) throws -> PlanStop {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return trimmed.lowercased() == neverValue ? .never : .at(try Config.int(key, trimmed, default: 80))
    }

    /// What Settings → Advanced offers, plus the current value when the file set another.
    public static func choices(current: PlanStop) -> [PlanStop] {
        let offered = PlanThreshold.stops.map(PlanStop.at)
        let shares = offered.contains(current) || current == .never
            ? offered : (offered + [current]).sorted { $0.percent < $1.percent }
        return shares + [.never]
    }
}

/// The two windows of a Claude plan that have a stop of their own.
public enum PlanWindow: String, CaseIterable, Sendable {
    /// Raw values are the names Claude reports them under.
    case fiveHour = "five_hour"
    case week = "seven_day"

    /// The setting that holds its stop.
    public var key: String {
        switch self {
        case .fiveHour: "SUBSCRIPTION_HEADROOM_PERCENT"
        case .week: "SUBSCRIPTION_WEEK_HEADROOM_PERCENT"
        }
    }
}

/// Where Daytrace stops in each window of a Claude plan.
public struct PlanStops: Equatable, Sendable {
    public var fiveHour: PlanStop
    public var week: PlanStop

    public init(fiveHour: PlanStop = .standard, week: PlanStop = .standard) {
        self.fiveHour = fiveHour
        self.week = week
    }

    public subscript(window: PlanWindow) -> PlanStop {
        get { window == .fiveHour ? fiveHour : week }
        set { if window == .fiveHour { fiveHour = newValue } else { week = newValue } }
    }

    /// The stop for a window by the name Claude gave it. Nil for a cap on one model
    /// (`seven_day_fable`), which says nothing about the model Daytrace uses; a window not known
    /// when this was built goes by the week's.
    public func stop(for name: String) -> PlanStop? {
        guard !ClaudePlanReading.isModelWindow(name) else { return nil }
        return self[PlanWindow(rawValue: name) ?? .week]
    }

    /// What to write to move one window's stop. The week follows the 5-hour setting until it has
    /// one of its own, so moving the 5-hour stop first pins the week where it was. `weekWritten`
    /// when a stop for the week was saved that `config` has not been reloaded with yet.
    public static func writes(
        _ window: PlanWindow, to stop: PlanStop, in config: Config, weekWritten: Bool = false
    ) -> [(key: String, value: String)] {
        var writes = [(key: window.key, value: stop.setting)]
        if window == .fiveHour, config.subscriptionWeekStop == nil, !weekWritten {
            writes.append((key: PlanWindow.week.key, value: config.planStops.week.setting))
        }
        return writes
    }
}

/// Leaving room in a Claude plan for the person's own work.
///
/// Every `claude -p` call reports the plan's windows (`ClaudeRateLimits`): how full the five-hour
/// and the weekly window are, and when each resets. Once one is at its stop (`PlanStops`),
/// Daytrace stops summarizing through the plan until that window resets, and the next way of
/// summarizing takes over. The plan is the person's first; screenshots are not worth hitting its
/// limit for.
///
/// Codex reports its windows only over `codex app-server`, a long-lived JSON-RPC session marked
/// experimental, so a ChatGPT plan is left alone until it says it is at its limit
/// (`docs/decisions.md`).
public enum PlanHeadroom {
    /// A full window that named no reset time is believed for this long after it was read, the
    /// same quarter hour a signed-out link is skipped for.
    public static let unknownResetHold: TimeInterval = DescriberChain.skipFor

    /// Why the plan is left alone, and until when.
    public struct Hold: Equatable, Sendable {
        public var until: Date
        /// The window that keeps it, by Claude's name for it.
        public var window: String
        /// Nothing is left in that window, so the plan is at its limit rather than left to the
        /// person, and is described that way.
        public var isFull: Bool

        public init(until: Date, window: String, isFull: Bool) {
            self.until = until
            self.window = window
            self.isFull = isFull
        }

        func error(_ tool: SubscriptionTool) -> SubscriptionError {
            isFull ? .usageLimit(tool, resetsAt: until) : .headroom(tool, resetsAt: until)
        }
    }

    /// The hold on the plan, or nil to keep summarizing through it. With both windows at their
    /// stop, the one that resets last.
    ///
    /// A window counts once it is at its stop or above it, and only until its reset time; a
    /// window past its reset time is a stale reading and says nothing.
    public static func hold(
        _ limits: ClaudeRateLimits?, observedAt: Date?, stops: PlanStops, now: Date
    ) -> Hold? {
        guard let limits, let observedAt else { return nil }
        var latest: Hold?
        for (name, window) in limits.windows
        where stops.stop(for: name)?.isReached(by: window.utilization) == true {
            let lifts = window.resetsAt ?? observedAt.addingTimeInterval(unknownResetHold)
            guard lifts > now, latest.map({ lifts > $0.until }) ?? true else { continue }
            latest = Hold(until: lifts, window: name, isFull: PlanStop.at(100).isReached(by: window.utilization))
        }
        guard var hold = latest else { return nil }
        hold.until = min(hold.until, now.addingTimeInterval(DescriberChain.longestSkip))
        return hold
    }
}
