import Foundation
import GRDB
import Testing
@testable import WorklensCore

/// #50: the `catalog_changes` table, its store, and who filed an assigned stretch.
@Suite("CatalogChangeStore")
struct CatalogChangeStoreTests {
    private func at(_ minute: Double) -> Date { Date(timeIntervalSince1970: 1_790_000_000 + minute * 60) }

    private func line(_ minute: Double, _ action: CatalogAction, undoes: Int64? = nil) -> CatalogChange {
        CatalogChange(
            id: 0, at: at(minute), actor: .curator, action: action, summary: "Archived Daytrace",
            before: "{}", after: "{\"projects\":[]}", undoes: undoes
        )
    }

    @Test("the migration adds the table, its index, and created_by on assignments")
    func schema() throws {
        let db = try Database.inMemory()
        #expect(Migrations.tableNames.contains("catalog_changes"))
        let (columns, indexes, assignmentColumns) = try db.writer.read { db in
            (
                try db.columns(in: "catalog_changes").map(\.name),
                try db.indexes(on: "catalog_changes").map(\.name),
                try db.columns(in: "project_assignments").map(\.name)
            )
        }
        #expect(columns == ["id", "at", "actor", "action", "summary", "before_json", "after_json", "undone_at", "undoes_id"])
        #expect(indexes.contains("idx_catalog_changes_at"))
        #expect(assignmentColumns.last == "created_by")
    }

    @Test("rows written before the column say the user filed them")
    func olderRowsAreTheUsers() throws {
        let db = try Database.inMemory()
        try db.writer.write { db in
            try db.execute(
                sql: "INSERT INTO project_assignments (from_at, to_at, project_key, created_at) VALUES (?, ?, ?, ?)",
                arguments: [at(0), at(30), "acme", at(40)]
            )
        }
        let store = ProjectAssignmentStore(db)
        #expect(try store.all().map(\.createdBy) == [.user])
        let row = try store.insert(from: at(50), to: at(60), projectKey: "acme", createdAt: at(70), createdBy: .agent("claude"))
        #expect(try store.assignment(id: row.id)?.createdBy == .agent("claude"))
    }

    @Test("an assignment decodes without created_by as the user's")
    func assignmentDecodesOlderJSON() throws {
        let json = #"{"id": 3, "from": 0, "to": 60, "project": "acme", "created_at": 120}"#
        let row = try JSONDecoder().decode(ProjectAssignment.self, from: Data(json.utf8))
        #expect(row.createdBy == .user && row.projectKey == "acme")
    }

    @Test("insert, read back, newest first with paging, and mark undone once")
    func roundTrip() throws {
        let store = CatalogChangeStore(try Database.inMemory())
        let first = try store.insert(line(0, .archive))
        let second = try store.insert(line(5, .merge))
        let third = try store.insert(line(5, .undo, undoes: first.id))
        #expect(first.id > 0 && second.id > first.id && third.id > second.id)

        let read = try #require(try store.change(id: third.id))
        #expect(read.action == .undo && read.undoes == first.id && read.actor == .curator)
        #expect(read.summary == "Archived Daytrace" && read.after == "{\"projects\":[]}" && read.at == at(5))
        #expect(try store.change(id: 99) == nil)

        #expect(try store.recent().map(\.id) == [third.id, second.id, first.id])
        #expect(try store.recent(limit: 1, offset: 1).map(\.id) == [second.id])

        #expect(try store.markUndone(id: first.id, at: at(10)))
        #expect(try !store.markUndone(id: first.id, at: at(11)))
        #expect(try store.change(id: first.id)?.undoneAt == at(10))
    }
}
