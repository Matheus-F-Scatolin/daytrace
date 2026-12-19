import Foundation
import GRDB

/// `catalog_rule_votes` (#51): for each catalog rule and local day, how many described frames the
/// rule hit where the screenshot model's answer agreed with it and how many where the model
/// overruled it. `DescribeWorker` records one vote per hit; the curator reads the totals and drops
/// a rule the model overrules most of the time (`RuleVoteStore.Totals.isOverruled`). Rule ids name
/// projects and matches, so nothing here logs.
public struct RuleVoteStore: Sendable {
    public struct Totals: Sendable, Equatable {
        public var agreed: Int
        public var disagreed: Int

        public init(agreed: Int = 0, disagreed: Int = 0) {
            self.agreed = agreed
            self.disagreed = disagreed
        }

        public var total: Int { agreed + disagreed }

        /// Enough answers to judge, and the model overruled the rule on more than two in three.
        public func isOverruled(minimumAnswers: Int = RuleVoteStore.minimumAnswers) -> Bool {
            total >= minimumAnswers && Double(disagreed) > Double(total) * 2 / 3
        }
    }

    /// Fewer answers than this never get a rule dropped.
    public static let minimumAnswers = 12

    private let db: Database

    public init(_ db: Database) { self.db = db }

    /// Adds one vote for `ruleID` on `day` (`YYYY-MM-DD`, local).
    public func record(ruleID: String, day: String, agreed: Bool) throws {
        try db.writer.write { db in try Self.record(db, ruleID: ruleID, day: day, agreed: agreed) }
    }

    /// Totals per rule id over the days `since...` (inclusive), or every day when nil.
    public func totals(since day: String? = nil) throws -> [String: Totals] {
        try db.writer.read { db in
            guard try db.tableExists("catalog_rule_votes") else { return [:] }
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT rule_id, SUM(agreed) AS agreed, SUM(disagreed) AS disagreed
                    FROM catalog_rule_votes WHERE ? IS NULL OR day >= ? GROUP BY rule_id
                    """,
                arguments: [day, day]
            )
            var result: [String: Totals] = [:]
            for row in rows {
                result[row["rule_id"]] = Totals(agreed: row["agreed"] ?? 0, disagreed: row["disagreed"] ?? 0)
            }
            return result
        }
    }

    /// Forgets every vote for `ruleID`, for a rule that was dropped or rewritten.
    public func clear(ruleID: String) throws {
        try db.writer.write { db in
            try db.execute(sql: "DELETE FROM catalog_rule_votes WHERE rule_id = ?", arguments: [ruleID])
        }
    }

    // MARK: Inside a transaction

    static func record(_ db: GRDB.Database, ruleID: String, day: String, agreed: Bool) throws {
        try db.execute(
            sql: """
                INSERT INTO catalog_rule_votes (rule_id, day, agreed, disagreed) VALUES (?, ?, ?, ?)
                ON CONFLICT(rule_id, day) DO UPDATE SET
                  agreed = agreed + excluded.agreed, disagreed = disagreed + excluded.disagreed
                """,
            arguments: [ruleID, day, agreed ? 1 : 0, agreed ? 0 : 1]
        )
    }

    /// Moves every vote for `source` onto `target`, adding to any `target` already has on a day:
    /// a rule whose id changed because its project's key did (#52) keeps its record.
    static func move(_ db: GRDB.Database, from source: String, to target: String) throws {
        guard source != target, try db.tableExists("catalog_rule_votes") else { return }
        try db.execute(
            sql: """
                INSERT INTO catalog_rule_votes (rule_id, day, agreed, disagreed)
                SELECT ?, day, agreed, disagreed FROM catalog_rule_votes WHERE rule_id = ? AND true
                ON CONFLICT(rule_id, day) DO UPDATE SET
                  agreed = agreed + excluded.agreed, disagreed = disagreed + excluded.disagreed
                """,
            arguments: [target, source]
        )
        try db.execute(sql: "DELETE FROM catalog_rule_votes WHERE rule_id = ?", arguments: [source])
    }
}
