import Foundation
import GRDB

/// What the curator may read about past time (#51): the describer's own text for each described
/// screenshot (its short summary, the d7 fields in `details_json`), the minutes it stands for and
/// its app key. Never the window title, the URL or the picture: those columns are not selected.
public struct CuratorEvidence: Sendable {
    /// One described screenshot, as the curator sees it.
    public struct Frame: Sendable, Equatable {
        public var at: Date
        public var seconds: TimeInterval
        public var appKey: String?
        public var summary: String?
        public var details: TimelineFrame.Details
        public var isSensitive: Bool
        public var isMeeting: Bool

        public init(
            at: Date, seconds: TimeInterval, appKey: String? = nil, summary: String? = nil,
            details: TimelineFrame.Details = .init(), isSensitive: Bool = false, isMeeting: Bool = false
        ) {
            self.at = at
            self.seconds = seconds
            self.appKey = appKey
            self.summary = summary
            self.details = details
            self.isSensitive = isSensitive
            self.isMeeting = isMeeting
        }

        public var end: Date { at.addingTimeInterval(seconds) }
    }

    /// Minutes and distinct days of evidence for a name.
    public struct Tally: Sendable, Equatable {
        public var minutes: Double
        public var days: Set<String>

        public init(minutes: Double = 0, days: Set<String> = []) {
            self.minutes = minutes
            self.days = days
        }
    }

    private let db: Database
    private let timeZone: TimeZone
    /// What a screenshot stands for when its row has no interval of its own.
    private let tick: TimeInterval

    public init(db: Database, timeZone: TimeZone = .current, tick: TimeInterval) {
        self.db = db
        self.timeZone = timeZone
        self.tick = tick
    }

    /// Described screenshots in `[start, end)`, oldest first. Idle and blocked ones are left out.
    public func frames(from start: Date, to end: Date) throws -> [Frame] {
        try db.writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT c.captured_at AS captured_at, c.interval_seconds AS interval_seconds,
                       c.is_meeting AS is_meeting, d.app_key AS app_key, d.summary_md AS summary_md,
                       d.details_json AS details_json, d.is_sensitive AS is_sensitive
                FROM captures c
                JOIN descriptions d ON d.capture_id = c.id
                WHERE c.captured_at >= ? AND c.captured_at < ?
                  AND c.is_idle = 0 AND c.is_redacted = 0
                ORDER BY c.captured_at
                """, arguments: [start, end])
            return rows.map { row in
                let interval: Int? = row["interval_seconds"]
                return Frame(
                    at: row["captured_at"],
                    seconds: interval.map(TimeInterval.init) ?? tick,
                    appKey: row["app_key"],
                    summary: row["summary_md"],
                    details: TimelineFrame.details(json: row["details_json"]),
                    isSensitive: row["is_sensitive"] ?? false,
                    isMeeting: row["is_meeting"] ?? false
                )
            }
        }
    }

    /// Screenshots of `day` still waiting for a description. The curator leaves a day alone
    /// until this is zero.
    public func pendingFrames(day: String) throws -> Int {
        guard let range = DayBoundaries.range(day: day, timeZone: timeZone) else { return 0 }
        return try db.writer.read { db in
            try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM captures
                WHERE captured_at >= ? AND captured_at < ? AND describe_status = ?
                """, arguments: [range.start, range.end, DescribeStatus.pending.rawValue]) ?? 0
        }
    }

    /// Whether `day` has any screenshot at all.
    public func hasCaptures(day: String) throws -> Bool {
        guard let range = DayBoundaries.range(day: day, timeZone: timeZone) else { return false }
        return try db.writer.read { db in
            try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM captures WHERE captured_at >= ? AND captured_at < ?)
                """, arguments: [range.start, range.end]) ?? false
        }
    }

    /// Whether `repo` (`owner/repo`, normalized) was on screen in `[start, end)`: a GitHub address
    /// under it, or a window title naming it. Only answers yes or no for the project bar; the
    /// address and the title never leave this function.
    public func repoSeen(_ repo: String, from start: Date, to end: Date) throws -> Bool {
        let repo = repo.lowercased()
        let rows = try db.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT browser_url, window_title FROM captures
                WHERE captured_at >= ? AND captured_at < ? AND is_redacted = 0
                  AND (INSTR(LOWER(COALESCE(browser_url, '')), ?) > 0 OR INSTR(LOWER(COALESCE(window_title, '')), ?) > 0)
                """, arguments: [start, end, repo, repo])
        }
        return rows.contains { row in
            let url: String? = row["browser_url"]
            if let stripped = url.flatMap(ProjectRuleMatcher.strippedURL),
               ProjectRuleMatcher.url(stripped, startsWith: "github.com/" + repo) {
                return true
            }
            let title: String? = row["window_title"]
            return title.map { Self.containsName(repo, in: $0.lowercased()) } ?? false
        }
    }

    /// Whether a page on `domain` (or under it) was on screen in `[start, end)`. Yes or no only,
    /// like `repoSeen`.
    public func domainSeen(_ domain: String, from start: Date, to end: Date) throws -> Bool {
        let rows = try db.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT url_host, browser_url FROM captures
                WHERE captured_at >= ? AND captured_at < ? AND is_redacted = 0
                  AND (INSTR(LOWER(COALESCE(url_host, '')), ?) > 0 OR INSTR(LOWER(COALESCE(browser_url, '')), ?) > 0)
                """, arguments: [start, end, domain, domain])
        }
        return rows.contains { row in
            let host: String? = row["url_host"]
            let url: String? = row["browser_url"]
            return [host.flatMap(ProjectRuleMatcher.normalizedDomain), ProjectRuleMatcher.host(of: url)]
                .compactMap { $0 }
                .contains { ProjectRuleMatcher.host($0, isUnder: domain) }
        }
    }

    /// `name` appears in `text` with no letter, digit, `-`, `_` or `.` touching either end, so
    /// `me/app` is not found in `me/apple`.
    static func containsName(_ name: String, in text: String) -> Bool {
        func joins(_ character: Character) -> Bool { character.isLetterOrNumber || "-_.".contains(character) }
        var searchStart = text.startIndex
        while let range = text.range(of: name, range: searchStart..<text.endIndex) {
            let before = range.lowerBound == text.startIndex || !joins(text[text.index(before: range.lowerBound)])
            let after = range.upperBound == text.endIndex || !joins(text[range.upperBound])
            if before && after { return true }
            searchStart = text.index(after: range.lowerBound)
        }
        return false
    }

    /// Folded free-text hint → minutes and days, over `[start, end)`.
    public func hintTallies(from start: Date, to end: Date) throws -> [String: Tally] {
        Self.tallies(try frames(from: start, to: end), timeZone: timeZone)
    }

    static func tallies(_ frames: [Frame], timeZone: TimeZone) -> [String: Tally] {
        var result: [String: Tally] = [:]
        for frame in frames {
            guard let hint = frame.details.projectHint else { continue }
            let folded = ProjectEntry.fold(hint)
            guard !folded.isEmpty else { continue }
            result[folded, default: Tally()].minutes += frame.seconds / 60
            result[folded, default: Tally()].days.insert(DayBoundaries.dayString(frame.at, timeZone: timeZone))
        }
        return result
    }

    /// The evidence for a project called any of `spellings`: hints that are one of them, or that
    /// contain one of at least four characters ("Acme Q3 deck" counts for "Acme").
    public static func tally(for spellings: [String], in tallies: [String: Tally]) -> Tally {
        let names = Set(spellings.map(ProjectEntry.fold).filter { !$0.isEmpty })
        var total = Tally()
        for (hint, tally) in tallies {
            let hit = names.contains(hint) || names.contains { $0.count >= 4 && Self.containsWord($0, in: hint) }
            guard hit else { continue }
            total.minutes += tally.minutes
            total.days.formUnion(tally.days)
        }
        return total
    }

    /// `word` appears in `text` on word boundaries.
    static func containsWord(_ word: String, in text: String) -> Bool {
        guard let range = text.range(of: word) else { return false }
        let before = range.lowerBound == text.startIndex || !text[text.index(before: range.lowerBound)].isLetterOrNumber
        let after = range.upperBound == text.endIndex || !text[range.upperBound].isLetterOrNumber
        return before && after
    }
}

private extension Character {
    var isLetterOrNumber: Bool { isLetter || isNumber }
}
