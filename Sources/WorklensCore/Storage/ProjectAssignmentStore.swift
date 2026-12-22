import Foundation
import GRDB

/// A stretch of time you said was one project (#324): `worklens projects assign`.
public struct ProjectAssignment: Sendable, Equatable, Codable {
    /// The key of a stretch you took out of every project (UX 25). No project can have it: a
    /// key is never empty.
    public static let noProject = ""

    public var id: Int64
    public var from: Date
    public var to: Date
    public var projectKey: String
    public var createdAt: Date
    /// Who filed it (#50): `user` for every row written before the change log, or the actor
    /// whose `assign` wrote it.
    public var createdBy: CatalogActor

    public init(id: Int64, from: Date, to: Date, projectKey: String, createdAt: Date, createdBy: CatalogActor = .user) {
        self.id = id
        self.from = from
        self.to = to
        self.projectKey = projectKey
        self.createdAt = createdAt
        self.createdBy = createdBy
    }

    /// Does `self` win an overlap with `other`? The newest does; the higher id breaks a tie.
    public func isNewer(than other: ProjectAssignment) -> Bool {
        (createdAt, id) > (other.createdAt, other.id)
    }

    enum CodingKeys: String, CodingKey {
        case id, from, to
        case projectKey = "project"
        case createdAt = "created_at"
        case createdBy = "created_by"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int64.self, forKey: .id)
        from = try container.decode(Date.self, forKey: .from)
        to = try container.decode(Date.self, forKey: .to)
        projectKey = try container.decode(String.self, forKey: .projectKey)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        createdBy = try container.decodeIfPresent(CatalogActor.self, forKey: .createdBy) ?? .user
    }
}

/// `project_assignments`: insert, delete by id, read what overlaps a range. Nothing here logs.
public struct ProjectAssignmentStore: Sendable {
    private let db: Database

    public init(_ db: Database) { self.db = db }

    @discardableResult
    public func insert(
        from: Date, to: Date, projectKey: String, createdAt: Date = Date(), createdBy: CatalogActor = .user
    ) throws -> ProjectAssignment {
        try db.writer.write { db in
            try Self.insert(db, from: from, to: to, projectKey: projectKey, createdAt: createdAt, createdBy: createdBy)
        }
    }

    /// Returns whether a row went.
    @discardableResult
    public func delete(id: Int64) throws -> Bool {
        try db.writer.write { db in
            try db.execute(sql: "DELETE FROM project_assignments WHERE id = ?", arguments: [id])
            return db.changesCount > 0
        }
    }

    public func assignment(id: Int64) throws -> ProjectAssignment? {
        try fetch("SELECT * FROM project_assignments WHERE id = ?", [id]).first
    }

    /// Every row, oldest stretch first.
    public func all() throws -> [ProjectAssignment] {
        try fetch("SELECT * FROM project_assignments ORDER BY from_at, id", [])
    }

    /// Rows that overlap `[from, to)`, oldest stretch first.
    public func overlapping(from: Date, to: Date) throws -> [ProjectAssignment] {
        try fetch(
            "SELECT * FROM project_assignments WHERE from_at < ? AND to_at > ? ORDER BY from_at, id",
            [to, from]
        )
    }

    public func count(projectKey: String) throws -> Int {
        try db.writer.read { db in
            guard try db.tableExists("project_assignments") else { return 0 }
            return try Int.fetchOne(
                db, sql: "SELECT COUNT(*) FROM project_assignments WHERE project_key = ?", arguments: [projectKey]
            ) ?? 0
        }
    }

    /// Points every row on `key` at `target`: what `projects merge` does. Returns how many moved.
    @discardableResult
    public func reassign(projectKey key: String, to target: String) throws -> Int {
        try db.writer.write { db in
            try db.execute(
                sql: "UPDATE project_assignments SET project_key = ? WHERE project_key = ?", arguments: [target, key]
            )
            return db.changesCount
        }
    }

    /// A read-only database an older app has not migrated has no table yet: no rows, not an error.
    private func fetch(_ sql: String, _ arguments: StatementArguments) throws -> [ProjectAssignment] {
        try db.writer.read { db in try Self.fetch(db, sql, arguments) }
    }

    // MARK: Inside a transaction (#50)

    // `CatalogEditor` writes rows, its change-log line and `taxonomy.json` in one transaction, so
    // it works on the open connection rather than through `db.writer`, which is not reentrant.

    static func insert(
        _ db: GRDB.Database, id: Int64? = nil, from: Date, to: Date, projectKey: String, createdAt: Date,
        createdBy: CatalogActor
    ) throws -> ProjectAssignment {
        try db.execute(
            sql: """
                INSERT INTO project_assignments (id, from_at, to_at, project_key, created_at, created_by)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
            arguments: [id, from, to, projectKey, createdAt, createdBy.rawValue]
        )
        return ProjectAssignment(
            id: db.lastInsertedRowID, from: from, to: to, projectKey: projectKey, createdAt: createdAt,
            createdBy: createdBy
        )
    }

    static func rows(_ db: GRDB.Database, projectKey: String) throws -> [ProjectAssignment] {
        try fetch(db, "SELECT * FROM project_assignments WHERE project_key = ? ORDER BY id", [projectKey])
    }

    static func rows(_ db: GRDB.Database, ids: [Int64]) throws -> [ProjectAssignment] {
        guard !ids.isEmpty else { return [] }
        let marks = Array(repeating: "?", count: ids.count).joined(separator: ", ")
        return try fetch(
            db, "SELECT * FROM project_assignments WHERE id IN (\(marks)) ORDER BY id", StatementArguments(ids)
        )
    }

    static func delete(_ db: GRDB.Database, ids: [Int64]) throws {
        for id in ids {
            try db.execute(sql: "DELETE FROM project_assignments WHERE id = ?", arguments: [id])
        }
    }

    static func reassign(_ db: GRDB.Database, projectKey key: String, to target: String) throws {
        try db.execute(
            sql: "UPDATE project_assignments SET project_key = ? WHERE project_key = ?", arguments: [target, key]
        )
    }

    private static func fetch(
        _ db: GRDB.Database, _ sql: String, _ arguments: StatementArguments
    ) throws -> [ProjectAssignment] {
        guard try db.tableExists("project_assignments") else { return [] }
        let hasActor = try db.columns(in: "project_assignments").contains { $0.name == "created_by" }
        return try Row.fetchAll(db, sql: sql, arguments: arguments).map { row in
            ProjectAssignment(
                id: row["id"], from: row["from_at"], to: row["to_at"],
                projectKey: row["project_key"], createdAt: row["created_at"],
                createdBy: hasActor ? CatalogActor(rawValue: row["created_by"]) : .user
            )
        }
    }
}
