import Foundation
import Testing
@testable import WorklensCore

/// #52: the one-time move of a v3 catalog onto groups, organisations and merged spellings.
@Suite("Catalog migration (#52)")
struct CatalogMigrationTests {
    private static let now = Date(timeIntervalSince1970: 1_790_000_000)

    private struct Fixture {
        let dir: URL
        let store: TaxonomyStore
        let db: Database
        let migration: CatalogMigration
        let editor: CatalogEditor

        var taxonomy: Taxonomy { store.current }
        func project(_ key: String) -> ProjectEntry? { taxonomy.project(key: key) }
        func cleanUp() { try? FileManager.default.removeItem(at: dir) }
    }

    private func at(_ minute: Double) -> Date { Date(timeIntervalSince1970: 1_789_990_000 + minute * 60) }

    /// A v3 file as an older build wrote it: no schema version, no groups, entities or rules.
    /// Duplicate spellings (by punctuation, and an alias that is another entry's name), two company
    /// entries a meeting domain
    /// created, a memo-made company that is a real deal, a house entry, an app-named and an
    /// activity-named entry, and Daytrace, which is an app and a project.
    private static let v3Projects = [
        ProjectEntry(key: "acme capital", name: "Acme Capital", kind: .house, domains: ["acmecap.example"]),
        ProjectEntry(key: "daytrace", name: "Daytrace", aliases: ["worklens"], kind: .side),
        ProjectEntry(key: "daytrace video", name: "Daytrace video", kind: .side),
        ProjectEntry(key: "daytrace-video", name: "daytrace-video"),
        ProjectEntry(key: "northwind deal", name: "Northwind deal", aliases: ["NW deal"], kind: .company),
        ProjectEntry(key: "nw_deal", name: "nw_deal"),
        ProjectEntry(key: "company:globex.example", name: "Globex", aliases: ["Globex Corp"], kind: .company),
        ProjectEntry(key: "company:initech.example", name: "Initech", kind: .company),
        ProjectEntry(key: "riverbend", name: "Riverbend", aliases: ["riverbend-capital"], kind: .company),
        ProjectEntry(key: "slack", name: "Slack"),
        ProjectEntry(key: "email", name: "Email"),
        ProjectEntry(key: "garden planner", name: "Garden planner", kind: .side),
    ]

    private func fixture(projects: [ProjectEntry] = Self.v3Projects) throws -> Fixture {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("worklens-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Written by hand, so the file really is v3: `TaxonomyStore.save` would stamp v4.
        var seed = try Taxonomy.decode(Data(TaxonomySeed.json.utf8))
        seed.projects = projects
        try Taxonomy.encoder().encode(seed).write(to: dir.appendingPathComponent(TaxonomyStore.fileName))
        let store = try TaxonomyStore(dataDir: dir)
        #expect(store.current.schemaVersion == nil)
        #expect(store.current.groups == nil)
        let db = try Database.inMemory()
        try ProjectAssignmentStore(db).insert(from: at(0), to: at(30), projectKey: "daytrace-video", createdAt: at(100))
        let utc = TimeZone(identifier: "UTC")!
        return Fixture(
            dir: dir, store: store, db: db,
            migration: CatalogMigration(db: db, taxonomy: store, timeZone: utc, now: { Self.now }),
            editor: CatalogEditor(db: db, taxonomy: store, timeZone: utc, now: { Self.now })
        )
    }

    /// The catalog as undo promises to give it back: no save counter, schema stamp or computed
    /// fields; nil and empty lists alike; the preset groups when the file had none; projects by
    /// key, since an undone removal puts the entry back at the end of the list.
    private func comparable(_ taxonomy: Taxonomy) -> Taxonomy {
        var value = taxonomy
        value.version = 0
        value.schemaVersion = nil
        value.projects = taxonomy.projectList.map(CatalogDraft.withoutComputed).sorted { $0.key < $1.key }
        value.groups = taxonomy.groupList
        value.entities = taxonomy.entityList.map(CatalogDraft.withoutComputed)
        value.catalogRules = taxonomy.catalogRuleList.map(CatalogDraft.withoutComputed)
        value.neverMerge = taxonomy.neverMergeList
        value.forgottenEntities = taxonomy.forgottenEntities ?? []
        return value
    }

    @Test("a v3 catalog comes out grouped, with organisations, merged spellings and no app-named projects")
    func expectedCatalog() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let outcome = f.migration.runIfDue(planConnected: false)
        #expect(outcome.ran && !outcome.failed)
        #expect(outcome.skipped == 0)
        let taxonomy = f.taxonomy

        // 1. The house is the Work group's general bucket, and Work carries the firm's name.
        #expect(f.project("acme capital")?.group == ProjectGroup.workKey)
        #expect(f.project("acme capital")?.domains == ["acmecap.example"])
        #expect(taxonomy.group(key: ProjectGroup.workKey)?.name == "Acme Capital")

        // 3. Meeting-domain companies are organisations; the memo-made deal stays a project.
        #expect(f.project("company:globex.example") == nil)
        #expect(f.project("company:initech.example") == nil)
        let globex = try #require(taxonomy.entity(key: "org:globex"))
        #expect(globex.kind == .organisation)
        #expect(globex.domains == ["globex.example"])
        #expect(globex.spellings == ["Globex Corp"])
        #expect(globex.createdBy == .migration)
        #expect(taxonomy.entity(key: "org:initech")?.domains == ["initech.example"])
        #expect(f.project("riverbend")?.kind == .company)

        // 4. App- and activity-named entries leave, with a rule that keeps them out; Daytrace stays.
        #expect(f.project("slack") == nil)
        #expect(f.project("email") == nil)
        #expect(f.project("daytrace") != nil)
        let never = taxonomy.catalogRuleList.filter(\.isNegative).map(\.id).sorted()
        #expect(never == ["not:keyword:email->project:email", "not:keyword:slack->project:slack"])

        // 5. Names that are one merge into the entry with a kind; the stretch moves with its
        // project. A name that is only another entry's alias is not merged: the alias comes off.
        #expect(f.project("daytrace-video") == nil)
        #expect(f.project("daytrace video")?.aliases == ["daytrace-video"])
        #expect(f.project("nw_deal") != nil)
        #expect(f.project("northwind deal")?.aliases == nil)
        #expect(!taxonomy.projectList.contains { $0.key != "nw_deal" && $0.matches("NW deal") })
        #expect(try ProjectAssignmentStore(f.db).all().map(\.projectKey) == ["daytrace video"])
        #expect(ProjectEntry.lookup(key: "daytrace-video", in: taxonomy.projectList)?.key == "daytrace video")

        // 2. Groups by kind, with no plan: side to Side projects, everything else to Work.
        let groups = Dictionary(uniqueKeysWithValues: taxonomy.projectList.map { ($0.key, $0.group) })
        #expect(groups == [
            "acme capital": ProjectGroup.workKey, "daytrace": ProjectGroup.sideKey,
            "daytrace video": ProjectGroup.sideKey, "northwind deal": ProjectGroup.workKey,
            "nw_deal": ProjectGroup.workKey, "riverbend": ProjectGroup.workKey, "garden planner": ProjectGroup.sideKey,
        ])
        #expect(taxonomy.validationProblems().isEmpty)
        #expect(taxonomy.schemaVersion == Taxonomy.currentSchemaVersion)
        #expect(try !f.migration.isDue())
        #expect(outcome.groupingDue.isEmpty)
        #expect(try AppStateStore(f.db).get(CuratorRunner.groupingDueKey) == nil)
    }

    @Test("every item is one change line by the migration, in the order of the steps")
    func oneLinePerStep() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let outcome = f.migration.runIfDue(planConnected: false)
        #expect(outcome.changes.map(\.action) == [
            .setGroup, // the house
            .create, .create, // two organisations
            .remove, .remove, // Slack and Email
            .update, // an alias that is another entry's name
            .merge, // one set of names
            .setGroup, .setGroup, .setGroup, .setGroup, .setGroup, .setGroup, // six projects grouped by kind
        ])
        #expect(outcome.changes[5].summary == "\u{201C}NW deal\u{201D} now names only nw_deal")
        #expect(outcome.changes.allSatisfy { $0.actor == .migration && $0.id > 0 })
        let log = try f.editor.changes()
        #expect(log.count == outcome.changes.count)
        #expect(log.map(\.id) == outcome.changes.map(\.id).reversed())
        // The copy rules: no dashes, no scores.
        for change in outcome.changes {
            #expect(!change.summary.contains("\u{2014}") && !change.summary.contains("\u{2013}"))
        }
    }

    @Test("undoing a step's line gives that item back, and undoing them all gives the v3 catalog back")
    func undoRestores() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let original = comparable(f.taxonomy)
        let outcome = f.migration.runIfDue(planConnected: false)
        let lines = outcome.changes

        // A company: the entry is back and the organisation gone.
        let globexLine = try #require(lines.first { $0.summary.contains("Globex") })
        try f.editor.undo(globexLine.id, actor: .user)
        #expect(f.project("company:globex.example")?.aliases == ["Globex Corp"])
        #expect(f.taxonomy.entity(key: "org:globex") == nil)

        // A merge: the spelling is its own entry again, with its stretch, and kept apart from now on.
        let mergeLine = try #require(lines.first { $0.summary.contains("daytrace-video") })
        // The target was grouped after the merge, so that line goes first, newest first.
        let groupLine = try #require(lines.first { $0.action == .setGroup && $0.summary.contains("Daytrace video") })
        try f.editor.undo(groupLine.id, actor: .user)
        try f.editor.undo(mergeLine.id, actor: .user)
        #expect(f.project("daytrace-video") != nil)
        #expect(try ProjectAssignmentStore(f.db).all().map(\.projectKey) == ["daytrace-video"])
        #expect(f.taxonomy.neverMergeList.contains { $0.covers("daytrace video", "daytrace-video") })

        // The rest, newest first: the catalog is the v3 one again, plus the never-merge pair.
        let undone = Set([globexLine.id, mergeLine.id, groupLine.id])
        for line in lines.reversed() where !undone.contains(line.id) {
            try f.editor.undo(line.id, actor: .user)
        }
        var restored = comparable(f.taxonomy)
        restored.neverMerge = []
        #expect(restored == original)
        #expect(f.taxonomy.group(key: ProjectGroup.workKey)?.name == "Work")
    }

    @Test("running twice changes nothing, and the steps themselves find nothing left to do")
    func idempotent() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        f.migration.runIfDue(planConnected: false)
        let after = f.taxonomy
        let lines = try f.editor.changes().count

        let again = f.migration.runIfDue(planConnected: false)
        #expect(!again.ran)
        // Even forced, every step reads the catalog afresh and finds it done.
        var forced = CatalogMigration.Outcome()
        try f.migration.run(planConnected: false, into: &forced)
        #expect(forced.changes.isEmpty)
        #expect(forced.skipped == 0)
        #expect(comparable(f.taxonomy) == comparable(after))
        #expect(try f.editor.changes().count == lines)
    }

    /// The v3 catalog plus two projects no kind places: a thesis and a trip.
    private static let withUnplaced = v3Projects + [
        ProjectEntry(key: "thesis", name: "Thesis on cell models"),
        ProjectEntry(key: "climbing trip", name: "Climbing trip"),
    ]

    @Test("with a plan connected, only kinds are placed and every project left without a group goes to the curator")
    func curatorGroupingPass() async throws {
        let f = try fixture(projects: Self.withUnplaced)
        defer { f.cleanUp() }
        let outcome = f.migration.runIfDue(planConnected: true)
        let due = ["nw_deal", "thesis", "climbing trip"]
        #expect(outcome.groupingDue == due)
        // A kind still says where it goes; nothing else is put in Work, renamed after the firm.
        #expect(f.project("garden planner")?.group == ProjectGroup.sideKey)
        #expect(f.project("northwind deal")?.group == ProjectGroup.workKey)
        #expect(f.project("acme capital")?.group == ProjectGroup.workKey)
        for key in due { #expect(f.project(key)?.group == nil) }
        #expect(!outcome.changes.contains { $0.summary.contains("Thesis") })

        let model = FakeCuratorModel(replies: [
            #"{"calls":[{"tool":"set_group","args":{"project":"thesis","group":"research"}},"#
                + #"{"tool":"set_group","args":{"project":"climbing trip","group":"personal"}}],"done":true}"#,
        ])
        let runner = CuratorRunner(
            db: f.db, taxonomy: f.store, model: model, timeZone: TimeZone(identifier: "UTC")!, now: { Self.now }
        )
        #expect(try runner.groupingDue() == due)
        let list = try #require(try runner.workList(days: ["2026-09-21"]))
        #expect(list.groupingReview == due)
        #expect(!list.isEmpty)

        let run = try await runner.curate(days: ["2026-09-21"])
        #expect(run.writes == 2)
        #expect(f.project("climbing trip")?.group == ProjectGroup.personalKey)
        // A preset that was off is in use from the line that put a project in it.
        #expect(f.project("thesis")?.group == ProjectGroup.researchKey)
        #expect(f.taxonomy.group(key: ProjectGroup.researchKey)?.enabled == true)
        let prompt = try #require(model.requests.first?.userPrompt)
        #expect(prompt.contains("Projects not checked for a group yet"))
        #expect(prompt.contains("a group not in use yet included when the project clearly belongs there"))
        #expect(prompt.contains("- thesis: Thesis on cell models [no group]"))
        #expect(prompt.contains("Groups not in use yet (set_group into one puts it in use"))
        #expect(prompt.contains("research: Research"))
        #expect(CuratorPrompt.systemInstruction.contains("A group not in use yet may be used"))
        // Offered once: the list is done with.
        #expect(try runner.groupingDue().isEmpty)
        #expect(try AppStateStore(f.db).get(CuratorRunner.groupingDueKey) == nil)

        // Undo of that line takes the project out and turns the preset off again.
        let line = try #require(try f.editor.changes().first {
            $0.actor == .curator && $0.action == .setGroup && $0.summary.contains("Thesis")
        })
        try f.editor.undo(line.id, actor: .user)
        #expect(f.project("thesis")?.group == nil)
        #expect(f.taxonomy.group(key: ProjectGroup.researchKey)?.enabled == false)
    }

    @Test("the grouping list is read from the catalog, so a run that stopped partway still hands over every project")
    func groupingListSurvivesAnInterruptedRun() throws {
        let f = try fixture(projects: Self.withUnplaced)
        defer { f.cleanUp() }
        // A first run that died after step 2 and before it wrote the list or marked itself done.
        var first = CatalogMigration.Outcome()
        try f.migration.run(planConnected: true, into: &first)
        try AppStateStore(f.db).delete(CuratorRunner.groupingDueKey)
        #expect(try f.migration.isDue())

        let relaunch = f.migration.runIfDue(planConnected: true)
        #expect(relaunch.ran && !relaunch.failed)
        #expect(relaunch.changes.isEmpty)
        #expect(relaunch.groupingDue == ["nw_deal", "thesis", "climbing trip"])
        let stored: [String] = try AppStateStore(f.db).getCodable(CuratorRunner.groupingDueKey) ?? []
        #expect(stored == ["nw_deal", "thesis", "climbing trip"])
    }

    @Test("a run that stops at the write cap or on an unreadable answer keeps the projects it did not get to")
    func groupingPassSurvivesAnUnfinishedRun() async throws {
        let f = try fixture(projects: Self.withUnplaced)
        defer { f.cleanUp() }
        f.migration.runIfDue(planConnected: true)
        let due = ["nw_deal", "thesis", "climbing trip"]
        let utc = TimeZone(identifier: "UTC")!

        // An answer that does not decode: nothing comes off.
        let garbled = CuratorRunner(
            db: f.db, taxonomy: f.store, model: FakeCuratorModel(replies: ["not json"]), timeZone: utc, now: { Self.now }
        )
        _ = try await garbled.curate(days: ["2026-09-21"])
        #expect(try garbled.groupingDue() == due)

        // The cap after one move: only the moved project comes off.
        let capped = CuratorRunner(
            db: f.db, taxonomy: f.store,
            model: FakeCuratorModel(replies: [
                #"{"calls":[{"tool":"set_group","args":{"project":"climbing trip","group":"personal"}}],"done":false}"#,
            ]),
            settings: CuratorRunner.Settings(writeCap: 1), timeZone: utc, now: { Self.now }
        )
        let run = try await capped.curate(days: ["2026-09-21"])
        #expect(run.capReached)
        #expect(try capped.groupingDue() == due.filter { $0 != "climbing trip" })
    }

    @Test("the grouping pass offers at most a run's share and keeps the rest for the next run")
    func groupingPassIsCapped() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let keys = (1...(CuratorWorkList.maxGroupingReview + 5)).map { "p\($0)" }
        var taxonomy = f.taxonomy
        taxonomy.projects = keys.map { ProjectEntry(key: $0, name: "Project number \($0)", group: ProjectGroup.workKey) }
        try f.store.save(taxonomy)
        try AppStateStore(f.db).setCodable(CuratorRunner.groupingDueKey, keys + ["gone"])
        let runner = CuratorRunner(db: f.db, taxonomy: f.store, model: FakeCuratorModel(), now: { Self.now })
        let list = try #require(try runner.workList(days: ["2026-09-21"]))
        #expect(list.groupingReview == Array(keys.prefix(CuratorWorkList.maxGroupingReview)))
    }

    @Test("a catalog that fails validation is left alone and the migration stays due")
    func invalidCatalogWaits() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        var broken = f.taxonomy
        broken.projects = Self.v3Projects + [ProjectEntry(key: "other house", name: "Other", kind: .house)]
        try Taxonomy.encoder().encode(broken).write(to: f.store.fileURL)
        let store = try TaxonomyStore(dataDir: f.dir)
        let migration = CatalogMigration(db: f.db, taxonomy: store, now: { Self.now })
        let outcome = migration.runIfDue(planConnected: false)
        #expect(!outcome.ran)
        #expect(try migration.isDue())
        #expect(try CatalogEditor(db: f.db, taxonomy: store).changes().isEmpty)
    }

    @Test("an item the editor refuses is left as it was and counted; the rest goes on")
    func refusalSkipsOneItem() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        // Time filed under a company entry keeps it a project.
        try ProjectAssignmentStore(f.db).insert(
            from: at(40), to: at(50), projectKey: "company:initech.example", createdAt: at(100)
        )
        let outcome = f.migration.runIfDue(planConnected: false)
        #expect(outcome.skipped == 1)
        #expect(f.project("company:initech.example")?.group == ProjectGroup.workKey)
        #expect(f.taxonomy.entity(key: "org:initech") == nil)
        #expect(f.taxonomy.entity(key: "org:globex") != nil)
        #expect(try !f.migration.isDue())
    }

    @Test("several changes as one line may not move time, and a project with time is not removed")
    func batchGuards() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        #expect(throws: CatalogEditorError.batchMovesTime) {
            try f.editor.apply(
                .batch([.merge(source: "nw_deal", into: "northwind deal")], action: .merge, summary: "x"),
                actor: .migration
            )
        }
        #expect(throws: CatalogEditorError.projectHasTime("daytrace-video")) {
            try f.editor.apply(.removeProject(key: "daytrace-video"), actor: .migration)
        }
        #expect(f.project("nw_deal") != nil)
        #expect(try f.editor.changes().isEmpty)
        let removed = try f.editor.apply(.removeProject(key: "garden planner"), actor: .user)
        #expect(removed.action == .remove)
        #expect(f.project("garden planner") == nil)
        try f.editor.undo(removed.id, actor: .user)
        #expect(f.project("garden planner")?.kind == .side)
    }

    private struct StorageFailure: Error {}

    @Test("a run that fails puts everything back as it was, with no lines and no never-merge pairs, and runs again")
    func failedRunRestores() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let bytes = try Data(contentsOf: f.store.fileURL)
        let outcome = f.migration.runIfDue(planConnected: true) { throw StorageFailure() }
        #expect(outcome.failed)
        #expect(!outcome.changes.isEmpty)
        // The file is byte for byte the v3 one, in its own order, and What changed is empty.
        #expect(try Data(contentsOf: f.store.fileURL) == bytes)
        #expect(f.taxonomy.projectList.map(\.key) == Self.v3Projects.map(\.key))
        #expect(f.taxonomy.schemaVersion == nil)
        #expect(f.taxonomy.neverMergeList.isEmpty)
        #expect(try f.editor.changes().isEmpty)
        #expect(try ProjectAssignmentStore(f.db).all().map(\.projectKey) == ["daytrace-video"])
        #expect(try AppStateStore(f.db).get(CuratorRunner.groupingDueKey) == nil)
        #expect(try f.migration.isDue())

        // The next launch makes the same merges (with no plan, it also groups what the plan left).
        let again = f.migration.runIfDue(planConnected: false)
        #expect(again.ran && !again.failed)
        #expect(again.changes.count == outcome.changes.count + 1)
        #expect(f.project("daytrace-video") == nil)
        #expect(f.project("northwind deal")?.aliases == nil)
        #expect(try ProjectAssignmentStore(f.db).all().map(\.projectKey) == ["daytrace video"])
    }

    @Test("a run that fails after another actor wrote takes back only its own lines, and keeps that write")
    func failedRunKeepsAnotherWriter() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let original = comparable(f.taxonomy)
        var agentLine: CatalogChange?
        let outcome = f.migration.runIfDue(planConnected: false) {
            // The MCP server, in its own process, writes between two of the run's items.
            agentLine = try f.editor.apply(
                .createEntity(CatalogEntity(key: "", kind: .organisation, name: "Hooli", domains: ["hooli.example"])),
                actor: .agent("Claude")
            )
            throw StorageFailure()
        }
        #expect(outcome.failed)
        // The agent's organisation and its line stay; every line of the run is gone.
        let line = try #require(agentLine)
        #expect(try f.editor.changes().map(\.id) == [line.id])
        #expect(f.taxonomy.entity(key: "org:hooli")?.domains == ["hooli.example"])
        // The rest is the v3 catalog again, with no never-merge pair taught.
        var now = comparable(f.taxonomy)
        now.entities = now.entities?.filter { $0.key != "org:hooli" }
        #expect(now == original)
        #expect(f.taxonomy.neverMergeList.isEmpty)
        #expect(try ProjectAssignmentStore(f.db).all().map(\.projectKey) == ["daytrace-video"])
        #expect(try f.migration.isDue())

        // The next launch makes the same changes.
        let again = f.migration.runIfDue(planConnected: false)
        #expect(again.ran && !again.failed)
        #expect(again.changes.count == outcome.changes.count)
        #expect(f.taxonomy.entity(key: "org:hooli") != nil)
    }

    @Test("a run that fails after a write that leaves no line takes back only its own lines")
    func failedRunKeepsAnUnloggedWrite() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let outcome = f.migration.runIfDue(planConnected: false) {
            // A hand edit of the file: no line, but the save counter moves.
            var edited = try Taxonomy.decode(Data(contentsOf: f.store.fileURL))
            edited.ignoredDomains = (edited.ignoredDomains ?? []) + ["newsletter.example"]
            try f.store.save(edited)
            throw StorageFailure()
        }
        #expect(outcome.failed)
        #expect(f.taxonomy.ignoredDomains?.contains("newsletter.example") == true)
        #expect(try f.editor.changes().isEmpty)
        #expect(f.taxonomy.projectList.map(\.key).sorted() == Self.v3Projects.map(\.key).sorted())
        #expect(f.taxonomy.group(key: ProjectGroup.workKey)?.name == "Work")
        #expect(f.taxonomy.neverMergeList.isEmpty)
        #expect(try f.migration.isDue())
    }

    @Test("a company's spelling that reads as a sentence does not follow it into the organisation")
    func sentenceSpellingsAreDropped() throws {
        var taxonomy = try Taxonomy.decode(Data(TaxonomySeed.json.utf8))
        taxonomy.projects = [
            ProjectEntry(
                key: "company:hippos.example", name: "Hippos",
                aliases: [
                    "Hippos Labs", "Hippos and Acme update call with five participants visible on screen.",
                    "Hippos weekly sync call with the whole founding team", "Hippos Inc.",
                ],
                kind: .company
            ),
        ]
        let plans = CatalogMigration.organisationPlans(taxonomy).operations
        guard case let .batch(operations, _, _)? = plans.first, case let .createEntity(entity)? = operations.first else {
            Issue.record("expected one organisation")
            return
        }
        #expect(entity.spellings == ["Hippos Labs", "Hippos Inc."])
        // A short name with a stop is a name; four words or more with one is a sentence.
        #expect(!CatalogMigration.isSentence("Hippos Inc."))
        #expect(!CatalogMigration.isSentence("Foo Co. Ltd."))
        #expect(CatalogMigration.isSentence("Reviewing the Hippos deck."))
        #expect(!CatalogMigration.isSentence("Valor AI Compute Brazil"))
    }

    @Test("an alias that is another entry's name comes off it, and the two stay apart")
    func aliasMatchIsNotAMerge() throws {
        let f = try fixture(projects: [
            ProjectEntry(key: "compute brazil", name: "Valor AI Compute Brazil", aliases: ["Valor Security Check", "VACB"]),
            ProjectEntry(key: "valor-security-check", name: "valor-security-check"),
            ProjectEntry(key: "keryx", name: "Keryx"),
            ProjectEntry(key: "keryx-valor", name: "keryx-valor"),
        ])
        defer { f.cleanUp() }
        let outcome = f.migration.runIfDue(planConnected: false)
        #expect(!outcome.changes.contains { $0.action == .merge })
        #expect(f.project("valor-security-check") != nil)
        #expect(f.project("compute brazil")?.aliases == ["VACB"])
        #expect(f.project("keryx") != nil && f.project("keryx-valor") != nil)
        let line = try #require(outcome.changes.first { $0.action == .update })
        #expect(line.summary == "\u{201C}Valor Security Check\u{201D} now names only valor-security-check")
        #expect(line.actor == .migration)
        // Its own line, so Undo gives the alias back (once the later grouping line is undone).
        let grouped = try #require(outcome.changes.first { $0.action == .setGroup && $0.summary.contains("Compute") })
        try f.editor.undo(grouped.id, actor: .user)
        try f.editor.undo(line.id, actor: .user)
        #expect(f.project("compute brazil")?.aliases == ["Valor Security Check", "VACB"])
    }

    @Test("a company entry with a spelling of an organisation already there joins it")
    func companyJoinsOrganisationBySpelling() throws {
        let f = try fixture(projects: [
            ProjectEntry(key: "company:gc.example", name: "GC", aliases: ["Globex Corp"], kind: .company),
        ])
        defer { f.cleanUp() }
        var taxonomy = f.taxonomy
        taxonomy.entities = [CatalogEntity(
            key: "org:globex", kind: .organisation, name: "Globex", spellings: ["Globex Corp"], domains: ["globex.example"]
        )]
        try Taxonomy.encoder().encode(taxonomy).write(to: f.store.fileURL)
        let store = try TaxonomyStore(dataDir: f.dir)
        let migration = CatalogMigration(db: f.db, taxonomy: store, timeZone: TimeZone(identifier: "UTC")!, now: { Self.now })
        let outcome = migration.runIfDue(planConnected: false)
        #expect(outcome.ran && !outcome.failed)
        #expect(outcome.skipped == 0)
        #expect(store.current.projectList.isEmpty)
        #expect(store.current.entityList.map(\.key) == ["org:globex"])
        #expect(store.current.entity(key: "org:globex")?.domains == ["globex.example", "gc.example"])
        #expect(store.current.entity(key: "org:globex")?.spellings == ["Globex Corp", "GC"])
    }

    @Test("a company with an organisation of its name already joins it")
    func companyJoinsExistingOrganisation() throws {
        var taxonomy = try Taxonomy.decode(Data(TaxonomySeed.json.utf8))
        taxonomy.projects = [ProjectEntry(key: "company:globex.example", name: "Globex", kind: .company)]
        taxonomy.entities = [CatalogEntity(key: "org:globex", kind: .organisation, name: "Globex", domains: ["globex.io"])]
        let plans = CatalogMigration.organisationPlans(taxonomy).operations
        #expect(plans == [.batch(
            [
                .updateEntity(key: "org:globex", CatalogEntityPatch(domains: ["globex.io", "globex.example"])),
                .removeProject(key: "company:globex.example"),
            ],
            action: .entityUpdate, summary: "Moved Globex from your projects to the organisation Globex"
        )])
    }
}

/// #52: what the span side makes of the migrated catalog.
@Suite("Migrated catalog in project spans (#52)")
struct MigratedSpanTests {
    private static let utc = TimeZone(identifier: "UTC")!
    private static let day = "2026-09-09"
    private static let dayStart = DayBoundaries.range(day: day, timeZone: utc)!.start
    private static func at(_ hour: Int, _ minute: Int) -> Date {
        dayStart.addingTimeInterval(Double(hour) * 3600 + Double(minute) * 60)
    }

    private static let catalog = [
        ProjectEntry(key: "halyard", name: "Halyard", kind: .house, domains: ["halyard.example"], group: ProjectGroup.workKey),
        ProjectEntry(key: "beta", name: "Beta", group: ProjectGroup.sideKey),
    ]
    private static let groups = ProjectGroup.presets.map { group -> ProjectGroup in
        var group = group
        if group.key == ProjectGroup.workKey { group.name = "Halyard" }
        return group
    }
    private static let organisations = [
        CatalogEntity(key: "org:globex", kind: .organisation, name: "Globex", domains: ["globex.example"]),
    ]

    private func screen(_ db: Database, from hour: Int, _ minute: Int, hints: [String], key: String? = nil) throws {
        let keyField = key.map { #","project_key":"\#($0)""# } ?? ""
        for (offset, hint) in hints.enumerated() {
            let capture = Capture(
                capturedAt: Self.at(hour, minute + offset), appName: "Xcode", windowTitle: "Plan",
                browserUrl: nil, intervalSeconds: 60, describeStatus: .described
            )
            try CaptureStore(db).insert(capture)
            try DescriptionStore(db).insert(Description(
                captureId: capture.id, provider: "gemini", model: "test", appKey: "xcode", taskKey: "coding",
                summaryMd: "Edits code.", detailsJson: #"{"project_hint":"\#(hint)"\#(keyField)}"#
            ))
        }
        try ActivityBlockStore(db).upsert(ActivityBlock(
            day: Self.day, startAt: Self.at(hour, minute), endAt: Self.at(hour, minute + hints.count),
            appKey: "xcode", taskKey: "coding", captureCount: hints.count, source: .screen
        ))
    }

    private func meeting(_ db: Database, from hour: Int, minutes: Int, participants: [String]) throws {
        let event = ContextEvent(
            id: "c\(hour)", source: .calendar, externalId: "c\(hour)", startAt: Self.at(hour, 0),
            endAt: Self.at(hour, minutes), title: "Weekly sync",
            participantsJson: ContextEvent.encodeParticipants(participants), isMeeting: true,
            rawJson: #"{"attendees":[{"email":"you@halyard.example","self":true}]}"#
        )
        try ContextEventStore(db).upsert(event)
        try ActivityBlockStore(db).upsert(ActivityBlock(
            day: Self.day, startAt: Self.at(hour, 0), endAt: Self.at(hour, minutes), appKey: "calendar",
            taskKey: "meeting", source: .calendar
        ))
    }

    private func spans(
        _ db: Database, rules: [CatalogRule] = [], organisations: [CatalogEntity] = Self.organisations
    ) throws -> [ProjectSpan] {
        let service = ProjectSpanService(
            db, timeZone: Self.utc, projects: { Self.catalog }, now: { Self.at(23, 0) }, groups: { Self.groups },
            catalogRules: { rules }, organisations: { organisations }
        )
        return try #require(try service.spans(day: Self.day))
    }

    @Test("time that resolved to the house is its group's general time")
    func houseIsGroupGeneral() throws {
        let db = try Database.inMemory()
        try screen(db, from: 9, 0, hints: ["Halyard", "Halyard", "Halyard"])
        try screen(db, from: 10, 0, hints: ["Beta", "Beta"])
        let spans = try spans(db)
        #expect(spans.map(\.project) == ["group:work", "beta"])
        #expect(spans.first?.name == "Halyard · general")
        #expect(spans.first?.group == ProjectGroup.workKey)
    }

    @Test("a meeting with an organisation's domain is the Work group's general time, also about it")
    func organisationMeeting() throws {
        let db = try Database.inMemory()
        try meeting(db, from: 11, minutes: 30, participants: ["ana@globex.example", "you@halyard.example"])
        try meeting(db, from: 14, minutes: 30, participants: ["bo@initech.example", "you@halyard.example"])
        let spans = try spans(db).filter { $0.kind == .meeting }
        #expect(spans.map(\.project) == ["group:work", "company:initech.example"])
        #expect(spans.first?.name == "Halyard · general")
        #expect(spans.first?.alsoAbout == ["entity:org:globex"])
        #expect(spans.last?.alsoAbout == nil)
    }

    @Test("a frame keyed to a converted company, or hinted with an organisation's name, is Work general time about it")
    func organisationFrames() throws {
        let db = try Database.inMemory()
        try screen(db, from: 9, 0, hints: ["Globex", "Globex"], key: "company:globex.example")
        try screen(db, from: 10, 0, hints: ["Globex", "Globex", "Globex"])
        try screen(db, from: 12, 0, hints: ["Beta", "Beta"])
        let spans = try spans(db).filter { $0.kind == .screen }
        #expect(!spans.contains { $0.name == "Globex" || $0.project == "company:globex.example" })
        let general = spans.filter { $0.project == "group:work" }
        #expect(general.count == 2)
        #expect(general.allSatisfy { $0.name == "Halyard · general" && $0.alsoAbout == ["entity:org:globex"] })
        #expect(spans.last?.project == "beta")
    }

    @Test("an organisation that keeps a group (one made from a project) is that group's general time; a gone group is Work's")
    func organisationWithGroup() throws {
        let db = try Database.inMemory()
        try screen(db, from: 9, 0, hints: ["Unicamp", "Unicamp"])
        try meeting(db, from: 11, minutes: 30, participants: ["ana@unicamp.br", "you@halyard.example"])
        let unicamp = CatalogEntity(
            key: "org:unicamp", kind: .organisation, name: "Unicamp", domains: ["unicamp.br"], group: ProjectGroup.studiesKey
        )
        let spans = try spans(db, organisations: [unicamp])
        #expect(spans.count == 2)
        #expect(spans.allSatisfy { $0.project == "group:studies" && $0.name == "Studies · general" })
        #expect(spans.allSatisfy { $0.alsoAbout == ["entity:org:unicamp"] })

        var orphan = unicamp
        orphan.group = "gone"
        #expect(try self.spans(db, organisations: [orphan]).allSatisfy { $0.project == "group:work" })
    }

    @Test("a hint the migration took out of the projects with a never-again rule names no project")
    func retiredHintNamesNothing() throws {
        let db = try Database.inMemory()
        // The title is "Plan": the rule's word is nowhere on screen, only in the hint.
        try screen(db, from: 9, 0, hints: ["Email", "Email", "Email"])
        try screen(db, from: 10, 0, hints: ["Beta", "Beta"])
        let retired = CatalogRule(
            kind: .keyword, match: "email", target: .project("email"), negative: true, createdBy: .migration,
            createdAt: "2026-09-01T00:00:00Z"
        )
        #expect(try spans(db).contains { $0.name == "Email" })
        let spans = try spans(db, rules: [retired])
        #expect(!spans.contains { $0.name == "Email" || $0.project == "email" })
        #expect(spans.contains { $0.project == "beta" })
        // A rule against a project the catalog still has is an ordinary negative, not a retirement.
        let ordinary = CatalogRule(
            kind: .keyword, match: "beta", target: .project("beta"), negative: true, createdBy: .user,
            createdAt: "2026-09-01T00:00:00Z"
        )
        #expect(ProjectSpanService.retiredLabels([retired, ordinary], catalog: Self.catalog) == ["email"])
    }

    @Test("the app's own span paths read the organisations from the taxonomy: the timeline and the stats")
    func appPathsSeeOrganisations() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("worklens-migspan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaxonomyStore(dataDir: dir)
        var taxonomy = store.current
        taxonomy.projects = Self.catalog
        taxonomy.groups = Self.groups
        taxonomy.entities = Self.organisations
        try store.save(taxonomy)
        var config = Config.defaults()
        config.dataDir = dir
        config.captureIntervalSeconds = 60
        let db = try Database.inMemory()
        try screen(db, from: 9, 0, hints: ["Globex", "Globex", "Globex"])
        try meeting(db, from: 11, minutes: 30, participants: ["ana@globex.example", "you@halyard.example"])

        let writer = TimelineWriter(config: config, db: db, taxonomy: store, timeZone: Self.utc, now: { Self.at(23, 0) })
        let markdown = try await writer.rebuild(day: Self.day)
        #expect(markdown.contains(" · Halyard · general"))
        #expect(!markdown.contains(" · Globex"))

        let stats = StatsService(
            db, timeZone: Self.utc, projects: { store.projects }, now: { Self.at(23, 0) },
            groups: { store.current.groupList }, catalogRules: { store.current.catalogRuleList },
            organisations: { store.current.organisationList }
        )
        let spans = try #require(try stats.daily(day: Self.day).projectSpans)
        let meeting = try #require(spans.first { $0.kind == .meeting })
        #expect(meeting.project == "group:work")
        #expect(meeting.alsoAbout == ["entity:org:globex"])
        let sheet = try stats.timesheet(from: Self.day, to: Self.day)
        #expect(!String(decoding: try JSONEncoder().encode(sheet), as: UTF8.self).contains("company:globex"))
    }
}
