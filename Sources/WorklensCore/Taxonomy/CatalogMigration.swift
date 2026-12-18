import Foundation

/// The one-time move of an older catalog onto the model of #50 (#52), run once on the first launch
/// of a build that has it. Every step is a `CatalogEditor` write by `.migration`, one change-log
/// line per item, so each can be undone on its own from What changed:
///
/// 1. **The house entry** becomes the Work group's general bucket: it is put in Work, and Work
///    takes its name, so its time reads "<Firm> · general" (`ProjectSpanService.houseGroups`). It
///    keeps its domains and still leaves your own domains out of every meeting.
/// 3. **Company entries a meeting domain created** (`company:<domain>`) become organisations
///    (`org:<folded name>`, the domains, the aliases as spellings) and leave the project list. A
///    meeting with one of those domains is then the Work group's general time, also about the
///    organisation.
/// 4. **Obvious non-projects** leave the project list with a rule that keeps them out: an entry
///    named exactly like an app in the taxonomy or an activity, with no kind, domain or rule of
///    its own. Anything less plain is left for the curator.
/// 5. **Spellings of one project merge**: names equal once case, accents, spaces and punctuation
///    are ignored, or one entry's name is another's alias. Merge moves the filed stretches, and
///    the source key stays an alias, so old screenshots still resolve to the project.
/// 2. **Groups**, last, for every project still without one: `side` goes to Side projects and
///    everything else to Work. With a Claude or ChatGPT plan connected, the projects placed this
///    way are also handed to the curator's next run (`CuratorRunner.groupingDueKey`), which may
///    move them or gather them in a new group under its own guardrails and write cap.
///
/// The steps run in the order 1, 3, 4, 5, 2, so grouping sees the list that is left. Each step
/// reads the catalog afresh and only does what is still undone, so a second run changes nothing.
///
/// **Never breaks the app.** An item the editor refuses (a spelling taken, a pair kept apart,
/// time filed under a company entry) is left as it is and counted. Any other failure puts back
/// what the run started from, all at once: `taxonomy.json`'s own bytes, the filed stretches a
/// merge moved, the grouping list, and no change-log lines, so What changed reads as if it never
/// ran and the next launch's retry meets the same catalog. It does not go through undo, which
/// would leave a never-merge pair for every merge and keep the retry from making it. It logs
/// counts and leaves the migration due. A catalog that fails validation is left alone until it is
/// fixed.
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
            let restored = rollBack(to: snapshot)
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
        // 5. Spellings of one project.
        for (source, target) in Self.mergePlans(taxonomy.current) {
            let projects = taxonomy.current.projectList
            guard let from = projects.first(where: { $0.key == source }),
                  let into = projects.first(where: { $0.key == target }),
                  Self.kindsAgree(from, into) else { continue }
            try apply(.merge(source: source, into: target), into: &outcome)
        }
        // 2. Groups by kind, then the curator's first grouping pass.
        var placed: [String] = []
        for (key, group) in Self.groupPlans(taxonomy.current) {
            if try apply(.setGroup(project: key, group: group), into: &outcome) { placed.append(key) }
        }
        guard planConnected else { return }
        let houses = Set(taxonomy.current.projectList.filter { $0.kind == .house }.map(\.key))
        let due = placed.filter { !houses.contains($0) }
        guard !due.isEmpty else { return }
        let state = AppStateStore(db)
        let earlier: [String] = try state.getCodable(CuratorRunner.groupingDueKey) ?? []
        try state.setCodable(CuratorRunner.groupingDueKey, earlier + due.filter { !earlier.contains($0) })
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

    /// Puts back what the run started from, in one write: the stretches' projects, no lines after
    /// `lastChange`, and the file's bytes last, so a file that cannot be written leaves the run's
    /// lines in place, each one still undoable. Returns whether it all went back.
    private func rollBack(to snapshot: Snapshot) -> Bool {
        guard let file = snapshot.file else { return false }
        do {
            try db.writer.write { db in
                for row in snapshot.assignments {
                    try db.execute(
                        sql: "UPDATE project_assignments SET project_key = ? WHERE id = ? AND project_key != ?",
                        arguments: [row.projectKey, row.id, row.projectKey]
                    )
                }
                if try db.tableExists("catalog_changes") {
                    try db.execute(sql: "DELETE FROM catalog_changes WHERE id > ?", arguments: [snapshot.lastChange])
                }
                try taxonomy.restore(file)
            }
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
        return true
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

    /// Step 3 for the entry `key`, against `taxonomy`.
    static func organisationPlan(_ key: String, _ taxonomy: Taxonomy) -> CatalogOperation? {
        guard let entry = taxonomy.projectList.first(where: { $0.key == key }), entry.kind == .company,
              let domain = MeetingAttribution.companyDomain(ofKey: entry.key), !hasOwnRules(entry)
        else { return nil }
        let domains = uniqued(([domain] + (entry.domains ?? [])).map(MeetingAttribution.normalized))
        let spellings = (entry.aliases ?? []).filter {
            ProjectEntry.fold($0) != ProjectEntry.fold(entry.name) && $0 != entry.key
        }
        let remove = CatalogOperation.removeProject(key: entry.key)
        let entityKey = CatalogEntity.key(kind: .organisation, name: entry.name)
        if let existing = taxonomy.entityList.first(where: { entity in
            entity.kind == .organisation
                && (entity.key == entityKey || entity.matches(entry.name) || spellings.contains(where: entity.matches))
        }) {
            let mergedDomains = uniqued((existing.domains ?? []) + domains)
            let mergedSpellings = uniqued((existing.spellings ?? []) + spellings + [entry.name])
                .filter { ProjectEntry.fold($0) != ProjectEntry.fold(existing.name) }
            let patch = CatalogEntityPatch(
                spellings: mergedSpellings == (existing.spellings ?? []) ? nil : mergedSpellings,
                domains: mergedDomains == (existing.domains ?? []) ? nil : mergedDomains
            )
            return .batch(
                [.updateEntity(key: existing.key, patch), remove], action: .entityUpdate,
                summary: "Moved \(entry.name) from your projects to the organisation \(existing.name)"
            )
        }
        let entity = CatalogEntity(
            key: entityKey, kind: .organisation, name: entry.name, spellings: spellings.isEmpty ? nil : spellings,
            domains: domains, createdBy: .migration
        )
        return .batch(
            [.createEntity(entity), remove], action: .create,
            summary: "Made \(entry.name) an organisation rather than a project, so meetings with it count as "
                + "your Work group's general time"
        )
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
            var operations: [CatalogOperation] = [.removeProject(key: entry.key)]
            let rule = CatalogRule(
                kind: .keyword, match: ProjectEntry.fold(entry.name), target: .project(entry.key), negative: true,
                createdBy: .migration, createdAt: stamp
            )
            if !taxonomy.catalogRuleList.contains(where: { $0.id == rule.id }) { operations.append(.addRule(rule)) }
            let summary = isActivity
                ? "Took \(entry.name) out of your projects: it is something you do, so its time shows as an activity"
                : "Took \(entry.name) out of your projects: it is an app, so its time shows as what you did in it"
            return .batch(operations, action: .remove, summary: summary)
        }
    }

    /// Step 5: (source, target) merges, the target first in each set of spellings: the house, then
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

    /// Step 2: every project with no group: Side projects for `side`, Work for anything else.
    static func groupPlans(_ taxonomy: Taxonomy) -> [(key: String, group: String)] {
        taxonomy.projectList.filter { $0.group == nil }.map { entry in
            (entry.key, entry.kind == .side ? ProjectGroup.sideKey : ProjectGroup.workKey)
        }
    }

    // MARK: Helpers

    /// Folded, with everything but letters and digits taken out: "daytrace-video", "Daytrace
    /// video" and "daytrace_video" are one name.
    static func compact(_ name: String) -> String { CuratorWorkList.compact(name) }

    /// Two entries name one project: their names are one once compacted, or one's name is among
    /// the other's spellings. Names shorter than 3 letters never match.
    static func sameProject(_ first: ProjectEntry, _ second: ProjectEntry) -> Bool {
        let a = compact(first.name), b = compact(second.name)
        guard a.count >= 3, b.count >= 3 else { return false }
        if a == b { return true }
        return second.spellings.map(compact).contains(a) || first.spellings.map(compact).contains(b)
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

    private static func hasOwnRules(_ entry: ProjectEntry) -> Bool {
        !ProjectRuleKind.repo.values(on: entry).isEmpty || !ProjectRuleKind.urlPrefix.values(on: entry).isEmpty
    }

    private static func uniqued(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { !$0.isEmpty && seen.insert(ProjectEntry.fold($0)).inserted }
    }
}
