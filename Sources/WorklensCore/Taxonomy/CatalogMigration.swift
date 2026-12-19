import Foundation
import GRDB

/// The one-time move of an older catalog onto the model of #50 (#52), run once on the first launch
/// of a build that has it. Every step is a `CatalogEditor` write by `.migration`, one change-log
/// line per item, so each can be undone on its own from What changed:
///
/// 1. **The house entry** becomes the Work group's general bucket: it is put in Work, and Work
///    takes its name, so its time reads "<Firm> · general" (`ProjectSpanService.houseGroups`). It
///    keeps its domains and still leaves your own domains out of every meeting.
/// 3. **Company entries a meeting domain created** (`company:<domain>`) become organisations
///    (`org:<folded name>`, the domains, the aliases as spellings, except one that reads as a
///    sentence) and leave the project list (`organisationPlan(for:in:stamp:)`, which the MCP's
///    `make_organisation` runs on any project). A meeting with one of those domains is then the Work
///    group's general time, also about the organisation.
/// 4. **Obvious non-projects** leave the project list with a rule that keeps them out: an entry
///    named exactly like an app in the taxonomy or an activity, with no kind, domain or rule of
///    its own. Anything less plain is left for the curator.
/// 5. **Spellings of one project.** Two entries whose names are one once case, accents, spaces
///    and punctuation are ignored merge. Merge moves the filed stretches, and the source key stays
///    an alias, so old screenshots still resolve to the project. An entry whose name is only
///    another entry's alias is not merged: the alias comes off the other entry instead, so each
///    spelling names one project. Other look-alikes are left for the curator.
/// 2. **Groups**, last, for every project still without one. Without a Claude or ChatGPT plan,
///    `side` goes to Side projects and everything else to Work. With one, only an entry whose
///    `kind` says where it goes is placed (`side` to Side projects, `company` and `house` to
///    Work); the rest stay without a group, and every project still without one after the steps
///    is handed to the curator's next run (`CuratorRunner.groupingDueKey`), which puts each where
///    it belongs, or gathers some in a new group, under its own guardrails and write cap.
///
/// The steps run in the order 1, 3, 4, 5, 2, so grouping sees the list that is left. Each step
/// reads the catalog afresh and only does what is still undone, so a second run changes nothing,
/// and the curator's list is read from the catalog rather than from what a run placed, so a run
/// that stopped partway leaves the whole list to the next.
///
/// **Never breaks the app.** An item the editor refuses (a spelling taken, a pair kept apart,
/// time filed under a company entry) is left as it is and counted. Any other failure puts back
/// what the run started from, and only that: when nothing but the run wrote the catalog since it
/// began, all at once (`taxonomy.json`'s own bytes, the filed stretches a merge moved, the
/// grouping list, and no change-log lines), so What changed reads as if it never ran and the next
/// launch's retry meets the same catalog. When another writer got in between (the MCP server or
/// the CLI, which run in their own processes), the run's own lines are taken back one by one,
/// newest first, and deleted, so that writer's change and its line stay. Neither way goes
/// through undo, which would leave a never-merge pair for every merge and keep the retry from
/// making it. It logs counts and leaves the migration due. A catalog that fails validation is
/// left alone until it is fixed.
///
/// Names stay in the change log; the log lines here carry counts only.
public struct CatalogMigration: Sendable {
    /// The `app_state` key holding the instant the migration finished (ISO 8601).
    public static let doneKey = "catalog_migration_v4_done"

    public struct Outcome: Sendable, Equatable {
        /// False when it was already done, or the catalog failed validation.
        public var ran = false
        /// The lines written, in order.
        public var changes: [CatalogChange] = []
        /// Items the editor refused, left as they were.
        public var skipped = 0
        /// The projects handed to the curator's grouping pass.
        public var groupingDue: [String] = []
        /// A storage failure stopped the run; what it wrote was undone.
        public var failed = false

        public init() {}
    }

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

    private var editor: CatalogEditor { CatalogEditor(db: db, taxonomy: taxonomy, timeZone: timeZone, now: now) }

    /// Whether the migration still has to run.
    public func isDue() throws -> Bool { try AppStateStore(db).get(Self.doneKey) == nil }

    /// Runs the migration when it has not finished yet. Never throws: see the type's notes.
    @discardableResult
    public func runIfDue(planConnected: Bool) -> Outcome {
        runIfDue(planConnected: planConnected) {
            try AppStateStore(db).set(Self.doneKey, CatalogEditor.iso(now()))
        }
    }

    /// `finish` marks the run done; a test hands in one that fails, to reach the rollback.
    func runIfDue(planConnected: Bool, finish: () throws -> Void) -> Outcome {
        do {
            guard try isDue() else { return Outcome() }
        } catch {
            Log.storage.warn("catalog migration: could not read whether it is due")
            return Outcome()
        }
        let problems = taxonomy.current.validationProblems()
        guard problems.isEmpty else {
            Log.storage.warn("catalog migration waits: taxonomy.json has \(problems.count) validation problem(s)")
            return Outcome()
        }
        let snapshot: Snapshot
        do {
            snapshot = try takeSnapshot()
        } catch {
            Log.storage.warn("catalog migration: could not read what it starts from; it runs again next launch")
            Log.storage.debug("catalog migration snapshot failure: \(error)")
            return Outcome()
        }
        var outcome = Outcome()
        do {
            try run(planConnected: planConnected, into: &outcome)
            try finish()
            Log.storage.info(
                "catalog migration: \(outcome.changes.count) changes, \(outcome.skipped) items left as they were, "
                    + "\(outcome.groupingDue.count) projects for the curator's grouping pass"
            )
        } catch {
            let restored = rollBack(to: snapshot, own: outcome.changes.map(\.id))
            Log.storage.warn(
                "catalog migration failed after \(outcome.changes.count) changes and "
                    + (restored ? "put the catalog back as it was" : "could not put the catalog back")
                    + "; it runs again next launch"
            )
            Log.storage.debug("catalog migration failure: \(error)")
            outcome.failed = true
        }
        return outcome
    }

    /// Every step, whether due or not. Throws only on a storage failure, with what it wrote so far
    /// in `outcome.changes`.
    func run(planConnected: Bool, into outcome: inout Outcome) throws {
        outcome.ran = true
        let stamp = CatalogEditor.iso(now())

        // 1. The house entry.
        if let plan = Self.housePlan(taxonomy.current) {
            let applied = try apply(plan.operation, into: &outcome, counting: plan.fallback == nil)
            if !applied, let fallback = plan.fallback { try apply(fallback, into: &outcome) }
        }
        // 3. Company entries from meeting domains.
        // Planned one entry at a time against the catalog as it stands, so a second entry with
        // the name or a spelling of an organisation the first one made joins it.
        for key in Self.organisationPlans(taxonomy.current).keys {
            guard let operation = Self.organisationPlan(key, taxonomy.current) else { continue }
            try apply(operation, into: &outcome)
        }
        // 4. Obvious non-projects.
        for operation in Self.nonProjectPlans(taxonomy.current, stamp: stamp) { try apply(operation, into: &outcome) }
        // 5. Spellings of one project: an alias that is another entry's name comes off first, so
        // each spelling names one project, then the names that are one merge.
        for operation in Self.aliasPlans(taxonomy.current) { try apply(operation, into: &outcome) }
        for (source, target) in Self.mergePlans(taxonomy.current) {
            let projects = taxonomy.current.projectList
            guard let from = projects.first(where: { $0.key == source }),
                  let into = projects.first(where: { $0.key == target }),
                  Self.kindsAgree(from, into) else { continue }
            try apply(.merge(source: source, into: target), into: &outcome)
        }
        // 2. Groups by kind, then the curator's first grouping pass.
        for (key, group) in Self.groupPlans(taxonomy.current, planConnected: planConnected) {
            try apply(.setGroup(project: key, group: group), into: &outcome)
        }
        guard planConnected else { return }
        // Read from the catalog, not from what this run placed: a run that stopped partway, and
        // the relaunch's run after it, still hand the curator every project left without a group.
        let due = Self.groupingDue(taxonomy.current)
        guard !due.isEmpty else { return }
        let state = AppStateStore(db)
        let earlier: [String] = try state.getCodable(CuratorRunner.groupingDueKey) ?? []
        let next = earlier + due.filter { !earlier.contains($0) }
        if next != earlier { try state.setCodable(CuratorRunner.groupingDueKey, next) }
        outcome.groupingDue = due
    }

    /// One item through the editor. A refusal is counted and returns false; anything else throws.
    @discardableResult
    private func apply(_ operation: CatalogOperation, into outcome: inout Outcome, counting: Bool = true) throws -> Bool {
        do {
            let change = try editor.apply(operation, actor: .migration)
            if change.id != 0 { outcome.changes.append(change) }
            return true
        } catch let error as CatalogEditorError {
            if counting { outcome.skipped += 1 }
            // The reason names a project or an organisation: debug only.
            Log.storage.debug("catalog migration left an item as it was: \(error)")
            return false
        }
    }

    /// What a run starts from, for `rollBack`.
    struct Snapshot {
        /// `taxonomy.json` exactly as it was; nil when it could not be read.
        var file: Data?
        /// The newest change-log line before the run, 0 for none.
        var lastChange: Int64
        /// Every filed stretch: a merge only moves `project_key`, which is what goes back.
        var assignments: [ProjectAssignment]
        /// The curator's grouping list as stored.
        var groupingDue: String?
    }

    private func takeSnapshot() throws -> Snapshot {
        let lastChange = try db.writer.read { db -> Int64 in
            guard try db.tableExists("catalog_changes") else { return 0 }
            return try Int64.fetchOne(db, sql: "SELECT MAX(id) FROM catalog_changes") ?? 0
        }
        return Snapshot(
            file: try? Data(contentsOf: taxonomy.fileURL), lastChange: lastChange,
            assignments: try ProjectAssignmentStore(db).all(),
            groupingDue: try AppStateStore(db).get(CuratorRunner.groupingDueKey)
        )
    }

    /// Puts back what the run started from, and only that. When the catalog holds no write but the
    /// run's own since it began (no change line by another actor, and `taxonomy.json` saved once
    /// per line of the run), all at once: the stretches' projects, the run's lines deleted, and
    /// the file's bytes last, so a file that cannot be written leaves the run's lines in place,
    /// each one still undoable. Otherwise its own lines are taken back newest first
    /// (`CatalogEditor.revert`), and a line that cannot be (a later write touched the same item)
    /// stays, undoable from What changed. Then the grouping list as it was. Returns whether it all
    /// went back.
    private func rollBack(to snapshot: Snapshot, own: [Int64]) -> Bool {
        let restored: Bool
        do {
            restored = try restore(snapshot, own: own) ? true : revert(own)
        } catch {
            Log.storage.debug("catalog migration rollback failure: \(error)")
            return false
        }
        let state = AppStateStore(db)
        if let due = snapshot.groupingDue {
            try? state.set(CuratorRunner.groupingDueKey, due)
        } else {
            try? state.delete(CuratorRunner.groupingDueKey)
        }
        return restored
    }

    /// Whether nothing but this run has written the catalog since `snapshot`: no line by another
    /// actor, and the file's save counter moved once per line of the run, so no writer that
    /// leaves no line (a hand edit) got in between either. Read inside the restoring write, so an
    /// editor (which saves the file under the same lock) cannot slip in before the old bytes go back.
    private func onlyThisRun(since snapshot: Snapshot, own: [Int64], in db: GRDB.Database) throws -> Bool {
        guard let file = snapshot.file, let then = try? Taxonomy.decode(file) else { return false }
        if try db.tableExists("catalog_changes") {
            let foreign = try Int.fetchOne(
                db, sql: "SELECT COUNT(*) FROM catalog_changes WHERE id > ? AND actor != ?",
                arguments: [snapshot.lastChange, CatalogActor.migration.rawValue]
            ) ?? 0
            guard foreign == 0 else { return false }
        }
        guard let data = try? Data(contentsOf: taxonomy.fileURL), let now = try? Taxonomy.decode(data) else {
            return false
        }
        return now.version == then.version + own.count
    }

    /// The snapshot back in one write, when `onlyThisRun` holds inside it; false, having written
    /// nothing, when it does not.
    private func restore(_ snapshot: Snapshot, own: [Int64]) throws -> Bool {
        guard let file = snapshot.file else { return false }
        return try db.writer.write { db -> Bool in
            guard try onlyThisRun(since: snapshot, own: own, in: db) else { return false }
            for row in snapshot.assignments {
                try db.execute(
                    sql: "UPDATE project_assignments SET project_key = ? WHERE id = ? AND project_key != ?",
                    arguments: [row.projectKey, row.id, row.projectKey]
                )
            }
            if try db.tableExists("catalog_changes") {
                for id in own {
                    try db.execute(
                        sql: "DELETE FROM catalog_changes WHERE id = ? AND actor = ?",
                        arguments: [id, CatalogActor.migration.rawValue]
                    )
                }
            }
            try taxonomy.restore(file)
            return true
        }
    }

    /// The run's own lines taken back, newest first; another writer's change and line stay.
    private func revert(_ own: [Int64]) -> Bool {
        var all = true
        for id in own.reversed() {
            do {
                try editor.revert(id)
            } catch {
                all = false
                Log.storage.debug("catalog migration could not take back change \(id): \(error)")
            }
        }
        Log.storage.warn("catalog migration: another writer changed the catalog during the run; took back its own lines one by one")
        return all
    }

    // MARK: Plans

    /// Step 1: the house entry in Work, and Work under the house's name, as one line. `fallback`
    /// places it without the rename, for when another group already has that name.
    static func housePlan(_ taxonomy: Taxonomy) -> (operation: CatalogOperation, fallback: CatalogOperation?)? {
        guard let house = taxonomy.projectList.first(where: { $0.kind == .house }) else { return nil }
        let workKey = ProjectGroup.workKey
        var operations: [CatalogOperation] = []
        if house.group == nil { operations.append(.setGroup(project: house.key, group: workKey)) }
        let presetName = ProjectGroup.presets.first { $0.key == workKey }?.name
        if (house.group ?? workKey) == workKey, let work = taxonomy.group(key: workKey), work.name == presetName,
           ProjectEntry.fold(work.name) != ProjectEntry.fold(house.name) {
            operations.append(.rename(.group(workKey), to: house.name))
        }
        guard !operations.isEmpty else { return nil }
        let operation = CatalogOperation.batch(
            operations, action: .setGroup,
            summary: "Made \(house.name) your Work group, so time at \(house.name) shows as "
                + ProjectSpans.groupName(house.name)
        )
        let fallback = operations.count > 1 ? operations.first : nil
        return (operation, fallback)
    }

    /// Step 3: each `company:<domain>` entry becomes an organisation (or joins the one that has its
    /// name or a spelling of it) and leaves the project list, as one line. An entry with repo or
    /// URL rules of its own is a project somebody shaped, and is left. These are the entries'
    /// keys with each one's plan against `taxonomy` alone; `run` plans each again, against the
    /// catalog as it stands, just before it applies it.
    static func organisationPlans(_ taxonomy: Taxonomy) -> (keys: [String], operations: [CatalogOperation]) {
        let planned = taxonomy.projectList.compactMap { entry in
            organisationPlan(entry.key, taxonomy).map { (entry.key, $0) }
        }
        return (planned.map(\.0), planned.map(\.1))
    }

    /// Step 3 for the entry `key`, against `taxonomy`: only a `company:<domain>` entry with no repo
    /// or URL rules of its own.
    static func organisationPlan(_ key: String, _ taxonomy: Taxonomy) -> CatalogOperation? {
        guard let entry = taxonomy.projectList.first(where: { $0.key == key }), entry.kind == .company,
              MeetingAttribution.companyDomain(ofKey: entry.key) != nil, !hasOwnRules(entry)
        else { return nil }
        return organisationPlan(for: entry, in: taxonomy, stamp: "")
    }

    /// Any project `entry` as an organisation, as one line (#52; the MCP's `make_organisation`
    /// too): a new organisation with the project's name, its spellings (less any that reads as a
    /// sentence) and its domains (a `company:<domain>` key's included), or, when an organisation
    /// already has its name or one of those spellings, those folded into that one. The project
    /// leaves the list, and every positive catalog rule that sent screenshots to it sends them to
    /// the organisation instead. `CatalogEditor` refuses the line while time is filed under the
    /// project. `stamp` dates the rules it rewrites; the actor the editor applies it as is the
    /// organisation's `createdBy`.
    ///
    /// `agent` is who asked, when it is not the migration (the MCP's `make_organisation`): then a
    /// new organisation keeps the project's group, so its general time stays where the project's
    /// time was (`CatalogEntity.group`), and a negative keyword rule on the project's name keeps
    /// the curator from learning it back as a project, the way `nonProjectPlan` does; you adding
    /// it yourself lifts that rule (`CatalogDraft.createProject`).
    static func organisationPlan(
        for entry: ProjectEntry, in taxonomy: Taxonomy, stamp: String, agent: CatalogActor? = nil
    ) -> CatalogOperation {
        let ownDomain = MeetingAttribution.companyDomain(ofKey: entry.key).map { [$0] } ?? []
        let domains = uniqued((ownDomain + (entry.domains ?? [])).map(MeetingAttribution.normalized))
        let spellings = (entry.aliases ?? []).filter {
            ProjectEntry.fold($0) != ProjectEntry.fold(entry.name) && $0 != entry.key && !isSentence($0)
        }
        let entityKey = CatalogEntity.key(kind: .organisation, name: entry.name)
        let existing = taxonomy.entityList.first { entity in
            entity.kind == .organisation
                && (entity.key == entityKey || entity.matches(entry.name) || spellings.contains(where: entity.matches))
        }
        var operations: [CatalogOperation]
        let summary: String
        let organisationKey: String
        if let existing {
            let mergedDomains = uniqued((existing.domains ?? []) + domains)
            let mergedSpellings = uniqued((existing.spellings ?? []) + spellings + [entry.name])
                .filter { ProjectEntry.fold($0) != ProjectEntry.fold(existing.name) }
            let patch = CatalogEntityPatch(
                spellings: mergedSpellings == (existing.spellings ?? []) ? nil : mergedSpellings,
                domains: mergedDomains == (existing.domains ?? []) ? nil : mergedDomains
            )
            operations = patch == CatalogEntityPatch() ? [] : [.updateEntity(key: existing.key, patch)]
            organisationKey = existing.key
            summary = "Moved \(entry.name) from your projects to the organisation \(existing.name)"
                + (agent == nil ? "" : ", so time about it counts as general time in \(generalGroup(of: existing, in: taxonomy))")
        } else {
            // The migration's company entries count as Work, as they always did.
            let group = agent == nil ? nil : entry.group.flatMap { key in taxonomy.group(key: key) }
            let entity = CatalogEntity(
                key: entityKey, kind: .organisation, name: entry.name, spellings: spellings.isEmpty ? nil : spellings,
                domains: domains.isEmpty ? nil : domains, group: group.map(\.key)
            )
            operations = [.createEntity(entity)]
            organisationKey = entityKey
            let counts = domains.isEmpty ? "time about it counts" : "meetings with it count"
            let groupName = agent == nil ? nil : (group ?? taxonomy.group(key: ProjectGroup.workKey))?.name
            summary = "Made \(entry.name) an organisation rather than a project, so \(counts) as "
                + (groupName.map { "general time in \($0)" } ?? "your Work group's general time")
        }
        // A rule that sent screenshots to the project sends them to the organisation; one the
        // organisation already has is only dropped.
        let target = CatalogRef.entity(organisationKey)
        for rule in taxonomy.catalogRuleList where rule.target == .project(entry.key) && !rule.isNegative {
            operations.append(.dropRule(id: rule.id))
            var moved = rule
            moved.target = target
            moved.id = CatalogRule.id(kind: moved.kind, match: moved.match, target: target, negative: false)
            if !stamp.isEmpty { moved.createdAt = stamp }
            let taken = taxonomy.catalogRuleList.contains { $0.id == moved.id }
                || operations.contains { if case let .addRule(other) = $0 { other.id == moved.id } else { false } }
            if !taken { operations.append(.addRule(moved)) }
        }
        operations.append(.removeProject(key: entry.key))
        if let agent {
            let rule = CatalogRule(
                kind: .keyword, match: ProjectEntry.fold(entry.name), target: .project(entry.key), negative: true,
                createdBy: agent, createdAt: stamp
            )
            if !taxonomy.catalogRuleList.contains(where: { $0.id == rule.id }) { operations.append(.addRule(rule)) }
        }
        return .batch(operations, action: existing == nil ? .create : .entityUpdate, summary: summary)
    }

    /// The name of the group an organisation's general time counts in: its own, else Work's.
    private static func generalGroup(of entity: CatalogEntity, in taxonomy: Taxonomy) -> String {
        (entity.group.flatMap { taxonomy.group(key: $0) } ?? taxonomy.group(key: ProjectGroup.workKey))?.name ?? "Work"
    }

    /// Step 4: an entry named exactly like an app the taxonomy knows, or like an activity, with no
    /// kind, domain or rule of its own and not made by you, leaves the project list with a rule
    /// that keeps it from coming back, as one line. Daytrace itself is not on the list: for the
    /// person building it, it is a project.
    static func nonProjectPlans(_ taxonomy: Taxonomy, stamp: String) -> [CatalogOperation] {
        let ownApp = "worklens"
        var apps: Set<String> = []
        for app in taxonomy.apps where app.key != ownApp {
            apps.insert(compact(app.name))
            apps.insert(compact(app.key))
            for web in app.webApps ?? [] {
                apps.insert(compact(web.name))
                apps.insert(compact(web.key))
            }
        }
        var activities: Set<String> = []
        for activity in ActivityVocabulary.all {
            activities.insert(compact(activity.name))
            activities.insert(compact(activity.key))
        }
        return taxonomy.projectList.compactMap { entry -> CatalogOperation? in
            let name = compact(entry.name)
            guard name.count >= 3, entry.kind == nil, (entry.domains ?? []).isEmpty, !hasOwnRules(entry),
                  entry.createdBy != .user, !taxonomy.catalogRuleList.contains(where: {
                      !$0.isNegative && $0.target == .project(entry.key)
                  })
            else { return nil }
            let isActivity = activities.contains(name)
            guard isActivity || apps.contains(name) else { return nil }
            return nonProjectPlan(for: entry, in: taxonomy, reason: isActivity ? .activity : .app, actor: .migration, stamp: stamp)
        }
    }

    /// Why a project is not one (#52): it names an app, or something you do.
    public enum NonProject: String, Sendable, CaseIterable {
        case app
        case activity
    }

    /// Any project `entry` out of the list as one line (#52; the MCP's `not_a_project` too): the
    /// project goes, with every positive catalog rule that sent screenshots to it, and a negative
    /// keyword rule on its name keeps it from being learned again. `CatalogEditor` refuses the
    /// line while time is filed under it.
    static func nonProjectPlan(
        for entry: ProjectEntry, in taxonomy: Taxonomy, reason: NonProject, actor: CatalogActor, stamp: String
    ) -> CatalogOperation {
        var operations: [CatalogOperation] = taxonomy.catalogRuleList
            .filter { !$0.isNegative && $0.target == .project(entry.key) }
            .map { .dropRule(id: $0.id) }
        operations.append(.removeProject(key: entry.key))
        let rule = CatalogRule(
            kind: .keyword, match: ProjectEntry.fold(entry.name), target: .project(entry.key), negative: true,
            createdBy: actor, createdAt: stamp
        )
        if !taxonomy.catalogRuleList.contains(where: { $0.id == rule.id }) { operations.append(.addRule(rule)) }
        let summary = switch reason {
        case .activity: "Took \(entry.name) out of your projects: it is something you do, so its time shows as an activity"
        case .app: "Took \(entry.name) out of your projects: it is an app, so its time shows as what you did in it"
        }
        return .batch(operations, action: .remove, summary: summary)
    }

    /// Step 5, second half: (source, target) merges, the target first in each set: the house, then
    /// an entry with a kind, then one with a group, then the one with more spellings, then the
    /// earlier in the list. Pairs kept apart and pairs of two different kinds are never joined.
    static func mergePlans(_ taxonomy: Taxonomy) -> [(source: String, target: String)] {
        let projects = taxonomy.projectList
        let neverMerge = taxonomy.neverMergeList
        var parent = Array(projects.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index { index = parent[index] }
            return index
        }
        for (i, first) in projects.enumerated() {
            for j in projects.indices where j > i {
                let second = projects[j]
                guard kindsAgree(first, second), !neverMerge.contains(where: { $0.covers(first.key, second.key) }),
                      sameProject(first, second) else { continue }
                let (a, b) = (root(i), root(j))
                if a != b { parent[max(a, b)] = min(a, b) }
            }
        }
        var sets: [Int: [Int]] = [:]
        for index in projects.indices { sets[root(index), default: []].append(index) }
        var plans: [(source: String, target: String)] = []
        for members in sets.values.sorted(by: { $0[0] < $1[0] }) where members.count > 1 {
            let target = members.min { rank(projects[$0], $0).lexicographicallyPrecedes(rank(projects[$1], $1)) }!
            for member in members where member != target {
                plans.append((projects[member].key, projects[target].key))
            }
        }
        return plans
    }

    /// Step 5, first half: for an entry whose name is, once compacted, one of another entry's
    /// aliases, that alias comes off the other entry, as one line. The two are not merged: a
    /// broad alias is not evidence they are one project.
    static func aliasPlans(_ taxonomy: Taxonomy) -> [CatalogOperation] {
        let projects = taxonomy.projectList
        var plans: [CatalogOperation] = []
        for owner in projects {
            let name = compact(owner.name)
            guard name.count >= 3 else { continue }
            for other in projects where other.key != owner.key && compact(other.name) != name {
                let taken = (other.aliases ?? []).filter { compact($0) == name }
                guard let first = taken.first else { continue }
                plans.append(.batch(
                    [.updateProject(key: other.key, ProjectPatch(removeAliases: taken))], action: .update,
                    summary: "\u{201C}\(first)\u{201D} now names only \(owner.name)"
                ))
            }
        }
        return plans
    }

    /// Step 2: every project with no group. Without a plan, Side projects for `side` and Work for
    /// anything else. With one, only the kinds that say where they go; the rest are the curator's.
    static func groupPlans(_ taxonomy: Taxonomy, planConnected: Bool) -> [(key: String, group: String)] {
        taxonomy.projectList.filter { $0.group == nil }.compactMap { entry in
            switch entry.kind {
            case .side: (entry.key, ProjectGroup.sideKey)
            case .company, .house: (entry.key, ProjectGroup.workKey)
            case nil: planConnected ? nil : (entry.key, ProjectGroup.workKey)
            }
        }
    }

    /// The curator's first grouping list: every project still without a group, the house aside.
    static func groupingDue(_ taxonomy: Taxonomy) -> [String] {
        taxonomy.projectList.filter { $0.group == nil && $0.kind != .house }.map(\.key)
    }

    // MARK: Helpers

    /// Folded, with everything but letters and digits taken out: "daytrace-video", "Daytrace
    /// video" and "daytrace_video" are one name.
    static func compact(_ name: String) -> String { CuratorWorkList.compact(name) }

    /// Two entries name one project: their names are one once compacted. An alias is not enough
    /// (`aliasPlans` takes it off instead). Names shorter than 3 letters never match.
    static func sameProject(_ first: ProjectEntry, _ second: ProjectEntry) -> Bool {
        let a = compact(first.name), b = compact(second.name)
        return a.count >= 3 && a == b
    }

    /// Two kinds that may be one project: the same, or at least one not set.
    static func kindsAgree(_ first: ProjectEntry, _ second: ProjectEntry) -> Bool {
        guard let a = first.kind, let b = second.kind else { return true }
        return a == b
    }

    /// Lower sorts first as the merge target.
    private static func rank(_ entry: ProjectEntry, _ index: Int) -> [Int] {
        [
            entry.kind == .house ? 0 : 1, entry.kind == nil ? 1 : 0, entry.group == nil ? 1 : 0,
            -entry.spellings.count, index,
        ]
    }

    /// A spelling that reads as a sentence (more than 6 words, or 4 or more ending in a full stop):
    /// a describer's line that got kept as an alias, not a name an organisation goes by. A short
    /// name with a stop ("Acme Inc.", "Foo Co. Ltd.") is a name.
    static func isSentence(_ spelling: String) -> Bool {
        let trimmed = spelling.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(whereSeparator: \.isWhitespace).count
        if trimmed.hasSuffix("."), words >= 4 { return true }
        return words > 6
    }

    private static func hasOwnRules(_ entry: ProjectEntry) -> Bool {
        !ProjectRuleKind.repo.values(on: entry).isEmpty || !ProjectRuleKind.urlPrefix.values(on: entry).isEmpty
    }

    private static func uniqued(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { !$0.isEmpty && seen.insert(ProjectEntry.fold($0)).inserted }
    }
}
