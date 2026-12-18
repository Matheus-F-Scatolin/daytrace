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
    /// Duplicate spellings (by punctuation and by alias), two company entries a meeting domain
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

    private func fixture() throws -> Fixture {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("worklens-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Written by hand, so the file really is v3: `TaxonomyStore.save` would stamp v4.
        var seed = try Taxonomy.decode(Data(TaxonomySeed.json.utf8))
        seed.projects = Self.v3Projects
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

        // 5. Spellings merge into the entry with a kind; the stretch moves with its project.
        #expect(f.project("daytrace-video") == nil)
        #expect(f.project("daytrace video")?.aliases == ["daytrace-video"])
        #expect(f.project("nw_deal") == nil)
        #expect(f.project("northwind deal")?.aliases == ["NW deal", "nw_deal"])
        #expect(try ProjectAssignmentStore(f.db).all().map(\.projectKey) == ["daytrace video"])
        #expect(ProjectEntry.lookup(key: "daytrace-video", in: taxonomy.projectList)?.key == "daytrace video")

        // 2. Groups by kind: side to Side projects, everything else to Work.
        let groups = Dictionary(uniqueKeysWithValues: taxonomy.projectList.map { ($0.key, $0.group) })
        #expect(groups == [
            "acme capital": ProjectGroup.workKey, "daytrace": ProjectGroup.sideKey,
            "daytrace video": ProjectGroup.sideKey, "northwind deal": ProjectGroup.workKey,
            "riverbend": ProjectGroup.workKey, "garden planner": ProjectGroup.sideKey,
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
            .merge, .merge, // two sets of spellings
            .setGroup, .setGroup, .setGroup, .setGroup, .setGroup, // five projects grouped by kind
        ])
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

    @Test("with a plan connected, the projects grouped by kind are handed to the curator's next run")
    func curatorGroupingPass() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let outcome = f.migration.runIfDue(planConnected: true)
        let due = ["daytrace", "daytrace video", "northwind deal", "riverbend", "garden planner"]
        #expect(outcome.groupingDue == due)
        // Placed by kind right away all the same.
        #expect(f.project("garden planner")?.group == ProjectGroup.sideKey)

        let model = FakeCuratorModel(replies: [
            #"{"calls":[{"tool":"set_group","args":{"project":"garden planner","group":"personal"}}],"done":true}"#,
        ])
        let runner = CuratorRunner(
            db: f.db, taxonomy: f.store, model: model, timeZone: TimeZone(identifier: "UTC")!, now: { Self.now }
        )
        #expect(try runner.groupingDue() == due)
        let list = try #require(try runner.workList(days: ["2026-09-21"]))
        #expect(list.groupingReview == due)
        #expect(!list.isEmpty)

        let run = try await runner.curate(days: ["2026-09-21"])
        #expect(run.writes == 1)
        #expect(f.project("garden planner")?.group == ProjectGroup.personalKey)
        let prompt = try #require(model.requests.first?.userPrompt)
        #expect(prompt.contains("placed in a group by their old kind"))
        #expect(prompt.contains("- garden planner: Garden planner [side]"))
        // Offered once: the list is done with.
        #expect(try runner.groupingDue().isEmpty)
        #expect(try AppStateStore(f.db).get(CuratorRunner.groupingDueKey) == nil)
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

    @Test("a company with an organisation of its name already joins it")
    func companyJoinsExistingOrganisation() throws {
        var taxonomy = try Taxonomy.decode(Data(TaxonomySeed.json.utf8))
        taxonomy.projects = [ProjectEntry(key: "company:globex.example", name: "Globex", kind: .company)]
        taxonomy.entities = [CatalogEntity(key: "org:globex", kind: .organisation, name: "Globex", domains: ["globex.io"])]
        let plans = CatalogMigration.organisationPlans(taxonomy)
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

    private func screen(_ db: Database, from hour: Int, _ minute: Int, hints: [String]) throws {
        for (offset, hint) in hints.enumerated() {
            let capture = Capture(
                capturedAt: Self.at(hour, minute + offset), appName: "Xcode", windowTitle: "Plan",
                browserUrl: nil, intervalSeconds: 60, describeStatus: .described
            )
            try CaptureStore(db).insert(capture)
            try DescriptionStore(db).insert(Description(
                captureId: capture.id, provider: "gemini", model: "test", appKey: "xcode", taskKey: "coding",
                summaryMd: "Edits code.", detailsJson: #"{"project_hint":"\#(hint)"}"#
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

    private func spans(_ db: Database) throws -> [ProjectSpan] {
        let service = ProjectSpanService(
            db, timeZone: Self.utc, projects: { Self.catalog }, now: { Self.at(23, 0) }, groups: { Self.groups },
            organisations: { Self.organisations }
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
}
