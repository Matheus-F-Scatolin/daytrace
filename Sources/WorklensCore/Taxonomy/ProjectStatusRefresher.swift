import Foundation

/// Recomputes every project's heat and status, and every entity's status, from the store (#50).
/// Housekeeping calls `refreshIfDue` on each pass; it runs at most every six hours and on the
/// first pass of a new day. Status is computed, not an edit, so nothing here writes a change-log
/// line, and the file is saved only when a project or an entity actually changed.
public struct ProjectStatusRefresher: Sendable {
    /// The `app_state` key holding the instant of the last refresh, ISO 8601.
    public static let lastRefreshedKey = "projects_status_refreshed"
    /// How long a refresh stands within the same local day.
    public static let interval: TimeInterval = 6 * 60 * 60
    /// Days read beyond the dormant threshold, so a project about to be archived still has its
    /// rhythm and its last day in view.
    public static let extraWindowDays = 30

    /// What one refresh did: counts only, which is all that is ever logged.
    public struct Outcome: Sendable, Equatable {
        public var projects: Int
        /// Projects whose status, heat or last day changed.
        public var changed: Int
        /// Entities whose status changed.
        public var entitiesChanged: Int
        public var saved: Bool
        public var byStatus: [ProjectStatus: Int]
    }

    private let db: Database
    private let taxonomy: TaxonomyStore
    private let settings: LifecycleSettings
    private let timeZone: TimeZone
    private let now: @Sendable () -> Date

    public init(
        db: Database, taxonomy: TaxonomyStore, config: Config, timeZone: TimeZone = .current,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.init(db: db, taxonomy: taxonomy, settings: LifecycleSettings(config: config), timeZone: timeZone, now: now)
    }

    public init(
        db: Database, taxonomy: TaxonomyStore, settings: LifecycleSettings, timeZone: TimeZone = .current,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.db = db
        self.taxonomy = taxonomy
        self.settings = settings
        self.timeZone = timeZone
        self.now = now
    }

    /// Whether a refresh is due: never run, run six or more hours ago, or run on another local day.
    public func isDue() throws -> Bool {
        guard let last = try AppStateStore(db).getDate(Self.lastRefreshedKey) else { return true }
        let instant = now()
        if instant.timeIntervalSince(last) >= Self.interval { return true }
        return DayBoundaries.dayString(last, timeZone: timeZone) != DayBoundaries.dayString(instant, timeZone: timeZone)
    }

    /// `refresh()` when due. True when it ran. The instant is stored only after a refresh that did
    /// not throw, so a failure is tried again on the next pass.
    @discardableResult
    public func refreshIfDue() throws -> Bool {
        guard try isDue() else { return false }
        try refresh()
        return true
    }

    /// Recomputes now, whether due or not, and stores the instant.
    @discardableResult
    public func refresh() throws -> Outcome {
        let instant = now()
        let today = DayBoundaries.dayString(instant, timeZone: timeZone)
        let windowDays = max(1, settings.dormantQuietDays + Self.extraWindowDays)
        let days = ProjectCatalog.window(endingAt: today, days: windowDays, timeZone: timeZone)

        let current = taxonomy.current
        let activity = try ProjectActivityStore(db).activity(
            days: days, catalog: current.projectList, rules: current.catalogRuleList, timeZone: timeZone
        )
        let next = ProjectLifecycle.recompute(current, activity: activity, today: today, settings: settings)

        let before = Dictionary(current.projectList.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let changed = next.projectList.filter { before[$0.key] != $0 }.count
        let entitiesBefore = Dictionary(current.entityList.map { ($0.key, $0.status) }, uniquingKeysWith: { first, _ in first })
        let entitiesChanged = next.entityList.filter { entitiesBefore[$0.key] != $0.status }.count
        var comparable = next
        comparable.version = current.version
        let saved = comparable != current
        if saved { try taxonomy.save(next) }
        try AppStateStore(db).setDate(Self.lastRefreshedKey, instant)

        var byStatus: [ProjectStatus: Int] = [:]
        for entry in next.projectList { byStatus[entry.status ?? .dormant, default: 0] += 1 }
        let outcome = Outcome(
            projects: next.projectList.count, changed: changed, entitiesChanged: entitiesChanged,
            saved: saved, byStatus: byStatus
        )
        Log.storage.info(
            "project status: \(outcome.projects) projects, \(changed) changed, \(entitiesChanged) entities changed, "
                + ProjectStatus.allCases.map { "\($0.rawValue) \(byStatus[$0] ?? 0)" }.joined(separator: ", ")
                + (saved ? ", saved" : ", unchanged")
        )
        return outcome
    }
}
