import Foundation

/// The last plan windows a Claude call reported, and when (C1). Kept in `app_state` under
/// `claude_plan_windows`, so Settings → Usage still shows the plan after a relaunch or a
/// Settings save, both of which rebuild the `ClaudeDescriber` that read it.
///
/// The windows count all of the person's Claude use, not only Daytrace's: the plan reports one
/// figure per window and Daytrace's own share of it cannot be measured.
public struct ClaudePlanReading: Codable, Sendable, Equatable {
    public struct Window: Codable, Sendable, Equatable {
        /// The key the plan named it by: `five_hour`, `seven_day`, or one not seen yet.
        public var name: String
        /// A share, 0…1.
        public var utilization: Double
        public var resetsAt: Date?

        public init(name: String, utilization: Double, resetsAt: Date?) {
            self.name = name
            self.utilization = utilization
            self.resetsAt = resetsAt
        }
    }

    public static let stateKey = "claude_plan_windows"
    /// The two windows the plan reported when this was verified (2026-11-27), in the order the
    /// card shows them. Any other key follows, by name.
    public static let knownWindows = ["five_hour", "seven_day"]

    public var windows: [Window]
    public var observedAt: Date

    public init(windows: [Window], observedAt: Date) {
        self.windows = windows
        self.observedAt = observedAt
    }

    public init(_ limits: ClaudeRateLimits, observedAt: Date) {
        let ordered = limits.windows.keys.sorted { lhs, rhs in
            let left = Self.knownWindows.firstIndex(of: lhs) ?? Self.knownWindows.count
            let right = Self.knownWindows.firstIndex(of: rhs) ?? Self.knownWindows.count
            return left == right ? lhs < rhs : left < right
        }
        self.windows = ordered.compactMap { name in
            limits.windows[name].map { Window(name: name, utilization: $0.utilization, resetsAt: $0.resetsAt) }
        }
        self.observedAt = observedAt
    }

    /// The windows as the describer holds them, to seed one rebuilt after a save (C5).
    public var rateLimits: ClaudeRateLimits {
        ClaudeRateLimits(
            status: nil,
            windows: Dictionary(
                windows.map { ($0.name, ClaudeRateLimits.Window(utilization: $0.utilization, resetsAt: $0.resetsAt)) },
                uniquingKeysWith: { first, _ in first }
            )
        )
    }

    /// The reading kept in `app_state`, or nil when there is none or it cannot be read.
    public static func load(from store: AppStateStore) -> ClaudePlanReading? {
        try? store.getCodable(stateKey)
    }

    public func save(in store: AppStateStore) throws {
        try store.setCodable(Self.stateKey, self)
    }
}
