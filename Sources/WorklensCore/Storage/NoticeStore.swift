import Foundation

/// The notice log: the last `limit` notices, as JSON in one `app_state` row.
///
/// Persisted because the point of #110 is that a message can outlive the moment it appeared —
/// a 07:00 report failure nobody was awake for is still a failure at 09:00, and a relaunch is
/// not an answer to it. Small enough for a key/value row: thirty short strings.
public struct NoticeStore: Sendable {
    /// The `app_state` key holding the log.
    public static let stateKey = "notices"
    /// How many are kept. Enough for the Activity list to be a history, few enough that the row
    /// stays small.
    public static let limit = 30

    private let state: AppStateStore
    public init(_ state: AppStateStore) { self.state = state }
    public init(_ db: Database) { self.init(AppStateStore(db)) }

    /// Newest first. A row that cannot be decoded is treated as no history rather than as a
    /// failure: losing the log is not worth refusing to start.
    public func load() -> [Notice] {
        do {
            let stored: [Notice]? = try state.getCodable(NoticeStore.stateKey)
            return stored ?? []
        } catch {
            Log.ui.warn("the notice log could not be read; starting a new one")
            return []
        }
    }

    public func save(_ notices: [Notice]) {
        do {
            try state.setCodable(NoticeStore.stateKey, NoticeStore.trimmed(notices))
        } catch {
            Log.ui.warn("the notice log could not be written")
        }
    }

    /// A5: puts `notice` on top of the log. A problem from an `origin` that already has an open
    /// one replaces it and counts the repeat, so three failed sweeps are one row that says
    /// "3 times today" rather than three identical rows.
    public static func adding(
        _ notice: Notice, to notices: [Notice], timeZone: TimeZone = .current
    ) -> [Notice] {
        guard notice.kind == .problem, let origin = notice.origin,
              let previous = notices.first(where: { $0.origin == origin && $0.isOpen })
        else { return trimmed([notice] + notices) }
        let rest = notices.filter { !($0.origin == origin && $0.isOpen) }
        return trimmed([notice.repeating(previous, timeZone: timeZone)] + rest)
    }

    /// A5: the same place worked this time, so what it raised before is over. Marked as
    /// cleared (`dismissedAt`) rather than deleted: the Activity list still has it, without the
    /// "still open" mark. Returns nil when nothing was open from there.
    public static func resolving(
        _ origin: NoticeOrigin, in notices: [Notice], at now: Date = Date()
    ) -> [Notice]? {
        guard notices.contains(where: { $0.origin == origin && $0.isOpen }) else { return nil }
        return notices.map { notice in
            guard notice.origin == origin, notice.isOpen else { return notice }
            var cleared = notice
            cleared.dismissedAt = now
            return cleared
        }
    }

    /// The newest `limit`, open problems first so a long quiet day cannot push an unresolved
    /// problem out of the log.
    public static func trimmed(_ notices: [Notice]) -> [Notice] {
        guard notices.count > limit else { return notices }
        let open = notices.filter(\.isOpen)
        let rest = notices.filter { !$0.isOpen }
        let kept = open.prefix(limit)
        let room = limit - kept.count
        let extra = rest.sorted { $0.at > $1.at }.prefix(room)
        return (kept + extra).sorted { $0.at > $1.at }
    }
}
