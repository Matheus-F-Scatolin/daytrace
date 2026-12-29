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

    /// A weekly cap on one model, as `/usage` names it (`Current week (Fable)`): `seven_day_fable`.
    public static func modelWindow(_ model: String) -> String {
        let words = model.lowercased()
            .replacingOccurrences(of: " only", with: "")
            .split { !$0.isLetter && !$0.isNumber }
        return (["seven_day"] + words.map(String.init)).joined(separator: "_")
    }

    /// Whether `name` is a cap on one model (`seven_day_fable`, `seven_day_opus`) rather than on
    /// all of the plan. Daytrace summarizes with one model, so such a window never pauses it.
    public static func isModelWindow(_ name: String) -> Bool {
        name.hasPrefix("seven_day_")
    }

    /// The model a model window is for, as the card names it: `Fable` for `seven_day_fable`.
    public static func model(ofWindow name: String) -> String? {
        guard isModelWindow(name) else { return nil }
        let rest = name.dropFirst("seven_day_".count)
        guard !rest.isEmpty else { return nil }
        return rest.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    public var windows: [Window]
    public var observedAt: Date

    /// The windows that bear on summaries made with `model` (`sonnet`): every one on the whole
    /// plan, and a cap on one model only when it is that model.
    public func windows(for model: String?) -> [Window] {
        windows.filter { window in
            guard Self.isModelWindow(window.name) else { return true }
            guard let model else { return false }
            return window.name.split(separator: "_").contains { $0 == model.lowercased() }
        }
    }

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

    /// This reading, plus the windows `previous` had that this one does not and that have not
    /// reset yet. A summary's `rate_limit_event` names only the plan-wide windows, so without
    /// this the model windows a `/usage` reading found would vanish with every summary.
    public func carrying(over previous: ClaudePlanReading?) -> ClaudePlanReading {
        guard let previous else { return self }
        let names = Set(windows.map(\.name))
        let kept = previous.windows.filter { window in
            !names.contains(window.name) && (window.resetsAt.map { $0 > observedAt } ?? false)
        }
        return ClaudePlanReading(windows: windows + kept, observedAt: observedAt)
    }

    /// Keeps `reading` in `app_state`, carrying over the unreset windows only the kept one has.
    @discardableResult
    public static func record(_ reading: ClaudePlanReading, in store: AppStateStore) throws -> ClaudePlanReading {
        let merged = reading.carrying(over: load(from: store))
        try merged.save(in: store)
        return merged
    }

    /// The reading kept in `app_state`, or nil when there is none or it cannot be read.
    public static func load(from store: AppStateStore) -> ClaudePlanReading? {
        try? store.getCodable(stateKey)
    }

    public func save(in store: AppStateStore) throws {
        try store.setCodable(Self.stateKey, self)
    }
}
