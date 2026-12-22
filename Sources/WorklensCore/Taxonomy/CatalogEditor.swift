import Foundation
import GRDB

/// The one way to write the project catalog (#50): the learner, the curator, an agent over MCP,
/// the CLI and Settings all call `apply`, and every write becomes one line of the change log
/// (`catalog_changes`) that `undo` can take back.
///
/// **One write.** The assignment rows, the log line and `taxonomy.json` are written inside one
/// SQLite transaction, with the file saved last: a save that fails (validation included) rolls the
/// rows and the line back. What is left is the other way round: the file is saved and the commit
/// then fails (the disk fills, the process dies between the two). The catalog then holds a change
/// the log has no line for; nothing is lost, but that change cannot be undone from the log.
///
/// **Undo** puts every item the line touched back as it was, at its old place in its list, and
/// refuses when any of them has changed since, or when it would take away an item something
/// written later still points at (`changedSince` both), so a later edit is never silently lost. The fields housekeeping recomputes do not count as a change and are left as they are now:
/// a project's status, heat and last-seen day, an entity's status and seen days, and a rule's
/// agreed and overruled counts. Undo also teaches, in the same write: undoing a merge stores a
/// never-merge pair, undoing a project's creation a negative keyword rule on its name, and
/// undoing an assignment a negative stretch rule on that time.
///
/// Summaries and payloads name projects and people; nothing here logs them.
public struct CatalogEditor: Sendable {
    private let db: Database
    private let taxonomy: TaxonomyStore
    private let timeZone: TimeZone
    private let now: @Sendable () -> Date

    public init(
        db: Database, taxonomy: TaxonomyStore, timeZone: TimeZone = .current,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.db = db
        self.taxonomy = taxonomy
        self.timeZone = timeZone
        self.now = now
    }

    /// Applies `operation` as `actor` and returns its log line. A dry run checks and plans the same
    /// change, returns its line with id 0, and writes nothing. So does an operation that would change
    /// nothing (a group the project is already in, a patch that repeats what is there), so the log
    /// only holds lines that did something.
    @discardableResult
    public func apply(_ operation: CatalogOperation, actor: CatalogActor, dryRun: Bool = false) throws -> CatalogChange {
        let at = now()
        if dryRun {
            return try db.writer.read { db in try perform(operation, actor: actor, at: at, in: db, write: false) }
        }
        return try db.writer.write { db in try perform(operation, actor: actor, at: at, in: db, write: true) }
    }

    /// Undoes line `id` and returns the `undo` line written for it.
    @discardableResult
    public func undo(_ id: Int64, actor: CatalogActor) throws -> CatalogChange {
        let at = now()
        return try db.writer.write { db in try performUndo(id, actor: actor, at: at, in: db) }
    }

    /// Takes line `id` back the way `undo` does, but teaches nothing and writes no line of its own:
    /// the line itself is deleted, so What changed reads as if it never ran. Only the migration's
    /// rollback uses it (#52), for its own lines, when another writer got in between and the
    /// file's old bytes cannot simply go back. Refuses as `undo` does.
    func revert(_ id: Int64) throws {
        let at = now()
        try db.writer.write { db in _ = try performUndo(id, actor: .migration, at: at, in: db, revert: true) }
    }

    /// The newest lines first.
    public func changes(limit: Int = 200) throws -> [CatalogChange] {
        try CatalogChangeStore(db).recent(limit: limit)
    }

    /// How many changes the log holds.
    public func changeCount() throws -> Int { try CatalogChangeStore(db).count() }

    // MARK: Apply

    private func perform(
        _ operation: CatalogOperation, actor: CatalogActor, at: Date, in db: GRDB.Database, write: Bool
    ) throws -> CatalogChange {
        let base = try freshTaxonomy()
        let old = CatalogDraft(base)
        var draft = old
        let planned = try draft.apply(operation, actor: actor, today: DayBoundaries.dayString(at, timeZone: timeZone))
        draft.projects = ProjectEntry.tidied(draft.projects, changedFrom: old.projects)
        let next = draft.taxonomy(over: base)
        try Self.validate(next)
        if let key = planned.requiresNoStretches {
            // An assignment names its project by key; forgetting the key would orphan it.
            let filed = try ProjectAssignmentStore.rows(db, projectKey: key).count
            guard filed == 0 else { throw CatalogEditorError.stretchesFiled(key, filed) }
        }
        for key in planned.removes {
            if try !ProjectAssignmentStore.rows(db, projectKey: key).isEmpty { throw CatalogEditorError.projectHasTime(key) }
        }

        var rowsBefore: [ProjectAssignment] = []
        var rowsAfter: [ProjectAssignment] = []
        switch planned.assignments {
        case .none:
            break
        case let .reassign(source, target):
            rowsBefore = try ProjectAssignmentStore.rows(db, projectKey: source)
            if write {
                try ProjectAssignmentStore.reassign(db, projectKey: source, to: target)
                rowsAfter = try ProjectAssignmentStore.rows(db, ids: rowsBefore.map(\.id))
            } else {
                rowsAfter = rowsBefore.map { row in
                    var row = row
                    row.projectKey = target
                    return row
                }
            }
        case let .insert(from, to, project):
            if write {
                let row = try ProjectAssignmentStore.insert(
                    db, from: from, to: to, projectKey: project, createdAt: at, createdBy: actor
                )
                // Read back, so the payload holds the row exactly as stored.
                rowsAfter = try ProjectAssignmentStore.rows(db, ids: [row.id])
            } else {
                rowsAfter = [ProjectAssignment(id: 0, from: from, to: to, projectKey: project, createdAt: at, createdBy: actor)]
            }
        }

        var (before, after) = CatalogPayload.diff(old, draft)
        let rowIDs = Self.uniqued(rowsBefore.map(\.id) + rowsAfter.map(\.id))
        before.assignments = CatalogPayload.rowSlots(ids: rowIDs, in: rowsBefore)
        after.assignments = CatalogPayload.rowSlots(ids: rowIDs, in: rowsAfter)
        after.op = planned.op

        let change = CatalogChange(
            id: 0, at: at, actor: actor, action: planned.action, summary: planned.summary,
            before: try before.json(), after: try after.json()
        )
        var unchanged = after
        unchanged.op = nil
        guard write, unchanged != before else { return change }
        let stored = try CatalogChangeStore.insert(db, change)
        if let op = planned.op, op.op == CatalogPayload.Op.rekey, let source = op.source, let target = op.project {
            try Self.moveKeyedState(from: source, to: target, rules: old.rules, in: db)
        }
        try save(next)
        Log.storage.debug("catalog change \(stored.id): \(planned.action.rawValue)")
        return stored
    }

    // MARK: Undo

    private func performUndo(
        _ id: Int64, actor: CatalogActor, at: Date, in db: GRDB.Database, revert: Bool = false
    ) throws -> CatalogChange {
        guard let line = try CatalogChangeStore.change(db, id: id) else { throw CatalogEditorError.unknownChange(id) }
        guard line.action != .undo else { throw CatalogEditorError.cannotUndoUndo(id) }
        guard line.undoneAt == nil else { throw CatalogEditorError.alreadyUndone(id) }
        let before = try CatalogPayload.decode(line.before)
        let after = try CatalogPayload.decode(line.after)

        let base = try freshTaxonomy()
        let old = CatalogDraft(base)
        guard old.matches(after) else { throw CatalogEditorError.changedSince(id) }
        let rowIDs = Self.uniqued((before.assignments ?? []).map(\.id) + (after.assignments ?? []).map(\.id))
        let rowsNow = try ProjectAssignmentStore.rows(db, ids: rowIDs)
        for slot in after.assignments ?? [] {
            let now = rowsNow.first { $0.id == slot.id }
            guard Self.sameRow(now, slot.row) else { throw CatalogEditorError.changedSince(id) }
        }

        var draft = old
        draft.restore(before: before, after: after)
        guard try !Self.leavesDangling(before, in: draft, keepingRows: rowIDs, db: db) else {
            throw CatalogEditorError.changedSince(id)
        }
        if !revert, let op = after.op { teach(op, into: &draft, actor: actor, at: at) }
        let next = draft.taxonomy(over: base)
        try Self.validate(next)

        try ProjectAssignmentStore.delete(db, ids: rowIDs)
        for row in (before.assignments ?? []).compactMap(\.row) {
            _ = try ProjectAssignmentStore.insert(
                db, id: row.id, from: row.from, to: row.to, projectKey: row.projectKey, createdAt: row.createdAt,
                createdBy: row.createdBy
            )
        }
        if let op = after.op, op.op == CatalogPayload.Op.rekey, let source = op.source, let target = op.project {
            // The rules as the line found them, under the new key: their votes go back.
            let moved = (before.rules ?? []).compactMap(\.value).filter { $0.target == .project(source) }.map { rule in
                var rule = rule
                rule.target = .project(target)
                rule.id = CatalogRule.id(kind: rule.kind, match: rule.match, target: rule.target, negative: rule.isNegative)
                return rule
            }
            try Self.moveKeyedState(from: target, to: source, rules: moved, in: db)
        }
        if revert {
            try db.execute(sql: "DELETE FROM catalog_changes WHERE id = ?", arguments: [id])
            try save(next)
            Log.storage.debug("catalog change \(id) reverted")
            return line
        }
        let rowsRestored = try ProjectAssignmentStore.rows(db, ids: rowIDs)

        var (undoBefore, undoAfter) = CatalogPayload.diff(old, draft)
        undoBefore.assignments = CatalogPayload.rowSlots(ids: rowIDs, in: rowsNow)
        undoAfter.assignments = CatalogPayload.rowSlots(ids: rowIDs, in: rowsRestored)
        let change = CatalogChange(
            id: 0, at: at, actor: actor, action: .undo, summary: "Undid change \(id)",
            before: try undoBefore.json(), after: try undoAfter.json(), undoes: id
        )
        guard try CatalogChangeStore.markUndone(db, id: id, at: at) else { throw CatalogEditorError.alreadyUndone(id) }
        let stored = try CatalogChangeStore.insert(db, change)
        try save(next)
        Log.storage.debug("catalog change \(stored.id) undid \(id)")
        return stored
    }

    /// The "never again" record an undo leaves, so the same change is not made again by the
    /// curator: a never-merge pair, a negative keyword rule on a created project's name, or a
    /// negative stretch rule on an assigned stretch. Undoing a new key keeps that key as one of
    /// the project's aliases instead, so what was described under it still finds the project.
    private func teach(_ op: CatalogPayload.Op, into draft: inout CatalogDraft, actor: CatalogActor, at: Date) {
        let stamp = Self.iso(at)
        switch op.op {
        case CatalogPayload.Op.merge:
            guard let source = op.source, let target = op.project,
                  !draft.neverMerge.contains(where: { $0.covers(source, target) }) else { return }
            draft.neverMerge.append(NeverMergePair(source, target, createdBy: actor, createdAt: stamp))
        case CatalogPayload.Op.createProject:
            guard let key = op.project, let name = op.name else { return }
            add(
                CatalogRule(
                    kind: .keyword, match: ProjectEntry.fold(name), target: .project(key), negative: true,
                    createdBy: actor, createdAt: stamp
                ),
                to: &draft
            )
        case CatalogPayload.Op.assign:
            guard let key = op.project, key != ProjectAssignment.noProject, let from = op.from, let to = op.to
            else { return }
            add(
                CatalogRule(
                    kind: .stretch, match: Self.iso(from) + "/" + Self.iso(to), target: .project(key), negative: true,
                    createdBy: actor, createdAt: stamp
                ),
                to: &draft
            )
        case CatalogPayload.Op.rekey:
            // The new key answers back too: whatever was described under it while the line stood
            // still finds the project, unless another project answers to it by now.
            guard let newKey = op.project, let oldKey = op.source,
                  let index = draft.projects.firstIndex(where: { $0.key == oldKey }),
                  !draft.projects.contains(where: { $0.key == newKey || $0.matches(newKey) }) else { return }
            draft.projects[index].aliases = (draft.projects[index].aliases ?? []) + [newKey]
        default:
            return
        }
    }

    private func add(_ rule: CatalogRule, to draft: inout CatalogDraft) {
        guard !draft.rules.contains(where: { $0.id == rule.id }) else { return }
        draft.rules.append(rule)
    }

    /// Does taking away the items the undo deletes (those `before` did not have) leave something
    /// written since pointing at nothing? A project placed in a created group, a rule or a stretch
    /// on a created project, a rule or a person on a created organisation. A negative rule on a
    /// project that is gone is fine: undoing a create writes one itself.
    private static func leavesDangling(
        _ before: CatalogPayload, in draft: CatalogDraft, keepingRows rowIDs: [Int64], db: GRDB.Database
    ) throws -> Bool {
        func removed<V>(_ slots: [CatalogPayload.Slot<V>]?) -> Set<String> {
            Set((slots ?? []).filter { $0.value == nil }.map(\.id))
        }
        let groups = removed(before.groups)
        let projects = removed(before.projects)
        let entities = removed(before.entities)
        if draft.projects.contains(where: { $0.group.map(groups.contains) ?? false }) { return true }
        if draft.entities.contains(where: { $0.group.map(groups.contains) ?? false }) { return true }
        for rule in draft.rules {
            switch rule.target.kind {
            case .group where groups.contains(rule.target.key) && !rule.isNegative: return true
            case .project where projects.contains(rule.target.key) && !rule.isNegative: return true
            case .entity where entities.contains(rule.target.key): return true
            default: continue
            }
        }
        if draft.entities.contains(where: { $0.organisation.map(entities.contains) ?? false }) { return true }
        let kept = Set(rowIDs)
        for key in projects where try ProjectAssignmentStore.rows(db, projectKey: key).contains(where: { !kept.contains($0.id) }) {
            return true
        }
        return false
    }

    /// What a project's key names outside `taxonomy.json` and the filed stretches (which the
    /// payload carries): the votes of each rule in `rules` that targets `source`, swapped with
    /// those under the id the rule has under `target` (`RuleVoteStore.swap`), and `source`'s place
    /// on the curator's grouping list. Undo of a rekey calls it the other way round.
    private static func moveKeyedState(
        from source: String, to target: String, rules: [CatalogRule], in db: GRDB.Database
    ) throws {
        for rule in rules where rule.target == .project(source) {
            let moved = CatalogRule.id(kind: rule.kind, match: rule.match, target: .project(target), negative: rule.isNegative)
            try RuleVoteStore.swap(db, rule.id, moved)
        }
        let key = CuratorRunner.groupingDueKey
        guard let raw = try String.fetchOne(db, sql: "SELECT value FROM app_state WHERE key = ?", arguments: [key]),
              let due = try? JSONDecoder().decode([String].self, from: Data(raw.utf8)), due.contains(source)
        else { return }
        var next: [String] = []
        for item in due.map({ $0 == source ? target : $0 }) where !next.contains(item) { next.append(item) }
        try db.execute(
            sql: "UPDATE app_state SET value = ?, updated_at = ? WHERE key = ?",
            arguments: [String(decoding: try JSONEncoder().encode(next), as: UTF8.self), Date(), key]
        )
    }

    // MARK: Helpers

    /// The catalog as the file holds it now. `TaxonomyStore.current` checks the file at most every
    /// 30 s, and the app and the CLI each keep their own store: editing that cached copy could save
    /// over a write the other process made in between. The database write lock already makes
    /// editors take turns, so reading the file inside it is enough.
    private func freshTaxonomy() throws -> Taxonomy {
        guard let data = try? Data(contentsOf: taxonomy.fileURL) else { return taxonomy.current }
        do {
            return try Taxonomy.decode(data)
        } catch {
            throw TaxonomyError.invalidFile(taxonomy.fileURL, "\(error)")
        }
    }

    private func save(_ next: Taxonomy) throws {
        do {
            try taxonomy.save(next)
        } catch let TaxonomyError.invalidTaxonomy(problems) {
            throw CatalogEditorError.invalidTaxonomy(problems)
        }
    }

    /// The same check `TaxonomyStore.save` makes, before anything is written.
    private static func validate(_ next: Taxonomy) throws {
        let problems = next.validationProblems()
        guard problems.isEmpty else { throw CatalogEditorError.invalidTaxonomy(problems) }
    }

    /// Rows compared as SQLite keeps them: instants to the millisecond.
    private static func sameRow(_ now: ProjectAssignment?, _ expected: ProjectAssignment?) -> Bool {
        switch (now, expected) {
        case (nil, nil):
            return true
        case let (now?, expected?):
            let close = { (a: Date, b: Date) in abs(a.timeIntervalSince(b)) < 0.002 }
            return now.id == expected.id && now.projectKey == expected.projectKey && now.createdBy == expected.createdBy
                && close(now.from, expected.from) && close(now.to, expected.to) && close(now.createdAt, expected.createdAt)
        default:
            return false
        }
    }

    private static func uniqued(_ ids: [Int64]) -> [Int64] {
        var seen: Set<Int64> = []
        return ids.filter { seen.insert($0).inserted }
    }

    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
