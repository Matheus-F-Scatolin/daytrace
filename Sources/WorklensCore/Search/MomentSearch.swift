import Foundation
import GRDB

/// One line of the ⌘F field's list (UX 19): a stretch of a day whose words matched.
public struct MomentHit: Sendable, Equatable, Identifiable {
    /// The stretch's own id, or the screenshot's while its stretch has not been put together yet.
    public var id: String
    public var day: String
    /// When the stretch started, which is the time its row in the detail window says.
    public var start: Date
    public var appKey: String?
    public var appName: String
    /// The line to show, already redacted, on one line and cut to start near the match.
    public var line: [Piece]

    /// A run of the line, semibold when it is what was typed.
    public struct Piece: Sendable, Equatable {
        public var text: String
        public var matches: Bool

        public init(_ text: String, matches: Bool = false) {
            self.text = text
            self.matches = matches
        }
    }

    public var text: String { line.map(\.text).joined() }

    /// `Tue 6 Oct · 14:10`.
    public func when(timeZone: TimeZone = .current, locale: Locale = .autoupdatingCurrent) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return "\(formatter.string(from: start)) · \(Format.clock(start, timeZone: timeZone, locale: locale))"
    }
}

/// What ⌘F asks of the text already on disk: the newest stretches that hold every word typed, in
/// what was on screen, what it was summarized as, or the app's own name. No model call.
///
/// Newest first and one row per stretch, where `SearchService` ranks the best match first; the
/// command line and the MCP server keep that one, byte for byte. The words shown go through the
/// same `TextRedactor` as the MCP server's snippets.
public struct MomentSearch: Sendable {
    /// How many results the field lists.
    public static let limit = 7
    /// Rows read before the search stops looking for one more stretch.
    static let scan = 5_000

    private let db: Database
    private let labels: TimelineLabels
    private let redactor: TextRedactor

    public init(_ db: Database, labels: TimelineLabels = TimelineLabels(), redactor: TextRedactor) {
        self.db = db
        self.labels = labels
        self.redactor = redactor
    }

    /// Under the field when no moment holds the words.
    public static func nothing(_ query: String) -> String { L10n.format("Nothing found for “%@”.", query) }

    /// The words typed, without the punctuation a search ignores.
    static func words(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: CharacterSet.alphanumerics.inverted) }
            .filter { !$0.isEmpty }
    }

    public func newest(_ query: String, limit: Int = MomentSearch.limit) throws -> [MomentHit] {
        let words = Self.words(query)
        guard limit > 0, !words.isEmpty else { return [] }
        return try db.writer.read { db in
            var groups = try textGroups(db, words: words, keys: nil, limit: limit)
            // A word can be the app's name instead of something in it: `slack invoice`.
            let apps = try String.fetchAll(db, sql: "SELECT DISTINCT app_key FROM activity_blocks")
            let inNames = words.filter { word in apps.contains { names($0, hold: word) } }
            if !inNames.isEmpty {
                let keys = Set(apps.filter { key in inNames.allSatisfy { names(key, hold: $0) } })
                let rest = words.filter { !inNames.contains($0) }
                let more = rest.isEmpty
                    ? try appGroups(db, keys: keys, limit: limit)
                    : try textGroups(db, words: rest, keys: keys, limit: limit)
                let known = Set(groups.map(\.id))
                groups += more.filter { !known.contains($0.id) }
            }
            return try groups.sorted { $0.start > $1.start }.prefix(limit).map { try hit($0, words: words, db: db) }
        }
    }

    // MARK: - Internals

    private struct Group {
        var id: String
        var day: String
        var start: Date
        var appKey: String?
        var appName: String?
        var summary: String?
        /// The best row of the stretch, for its words, with the expression that found it.
        var row: (id: Int64, weight: Double, match: String)?
    }

    private func names(_ key: String, hold word: String) -> Bool {
        word.count > 1 && ReaderShellCopy.appName(key, labels: labels).range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// The newest stretches whose text holds every word. Rows come newest first from one sorted
    /// read, so it stops as soon as enough stretches are complete, and the words around the match
    /// are cut out only for the ones that are shown.
    private func textGroups(
        _ db: GRDB.Database, words: [String], keys: Set<String>?, limit: Int
    ) throws -> [Group] {
        guard let match = SearchQuery.startsExpression(words) else { return [] }
        let rows = try Row.fetchCursor(db, sql: """
            SELECT search_fts.rowid AS doc_id, search_fts.capture_id AS capture_id,
                   search_fts.day AS day, search_fts.kind AS kind,
                   c.captured_at AS captured_at, c.app_name AS app_name
            FROM search_fts
            JOIN captures c ON c.id = search_fts.capture_id
            WHERE search_fts MATCH ?
            ORDER BY c.captured_at DESC
            LIMIT \(Self.scan)
            """, arguments: [match])
        var groups: [Group] = []
        var index: [String: Int] = [:]
        var blocks: [String: [ActivityBlock]] = [:]
        while let row = try rows.next() {
            let day: String = row["day"]
            let at: Date = row["captured_at"]
            if blocks[day] == nil { blocks[day] = try screenBlocks(db, day: day) }
            let block = blocks[day]?.last { $0.startAt <= at && at <= $0.endAt }
            // Away and idle time is not a moment of yours, and has no row to open.
            if let block, StatsAggregator.isInactive(block) { continue }
            if let keys, !(block.map { keys.contains($0.appKey) } ?? false) { continue }
            let captureId: String = row["capture_id"]
            let id = block?.id ?? captureId
            let weight = SearchKind(rawValue: row["kind"])?.rankWeight ?? 0
            let found = (id: row["doc_id"] as Int64, weight: weight, match: match)
            if let known = index[id] {
                if weight > groups[known].row?.weight ?? 0 { groups[known].row = found }
                continue
            }
            // One more stretch than asked for has begun, so the last one is complete.
            if groups.count == limit { break }
            index[id] = groups.count
            groups.append(Group(
                id: id, day: day, start: block?.startAt ?? at, appKey: block?.appKey,
                appName: row["app_name"], summary: block?.summaryMd, row: found
            ))
        }
        return groups
    }

    /// The newest stretches in one of `keys` that were summarized: only an app's name was typed.
    private func appGroups(_ db: GRDB.Database, keys: Set<String>, limit: Int) throws -> [Group] {
        guard !keys.isEmpty else { return [] }
        let ordered = keys.sorted()
        return try ActivityBlock.fetchAll(db, sql: """
            SELECT * FROM activity_blocks
            WHERE source = 'screen' AND app_key IN (\(databaseQuestionMarks(count: ordered.count)))
              AND trim(COALESCE(summary_md, '')) <> ''
            ORDER BY start_at DESC LIMIT \(limit * 4)
            """, arguments: StatementArguments(ordered))
            .filter { !StatsAggregator.isInactive($0) }
            .prefix(limit)
            .map { Group(id: $0.id, day: $0.day, start: $0.startAt, appKey: $0.appKey, summary: $0.summaryMd) }
    }

    private func screenBlocks(_ db: GRDB.Database, day: String) throws -> [ActivityBlock] {
        try ActivityBlock.fetchAll(db, sql: """
            SELECT * FROM activity_blocks WHERE day = ? AND source = 'screen' ORDER BY start_at
            """, arguments: [day])
    }

    /// The stretch's own sentence when it holds the match, since that is the row the click opens;
    /// otherwise the words around the match, from wherever on the screen they were.
    private func hit(_ group: Group, words: [String], db: GRDB.Database) throws -> MomentHit {
        let summary = group.summary.map(clean) ?? ""
        var text = summary
        if let row = group.row, !words.contains(where: { !Self.matches(of: [$0], in: summary).isEmpty }) {
            let around = try String.fetchOne(db, sql: """
                SELECT snippet(search_fts, 0, '', '', '…', 20) FROM search_fts
                WHERE search_fts MATCH ? AND rowid = ?
                """, arguments: [row.match, row.id])
            text = around.map(clean) ?? summary
        }
        return MomentHit(
            id: group.id, day: group.day, start: group.start, appKey: group.appKey,
            appName: group.appKey.map { ReaderShellCopy.appName($0, labels: labels) } ?? group.appName ?? "",
            line: Self.line(text, words: words)
        )
    }

    private func clean(_ text: String) -> String {
        redactor.redact(text).text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The runs of `text` that start a word with one of `words`, in order and never overlapping.
    static func matches(of words: [String], in text: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        for word in words {
            var from = text.startIndex
            while from < text.endIndex, let range = text.range(
                of: word, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex
            ), !range.isEmpty {
                let starts = range.lowerBound == text.startIndex
                    || !(text[text.index(before: range.lowerBound)].isLetter || text[text.index(before: range.lowerBound)].isNumber)
                if starts { found.append(range) }
                from = range.upperBound
            }
        }
        var kept: [Range<String.Index>] = []
        for range in found.sorted(by: { $0.lowerBound == $1.lowerBound ? $0.upperBound > $1.upperBound : $0.lowerBound < $1.lowerBound })
        where kept.last.map({ $0.upperBound <= range.lowerBound }) ?? true {
            kept.append(range)
        }
        return kept
    }

    /// A match further in than this would be cut off the end of the row…
    static let farIn = 34
    /// …so the line starts at the word this far before it.
    static let lead = 22

    static func line(_ text: String, words: [String]) -> [MomentHit.Piece] {
        var shown = text
        if let first = matches(of: words, in: text).first {
            let distance = text.distance(from: text.startIndex, to: first.lowerBound)
            if distance > farIn {
                let edge = text.index(first.lowerBound, offsetBy: -lead)
                if let space = text[..<edge].lastIndex(of: " ") {
                    shown = "…" + text[text.index(after: space)...]
                }
            }
        }
        var pieces: [MomentHit.Piece] = []
        var from = shown.startIndex
        for range in matches(of: words, in: shown) {
            if from < range.lowerBound { pieces.append(.init(String(shown[from..<range.lowerBound]))) }
            pieces.append(.init(String(shown[range]), matches: true))
            from = range.upperBound
        }
        if from < shown.endIndex { pieces.append(.init(String(shown[from...]))) }
        return pieces
    }
}

/// The moment a result opens, as the detail window finds it again in its own list: the app and the
/// time, never an index, so a chart rebuilt under the window still has it.
public struct FoundMoment: Sendable, Equatable {
    public var appKey: String?
    public var start: Date
    /// Told apart from the last time the same moment was opened, so it is washed again.
    public var opening: Int

    public init(appKey: String?, start: Date, opening: Int = 0) {
        self.appKey = appKey
        self.start = start
        self.opening = opening
    }

    /// The bar that lists the moment: its app's own, else Others when it is in there, else Total.
    public func barIndex(in chart: Waterfall) -> Int? {
        if let appKey {
            if let own = chart.steps.firstIndex(where: { $0.kind == .app && $0.key == appKey }) { return own }
            if let others = chart.steps.firstIndex(where: { $0.kind == .others }),
               WaterfallDetail.keys(for: chart.steps[others], in: chart).contains(appKey) {
                return others
            }
        }
        return chart.steps.firstIndex { $0.kind == .total }
    }

    /// The row of `detail` it is: the last one of its app that had started by then (the same
    /// sentence twice in a row is listed once, at its first time), or the app's first.
    public func row(in detail: WaterfallDetail) -> String? {
        let own = detail.moments.filter { appKey == nil || $0.key == appKey }
        return (own.last { $0.start <= start } ?? own.first)?.id
    }
}
