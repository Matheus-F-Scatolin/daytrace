import Foundation
import GRDB

/// `catalog_changes` (#50): the change log `CatalogEditor` writes, one row per catalog write by
/// anyone, newest first when read. The summaries and payloads name projects and people, so
/// nothing here logs.
public struct CatalogChangeStore: Sendable {
    private let db: Database

    public init(_ db: Database) { self.db = db }

    /// Stores `change` (its `id` is ignored) and returns it with the id it was given.
    @discardableResult
    public func insert(_ change: CatalogChange) throws -> CatalogChange {
        try db.writer.write { db in try Self.insert(db, change) }
    }

    public func change(id: Int64) throws -> CatalogChange? {
        try db.writer.read { db in try Self.change(db, id: id) }
    }

    /// Newest first: by time, then by id, so lines written in the same instant keep their order.
    public func recent(limit: Int = 200, offset: Int = 0) throws -> [CatalogChange] {
        try db.writer.read { db in
            guard try db.tableExists("catalog_changes") else { return [] }
            return try Row.fetchAll(
                db, sql: "SELECT * FROM catalog_changes ORDER BY at DESC, id DESC LIMIT ? OFFSET ?",
                arguments: [max(0, limit), max(0, offset)]
            ).map(Self.change(from:))
        }
    }

    public func count() throws -> Int {
        try db.writer.read { db in
            guard try db.tableExists("catalog_changes") else { return 0 }
            return try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM catalog_changes") ?? 0
        }
    }

    /// Returns whether a line was marked.
    @discardableResult
    public func markUndone(id: Int64, at: Date) throws -> Bool {
        try db.writer.write { db in try Self.markUndone(db, id: id, at: at) }
    }

    // MARK: Inside a transaction

    static func insert(_ db: GRDB.Database, _ change: CatalogChange) throws -> CatalogChange {
        try db.execute(
            sql: """
                INSERT INTO catalog_changes (at, actor, action, summary, before_json, after_json, undone_at, undoes_id)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                change.at, change.actor.rawValue, change.action.rawValue, change.summary,
                change.before, change.after, change.undoneAt, change.undoes,
            ]
        )
        var stored = change
        stored.id = db.lastInsertedRowID
        return stored
    }

    static func change(_ db: GRDB.Database, id: Int64) throws -> CatalogChange? {
        guard try db.tableExists("catalog_changes") else { return nil }
        return try Row.fetchOne(db, sql: "SELECT * FROM catalog_changes WHERE id = ?", arguments: [id])
            .map(change(from:))
    }

    static func markUndone(_ db: GRDB.Database, id: Int64, at: Date) throws -> Bool {
        try db.execute(
            sql: "UPDATE catalog_changes SET undone_at = ? WHERE id = ? AND undone_at IS NULL", arguments: [at, id]
        )
        return db.changesCount > 0
    }

    private static func change(from row: Row) -> CatalogChange {
        let actionName: String = row["action"]
        return CatalogChange(
            id: row["id"],
            at: row["at"],
            actor: CatalogActor(rawValue: row["actor"]),
            action: CatalogAction(rawValue: actionName) ?? .update,
            summary: row["summary"],
            before: row["before_json"],
            after: row["after_json"],
            undoneAt: row["undone_at"],
            undoes: row["undoes_id"]
        )
    }
}
