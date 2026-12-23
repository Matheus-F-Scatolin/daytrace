import Foundation
import GRDB

/// Reads and writes `descriptions`.
public struct DescriptionStore: Sendable {
    private let db: Database
    public init(_ db: Database) { self.db = db }

    public func insert(_ description: Description) throws {
        try db.writer.write { db in
            try description.insert(db)
            try SearchIndex.set(
                db, captureId: description.captureId, kind: .description,
                text: description.summaryMd
            )
        }
    }

    /// Whether anything was ever summarized here, the offline fake included: one indexed row.
    public func hasAny() throws -> Bool {
        try db.writer.read { db in
            try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM descriptions WHERE is_inherited = 0)") ?? false
        }
    }

    public func fetch(captureId: String) throws -> Description? {
        try db.writer.read { db in
            try Description.filter(Column("capture_id") == captureId).fetchOne(db)
        }
    }

    /// Most recent first, joined with the capture time and app so callers do not need a second query.
    public func fetchRecent(limit: Int) throws -> [DescriptionWithCapture] {
        try db.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT d.*, c.captured_at AS c_captured_at, c.app_name AS c_app_name,
                       c.window_title AS c_window_title
                FROM descriptions d
                JOIN captures c ON c.id = d.capture_id
                ORDER BY c.captured_at DESC
                LIMIT ?
                """, arguments: [limit])
                .map(DescriptionStore.joined)
        }
    }

    /// Every description captured inside `start...end`, newest first. A window is a span of
    /// time, not a row budget: `fetchRecent(limit:)` would hide the tail of a long window as
    /// soon as the capture interval got shorter.
    public func fetchBetween(_ start: Date, _ end: Date) throws -> [DescriptionWithCapture] {
        try db.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT d.*, c.captured_at AS c_captured_at, c.app_name AS c_app_name,
                       c.window_title AS c_window_title
                FROM descriptions d
                JOIN captures c ON c.id = d.capture_id
                WHERE c.captured_at >= ? AND c.captured_at <= ?
                ORDER BY c.captured_at DESC
                """, arguments: [start, end])
                .map(DescriptionStore.joined)
        }
    }

    /// Every description for one local day, oldest first.
    public func fetch(day: String, timeZone: TimeZone = .current) throws -> [DescriptionWithCapture] {
        guard let range = DayBoundaries.range(day: day, timeZone: timeZone) else { return [] }
        return try db.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT d.*, c.captured_at AS c_captured_at, c.app_name AS c_app_name,
                       c.window_title AS c_window_title
                FROM descriptions d
                JOIN captures c ON c.id = d.capture_id
                WHERE c.captured_at >= ? AND c.captured_at < ?
                ORDER BY c.captured_at ASC
                """, arguments: [range.start, range.end])
                .map(DescriptionStore.joined)
        }
    }

    /// The two privacy numbers for one local day (#151): how many frames the model flagged
    /// sensitive, and how many credentials `TextRedactor` replaced before the prompt was built.
    ///
    /// Sensitive counts every row, inherited included, because that is a count of *frames* and it
    /// is what the timeline footer already says. Redactions count described rows only: an
    /// inherited row copies `details_json` wholesale (see `DescribeWorker`), so summing every row
    /// would report one frame's card number once per frame that inherited its description.
    public func privacyCounts(day: String, timeZone: TimeZone = .current) throws -> PrivacyCounts {
        guard let range = DayBoundaries.range(day: day, timeZone: timeZone) else {
            return PrivacyCounts()
        }
        return try db.writer.read { db in
            var counts = PrivacyCounts()
            counts.sensitive = try Int.fetchOne(db, sql: """
                SELECT COUNT(*)
                FROM descriptions d JOIN captures c ON c.id = d.capture_id
                WHERE c.captured_at >= ? AND c.captured_at < ? AND d.is_sensitive
                """, arguments: [range.start, range.end]) ?? 0
            let rows = try Row.fetchAll(db, sql: """
                SELECT d.details_json AS details_json
                FROM descriptions d JOIN captures c ON c.id = d.capture_id
                WHERE c.captured_at >= ? AND c.captured_at < ?
                  AND d.is_inherited = 0 AND d.details_json IS NOT NULL
                """, arguments: [range.start, range.end])
            counts.redactions = rows.reduce(0) {
                $0 + DescriptionStore.redactions(json: $1["details_json"])
            }
            return counts
        }
    }

    /// How many items were replaced in one frame's `details_json`. Zero for the frames — nearly
    /// all of them — whose JSON carries no `redactions` object at all.
    static func redactions(json: String?) -> Int {
        guard let data = json?.nonEmpty?.data(using: .utf8),
            let payload = try? JSONDecoder().decode(RedactionsPayload.self, from: data),
            let redactions = payload.redactions
        else { return 0 }
        return redactions.values.reduce(0, +)
    }

    /// What the describer said each frame of one local day was about, by `capture_id`.
    public struct DayDetails: Sendable, Equatable {
        /// The raw `project_hint` (#70). A d7 row that answered `none` (#51) has none: its hint is
        /// the curator's, not a project's.
        public var projectHints: [String: String] = [:]
        /// The catalog `project_key` a d5 frame picked (#315); older rows are absent. Not checked
        /// against the catalog here: `ProjectNames.resolve` drops one the catalog no longer has.
        public var projectKeys: [String: String] = [:]
        /// The frame's `document` (#91): what a thread falls back to when no project was named, so
        /// "the lyrics doc in Chrome" can still be counted as one thread returned to eight times.
        public var documents: [String: String] = [:]
    }

    /// Two columns rather than `fetch(day:)`'s whole rows, so a day's `raw_json` never comes along,
    /// and one pass, since decoding is most of the cost. Inherited rows carry a copy of
    /// `details_json`, so a frame that inherited its description carries these too.
    public func dayDetails(day: String, timeZone: TimeZone = .current) throws -> DayDetails {
        guard let range = DayBoundaries.range(day: day, timeZone: timeZone) else { return DayDetails() }
        return try db.writer.read { db in
            var answer = DayDetails()
            let rows = try Row.fetchCursor(db, sql: """
                SELECT d.capture_id AS capture_id, d.details_json AS details_json
                FROM descriptions d
                JOIN captures c ON c.id = d.capture_id
                WHERE c.captured_at >= ? AND c.captured_at < ? AND d.details_json IS NOT NULL
                """, arguments: [range.start, range.end])
            while let row = try rows.next() {
                let id: String = row["capture_id"]
                let details = TimelineFrame.details(json: row["details_json"])
                if !details.projectNone, let hint = details.projectHint { answer.projectHints[id] = hint }
                if let key = details.projectKey { answer.projectKeys[id] = key }
                if let document = details.document { answer.documents[id] = document }
            }
            return answer
        }
    }

    /// The same day's hints, each with the app name and window title it must not be a copy of
    /// (#90), and the d5 `project_key` beside it (#315). What `ProjectNames` needs to cluster a day, and what `ProjectLearning` reads for a
    /// window of days — still two columns more than `projectHints`, never `raw_json`.
    public func projectObservations(
        day: String, timeZone: TimeZone = .current
    ) throws -> [String: ProjectNames.Observation] {
        guard let range = DayBoundaries.range(day: day, timeZone: timeZone) else { return [:] }
        return try db.writer.read { db in
            var observations: [String: ProjectNames.Observation] = [:]
            let rows = try Row.fetchAll(db, sql: """
                SELECT d.capture_id AS capture_id, d.details_json AS details_json,
                       c.app_name AS app_name, c.window_title AS window_title
                FROM descriptions d
                JOIN captures c ON c.id = d.capture_id
                WHERE c.captured_at >= ? AND c.captured_at < ? AND d.details_json IS NOT NULL
                """, arguments: [range.start, range.end])
            for row in rows {
                let details = TimelineFrame.details(json: row["details_json"])
                // #51: a d7 `none` row's hint is the curator's, never a project to learn.
                guard !details.projectNone, details.projectHint != nil || details.projectKey != nil else { continue }
                observations[row["capture_id"]] = ProjectNames.Observation(
                    hint: details.projectHint, appName: row["app_name"],
                    windowTitle: row["window_title"], projectKey: details.projectKey
                )
            }
            return observations
        }
    }

    private static func joined(_ row: Row) throws -> DescriptionWithCapture {
        DescriptionWithCapture(
            description: try Description(row: row),
            capturedAt: row["c_captured_at"],
            appName: row["c_app_name"],
            windowTitle: row["c_window_title"]
        )
    }
}

/// The shape `redactions` takes in `descriptions.details_json` — `{"card": 1, "secret": 2}`,
/// written by `FrameDescription.detailsJSON(redactions:)`. Only that key; the rest of the object
/// is none of this counter's business.
private struct RedactionsPayload: Decodable {
    var redactions: [String: Int]?
}

/// #151: what one day's frames cost in privacy terms, as two numbers the menu can print.
public struct PrivacyCounts: Sendable, Equatable {
    /// Frames the vision model flagged `is_sensitive`.
    public var sensitive: Int
    /// Credentials replaced in a window title or a URL, counted as occurrences.
    public var redactions: Int

    public init(sensitive: Int = 0, redactions: Int = 0) {
        self.sensitive = sensitive
        self.redactions = redactions
    }
}
