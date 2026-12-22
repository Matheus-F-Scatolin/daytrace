import Foundation
import Testing
@testable import WorklensCore

/// #50: the single write path and its change log with undo.
@Suite("CatalogEditor")
struct CatalogEditorTests {
    private static let now = Date(timeIntervalSince1970: 1_790_000_000)
    private static let stamp = CatalogEditor.iso(now)

    private struct Fixture {
        let dir: URL
        let store: TaxonomyStore
        let db: Database
        let editor: CatalogEditor
        let assignments: ProjectAssignmentStore

        var taxonomy: Taxonomy { store.current }

        func cleanUp() { try? FileManager.default.removeItem(at: dir) }
    }

    private func at(_ minute: Double) -> Date { Date(timeIntervalSince1970: 1_789_990_000 + minute * 60) }

    private func fixture() throws -> Fixture {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("worklens-editor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try TaxonomyStore(dataDir: dir)
        let db = try Database.inMemory()
        var seeded = store.current
        seeded.projects = [
            ProjectEntry(key: "acme", name: "Acme", kind: .house, domains: ["acme.com"], group: ProjectGroup.workKey),
            ProjectEntry(
                key: "daytrace", name: "Daytrace", aliases: ["worklens"], rules: ProjectRules(repos: ["me/daytrace"]),
                group: ProjectGroup.sideKey, status: .active, createdBy: .learner, lastSeen: "2026-09-20", heat: 2.5
            ),
            ProjectEntry(
                key: "daytrace launch video", name: "Daytrace launch video", domains: ["film.example"],
                rules: ProjectRules(urlPrefixes: ["notion.so/film"]), status: .cooling, heat: 0.4
            ),
            ProjectEntry(key: "old", name: "Old thing", kind: .side, status: .archived, archivedOn: "2026-08-01"),
        ]
        seeded.entities = [
            CatalogEntity(key: "org:globex", kind: .organisation, name: "Globex", domains: ["globex.com"], notes: "Mine", status: .active),
            CatalogEntity(
                key: "person:ana", kind: .person, name: "Ana", organisation: "org:globex", whoToYou: "Your editor",
                whoToYouBy: .user
            ),
        ]
        seeded.catalogRules = [
            CatalogRule(kind: .title, match: "launch", target: .project("daytrace launch video"), createdBy: .user, createdAt: "2026-09-01T00:00:00Z"),
            CatalogRule(kind: .keyword, match: "globex", target: .entity("org:globex"), createdBy: .curator, createdAt: "2026-09-01T00:00:00Z"),
        ]
        try store.save(seeded)
        let assignments = ProjectAssignmentStore(db)
        try assignments.insert(from: at(0), to: at(30), projectKey: "daytrace launch video", createdAt: at(100))
        try assignments.insert(from: at(40), to: at(70), projectKey: "daytrace", createdAt: at(100), createdBy: .curator)
        let editor = CatalogEditor(db: db, taxonomy: store, timeZone: TimeZone(identifier: "UTC")!, now: { Self.now })
        return Fixture(dir: dir, store: store, db: db, editor: editor, assignments: assignments)
    }

    /// The catalog as undo promises to give it back: everything but the save counter, the schema
    /// stamp and the fields housekeeping recomputes; nil and empty lists alike.
    private func comparable(_ taxonomy: Taxonomy) -> Taxonomy {
        var value = taxonomy
        value.version = 0
        value.schemaVersion = nil
        value.projects = taxonomy.projectList.map(CatalogDraft.withoutComputed)
        value.groups = taxonomy.groupList
        value.entities = taxonomy.entityList.map(CatalogDraft.withoutComputed)
        value.catalogRules = taxonomy.catalogRuleList.map(CatalogDraft.withoutComputed)
        value.neverMerge = taxonomy.neverMergeList
        value.forgottenEntities = taxonomy.forgottenEntities ?? []
        return value
    }

    private static let operations: [(String, CatalogOperation, CatalogActor)] = [
        ("create project", .createProject(ProjectEntry(key: "", name: "Paper", group: ProjectGroup.researchKey)), .curator),
        ("create group", .createGroup(ProjectGroup(key: "", name: "Clients", enabled: true)), .curator),
        ("create entity", .createEntity(CatalogEntity(key: "", kind: .organisation, name: "Initech")), .curator),
        ("rename project", .rename(.project("daytrace"), to: "Daytrace app"), .user),
        ("rename group", .rename(.group(ProjectGroup.sideKey), to: "Side work"), .user),
        ("rename entity", .rename(.entity("org:globex"), to: "Globex Corp"), .curator),
        ("merge", .merge(source: "daytrace launch video", into: "daytrace"), .curator),
        ("set group", .setGroup(project: "daytrace", group: ProjectGroup.careerKey), .curator),
        ("clear group", .setGroup(project: "daytrace", group: nil), .user),
        ("revive", .revive(project: "old"), .curator),
        ("archive", .archive(project: "daytrace"), .user),
        (
            "add rule",
            .addRule(CatalogRule(kind: .repo, match: "me/site", target: .project("daytrace"), createdBy: .agent("claude"), createdAt: stamp)),
            .agent("claude")
        ),
        ("drop rule", .dropRule(id: "title:launch->project:daytrace launch video"), .user),
        ("assign", .assign(from: Date(timeIntervalSince1970: 1_789_000_000), to: Date(timeIntervalSince1970: 1_789_003_600), project: "daytrace"), .agent("claude")),
        ("update entity", .updateEntity(key: "person:ana", CatalogEntityPatch(role: "Editor", whoToYou: "Your film editor", notes: "Met in Lisbon")), .user),
        ("forget entity", .forgetEntity(key: "org:globex"), .user),
        ("update project", .updateProject(key: "daytrace", ProjectPatch(about: "A timeline of your day", recurring: true, endsOn: "2027-01-31")), .curator),
    ]

    @Test("every operation, applied then undone, gives back the catalog and the assigned stretches")
    func everyOperationUndoes() throws {
        for (label, operation, actor) in Self.operations {
            let f = try fixture()
            defer { f.cleanUp() }
            let catalogBefore = comparable(f.taxonomy)
            let rowsBefore = try f.assignments.all()

            let change = try f.editor.apply(operation, actor: actor)
            #expect(change.id > 0, "\(label)")
            #expect(change.actor == actor, "\(label)")
            let rowsApplied = try f.assignments.all()
            #expect(comparable(f.taxonomy) != catalogBefore || rowsApplied != rowsBefore, "\(label) changed nothing")

            let undo = try f.editor.undo(change.id, actor: .user)
            #expect(undo.action == .undo && undo.undoes == change.id, "\(label)")
            #expect(undo.summary == "Undid change \(change.id)", "\(label)")

            var expected = catalogBefore
            switch operation {
            case .merge:
                expected.neverMerge = [NeverMergePair("daytrace launch video", "daytrace", createdBy: .user, createdAt: Self.stamp)]
            case .createProject:
                expected.catalogRules = catalogBefore.catalogRuleList + [
                    CatalogRule(kind: .keyword, match: "paper", target: .project("paper"), negative: true, createdBy: .user, createdAt: Self.stamp),
                ]
            case .assign:
                expected.catalogRules = catalogBefore.catalogRuleList + [
                    CatalogRule(
                        kind: .stretch, match: "2026-09-10T00:26:40Z/2026-09-10T01:26:40Z", target: .project("daytrace"),
                        negative: true, createdBy: .user, createdAt: Self.stamp
                    ),
                ]
            default:
                break
            }
            #expect(comparable(f.taxonomy) == expected, "\(label)")
            #expect(try f.assignments.all() == rowsBefore, "\(label)")

            let lines = try f.editor.changes()
            #expect(lines.map(\.id) == [undo.id, change.id], "\(label)")
            #expect(lines.last?.undoneAt != nil, "\(label)")
        }
    }

    @Test("undo keeps what housekeeping recomputed since, and the computed fields do not block it")
    func undoKeepsComputedFields() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let change = try f.editor.apply(.merge(source: "daytrace launch video", into: "daytrace"), actor: .curator)
        var recomputed = f.taxonomy
        let index = try #require(recomputed.projects?.firstIndex { $0.key == "daytrace" })
        recomputed.projects?[index].status = .cooling
        recomputed.projects?[index].heat = 0.9
        recomputed.projects?[index].lastSeen = "2026-09-21"
        try f.store.save(recomputed)

        try f.editor.undo(change.id, actor: .user)
        let daytrace = try #require(f.taxonomy.project(key: "daytrace"))
        #expect(daytrace.status == .cooling && daytrace.heat == 0.9 && daytrace.lastSeen == "2026-09-21")
        #expect(daytrace.aliases == ["worklens"])
        let video = try #require(f.taxonomy.project(key: "daytrace launch video"))
        #expect(video.status == .cooling && video.heat == 0.4)
        #expect(f.taxonomy.projectList.map(\.key) == ["acme", "daytrace", "daytrace launch video", "old"])
    }

    @Test("merge folds spellings, domains, rules and assigned stretches into the target")
    func mergeCarriesEverything() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let change = try f.editor.apply(.merge(source: "daytrace launch video", into: "daytrace"), actor: .curator)
        #expect(change.action == .merge)
        #expect(change.summary == "Merged \u{201C}Daytrace launch video\u{201D} into Daytrace")
        let daytrace = try #require(f.taxonomy.project(key: "daytrace"))
        #expect(daytrace.aliases == ["worklens", "daytrace launch video"])
        #expect(daytrace.domains == ["film.example"])
        #expect(daytrace.rules == ProjectRules(repos: ["me/daytrace"], urlPrefixes: ["notion.so/film"]))
        #expect(f.taxonomy.catalogRuleList.map(\.target) == [.project("daytrace"), .entity("org:globex")])
        #expect(f.taxonomy.catalogRuleList[0].id == "title:launch->project:daytrace")
        #expect(try f.assignments.all().map(\.projectKey) == ["daytrace", "daytrace"])
        #expect(f.taxonomy.entity(key: "person:ana")?.organisation == "org:globex")
    }

    @Test("an undone merge is never made again")
    func neverMergeRefuses() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let change = try f.editor.apply(.merge(source: "daytrace launch video", into: "daytrace"), actor: .curator)
        try f.editor.undo(change.id, actor: .user)
        #expect(throws: CatalogEditorError.neverMerge("daytrace", "daytrace launch video")) {
            try f.editor.apply(.merge(source: "daytrace", into: "daytrace launch video"), actor: .curator)
        }
        #expect(throws: CatalogEditorError.mergeWouldDropHouse("acme")) {
            try f.editor.apply(.merge(source: "acme", into: "old"), actor: .curator)
        }
    }

    @Test("an undone create leaves a negative rule that refuses the same project again")
    func negativeRuleRefusesCreate() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let change = try f.editor.apply(.createProject(ProjectEntry(key: "", name: "Paper")), actor: .curator)
        #expect(f.taxonomy.project(key: "paper")?.createdBy == .curator)
        try f.editor.undo(change.id, actor: .user)
        #expect(throws: CatalogEditorError.negativeRuleBlocks("paper")) {
            try f.editor.apply(.createProject(ProjectEntry(key: "", name: " PAPER ")), actor: .curator)
        }
        #expect(f.taxonomy.project(key: "paper") == nil)
    }

    @Test("create refuses a taken key or spelling, whatever the other project's status")
    func createRefusesTaken() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        #expect(throws: CatalogEditorError.keyTaken("old")) {
            try f.editor.apply(.createProject(ProjectEntry(key: "old", name: "Something")), actor: .curator)
        }
        #expect(throws: CatalogEditorError.spellingTaken("Old Thing", owner: "old")) {
            try f.editor.apply(.createProject(ProjectEntry(key: "", name: "Old Thing")), actor: .curator)
        }
        #expect(throws: CatalogEditorError.spellingTaken("Worklens", owner: "daytrace")) {
            try f.editor.apply(.createProject(ProjectEntry(key: "", name: "Site", aliases: ["Worklens"])), actor: .curator)
        }
        #expect(throws: CatalogEditorError.unknownGroup("nope")) {
            try f.editor.apply(.createProject(ProjectEntry(key: "", name: "Site", group: "nope")), actor: .curator)
        }
        #expect(try f.editor.changes().isEmpty)
    }

    @Test("an undone assignment leaves a negative stretch rule; assign refuses an empty stretch")
    func assignTeaches() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let from = at(200)
        let to = at(260)
        let change = try f.editor.apply(.assign(from: from, to: to, project: "daytrace"), actor: .curator)
        #expect(change.summary == "Filed a stretch under Daytrace")
        let row = try #require(try f.assignments.all().last)
        #expect(row.createdBy == .curator && row.projectKey == "daytrace" && row.createdAt == Self.now)
        try f.editor.undo(change.id, actor: .user)
        let rule = try #require(f.taxonomy.catalogRuleList.last)
        #expect(rule.kind == .stretch && rule.isNegative && rule.target == .project("daytrace"))
        #expect(rule.match == CatalogEditor.iso(from) + "/" + CatalogEditor.iso(to))
        #expect(throws: CatalogEditorError.emptyRange) {
            try f.editor.apply(.assign(from: to, to: from, project: "daytrace"), actor: .curator)
        }
        #expect(throws: CatalogEditorError.unknownProject("nope")) {
            try f.editor.apply(.assign(from: from, to: to, project: "nope"), actor: .curator)
        }
    }

    @Test("you can take a stretch out of every project; undo puts it back and teaches nothing")
    func assignToNone() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let none = CatalogOperation.assign(from: at(200), to: at(260), project: ProjectAssignment.noProject)
        let rules = f.taxonomy.catalogRuleList.count
        let rows = try f.assignments.all().count
        let change = try f.editor.apply(none, actor: .user)
        #expect(change.summary == "Took a stretch out of its project")
        #expect(try f.assignments.all().last?.projectKey == ProjectAssignment.noProject)
        try f.editor.undo(change.id, actor: .user)
        #expect(try f.assignments.all().count == rows)
        #expect(f.taxonomy.catalogRuleList.count == rules)
        #expect(throws: CatalogEditorError.unknownProject("")) { try f.editor.apply(none, actor: .curator) }
    }

    @Test("a line is not undone when something it touched has changed since")
    func changedSinceRefuses() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let first = try f.editor.apply(.rename(.project("daytrace"), to: "Daytrace app"), actor: .user)
        try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(about: "Later")), actor: .user)
        #expect(throws: CatalogEditorError.changedSince(first.id)) { try f.editor.undo(first.id, actor: .user) }

        let assigned = try f.editor.apply(.assign(from: at(300), to: at(330), project: "old"), actor: .curator)
        let row = try #require(try f.assignments.all().last)
        try f.assignments.delete(id: row.id)
        #expect(throws: CatalogEditorError.changedSince(assigned.id)) { try f.editor.undo(assigned.id, actor: .user) }
        #expect(try f.editor.changes().allSatisfy { $0.undoneAt == nil })
    }

    @Test("a line is undone once, and an undo line is never undone")
    func undoOnce() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let change = try f.editor.apply(.archive(project: "daytrace"), actor: .user)
        #expect(f.taxonomy.project(key: "daytrace")?.archivedOn == "2026-09-21")
        let undo = try f.editor.undo(change.id, actor: .user)
        #expect(throws: CatalogEditorError.alreadyUndone(change.id)) { try f.editor.undo(change.id, actor: .user) }
        #expect(throws: CatalogEditorError.cannotUndoUndo(undo.id)) { try f.editor.undo(undo.id, actor: .user) }
        #expect(throws: CatalogEditorError.unknownChange(999)) { try f.editor.undo(999, actor: .user) }
    }

    @Test("a dry run plans the line and writes nothing")
    func dryRunWritesNothing() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let before = f.taxonomy
        let rows = try f.assignments.all()
        for operation in [
            CatalogOperation.merge(source: "daytrace launch video", into: "daytrace"),
            .assign(from: at(500), to: at(530), project: "daytrace"),
            .createProject(ProjectEntry(key: "", name: "Paper")),
        ] {
            let planned = try f.editor.apply(operation, actor: .curator, dryRun: true)
            #expect(planned.id == 0 && !planned.canUndo)
            #expect(planned.after != planned.before)
        }
        #expect(f.taxonomy == before)
        #expect(try f.assignments.all() == rows)
        #expect(try f.editor.changes().isEmpty)
        #expect(throws: CatalogEditorError.keyTaken("old")) {
            try f.editor.apply(.createProject(ProjectEntry(key: "old", name: "x")), actor: .curator, dryRun: true)
        }
    }

    @Test("placing a project in an off preset turns it on, and undo turns it off again")
    func offPresetTurnsOn() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        #expect(f.taxonomy.group(key: ProjectGroup.researchKey)?.enabled == false)
        let change = try f.editor.apply(.setGroup(project: "old", group: ProjectGroup.researchKey), actor: .curator)
        #expect(change.summary == "Moved Old thing to Research")
        #expect(f.taxonomy.group(key: ProjectGroup.researchKey)?.enabled == true)
        #expect(f.taxonomy.project(key: "old")?.group == ProjectGroup.researchKey)
        try f.editor.undo(change.id, actor: .user)
        #expect(f.taxonomy.group(key: ProjectGroup.researchKey)?.enabled == false)
        #expect(f.taxonomy.project(key: "old")?.group == nil)

        let created = try f.editor.apply(.createProject(ProjectEntry(key: "", name: "Talk", group: ProjectGroup.communityKey)), actor: .curator)
        #expect(created.summary == "Created project Talk in Community & mentoring")
        #expect(f.taxonomy.group(key: ProjectGroup.communityKey)?.enabled == true)
    }

    @Test("only you change an entity's notes, and a line you wrote about someone is kept")
    func notesAreYours() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try f.editor.apply(
            .updateEntity(key: "org:globex", CatalogEntityPatch(role: "Client", whoToYou: "A client", notes: "Overwritten", notesPrivate: true)),
            actor: .curator
        )
        var globex = try #require(f.taxonomy.entity(key: "org:globex"))
        #expect(globex.notes == "Mine" && globex.notesPrivate == nil)
        #expect(globex.role == "Client" && globex.whoToYou == "A client" && globex.whoToYouBy == .curator)

        try f.editor.apply(.updateEntity(key: "person:ana", CatalogEntityPatch(whoToYou: "Someone")), actor: .agent("claude"))
        let ana = try #require(f.taxonomy.entity(key: "person:ana"))
        #expect(ana.whoToYou == "Your editor" && ana.whoToYouBy == .user)

        try f.editor.apply(.updateEntity(key: "org:globex", CatalogEntityPatch(notes: "New", notesPrivate: true)), actor: .user)
        globex = try #require(f.taxonomy.entity(key: "org:globex"))
        #expect(globex.notes == "New" && globex.notesPrivate == true)

        try f.editor.apply(
            .createEntity(CatalogEntity(key: "", kind: .person, name: "Bo", whoToYou: "x", whoToYouBy: .user, notes: "y")),
            actor: .curator
        )
        let bo = try #require(f.taxonomy.entity(key: "person:bo"))
        #expect(bo.notes == nil && bo.whoToYouBy == .curator && bo.createdBy == .curator)
    }

    @Test("a forgotten entity is not created again, its rules go with it, and undo brings them back")
    func forgottenStaysForgotten() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let rulesBefore = f.taxonomy.catalogRuleList
        let forget = try f.editor.apply(.forgetEntity(key: "org:globex"), actor: .user)
        #expect(f.taxonomy.forgottenEntities == ["globex"])
        // Ana stays; only her link to the forgotten organisation goes.
        #expect(f.taxonomy.entity(key: "person:ana") != nil)
        #expect(f.taxonomy.entity(key: "person:ana")?.organisation == nil)
        #expect(!f.taxonomy.catalogRuleList.contains { $0.target == .entity("org:globex") })
        #expect(f.taxonomy.catalogRuleList.count == rulesBefore.count - 1)
        #expect(throws: CatalogEditorError.forgottenEntity("GLOBEX")) {
            try f.editor.apply(.createEntity(CatalogEntity(key: "", kind: .organisation, name: "GLOBEX")), actor: .curator)
        }
        #expect(throws: CatalogEditorError.forgottenEntity("Globex")) {
            try f.editor.apply(.updateEntity(key: "person:ana", CatalogEntityPatch(spellings: ["Globex"])), actor: .curator)
        }
        try f.editor.undo(forget.id, actor: .user)
        #expect(f.taxonomy.catalogRuleList == rulesBefore)
        #expect(f.taxonomy.entity(key: "org:globex") != nil && f.taxonomy.forgottenEntities == nil)
        #expect(f.taxonomy.entity(key: "person:ana")?.organisation == "org:globex")
    }

    @Test("a catalog that would not validate is refused before anything is written")
    func invalidTaxonomyRefused() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let version = f.taxonomy.version
        #expect(throws: CatalogEditorError.self) {
            try f.editor.apply(.createProject(ProjectEntry(key: "", name: "Second house", kind: .house)), actor: .curator)
        }
        #expect(f.taxonomy.version == version)
        #expect(try f.editor.changes().isEmpty)
    }

    @Test("a save that fails rolls back the assigned stretch and the log line")
    func failedSaveRollsBack() throws {
        let f = try fixture()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.dir.path)
            f.cleanUp()
        }
        let rows = try f.assignments.all()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: f.dir.path)
        #expect(throws: (any Error).self) {
            try f.editor.apply(.assign(from: at(600), to: at(630), project: "daytrace"), actor: .curator)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.dir.path)
        #expect(try f.assignments.all() == rows)
        #expect(try f.editor.changes().isEmpty)
    }

    @Test("rules: refused when taken or pointing nowhere; a stretch rule only says never")
    func rules() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let rule = CatalogRule(kind: .title, match: "launch", target: .project("daytrace launch video"), createdBy: .curator, createdAt: Self.stamp)
        #expect(throws: CatalogEditorError.ruleTaken(rule.id)) { try f.editor.apply(.addRule(rule), actor: .curator) }
        #expect(throws: CatalogEditorError.unknownProject("nope")) {
            try f.editor.apply(.addRule(CatalogRule(kind: .title, match: "xyz", target: .project("nope"), createdBy: .curator, createdAt: Self.stamp)), actor: .curator)
        }
        #expect(throws: CatalogEditorError.self) {
            try f.editor.apply(.addRule(CatalogRule(kind: .stretch, match: "a/b", target: .project("old"), createdBy: .curator, createdAt: Self.stamp)), actor: .curator)
        }
        #expect(throws: CatalogEditorError.self) {
            try f.editor.apply(.addRule(CatalogRule(kind: .title, match: "x", target: .project("old"), createdBy: .curator, createdAt: Self.stamp)), actor: .curator)
        }
        #expect(throws: CatalogEditorError.unknownRule("nope")) { try f.editor.apply(.dropRule(id: "nope"), actor: .curator) }
        let negative = try f.editor.apply(
            .addRule(CatalogRule(kind: .title, match: "xyz", target: .project("nope"), negative: true, createdBy: .curator, createdAt: Self.stamp)),
            actor: .curator
        )
        #expect(negative.summary == "Added a title rule against nope")
    }

    @Test("revive clears the archive day and writes today")
    func revive() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let change = try f.editor.apply(.revive(project: "old"), actor: .curator)
        #expect(change.summary == "Revived Old thing")
        let old = try #require(f.taxonomy.project(key: "old"))
        #expect(old.archivedOn == nil && old.revivedOn == "2026-09-21")
    }

    @Test("undo refuses to take away an item something written since still points at")
    func undoRefusesDangling() throws {
        let stretch = (at(800), at(830))
        let cases: [(String, CatalogOperation, CatalogOperation)] = [
            (
                "group", .createGroup(ProjectGroup(key: "", name: "Clients", enabled: true)),
                .setGroup(project: "daytrace", group: "clients")
            ),
            (
                "project rule", .createProject(ProjectEntry(key: "", name: "Paper")),
                .addRule(CatalogRule(kind: .title, match: "draft", target: .project("paper"), createdBy: .curator, createdAt: Self.stamp))
            ),
            ("project stretch", .createProject(ProjectEntry(key: "", name: "Paper")), .assign(from: stretch.0, to: stretch.1, project: "paper")),
            (
                "entity rule", .createEntity(CatalogEntity(key: "", kind: .organisation, name: "Initech")),
                .addRule(CatalogRule(kind: .keyword, match: "initech", target: .entity("org:initech"), createdBy: .curator, createdAt: Self.stamp))
            ),
            (
                "organisation", .createEntity(CatalogEntity(key: "", kind: .organisation, name: "Initech")),
                .updateEntity(key: "person:ana", CatalogEntityPatch(organisation: "org:initech"))
            ),
        ]
        for (label, create, later) in cases {
            let f = try fixture()
            defer { f.cleanUp() }
            let created = try f.editor.apply(create, actor: .curator)
            try f.editor.apply(later, actor: .curator)
            let snapshot = f.taxonomy
            let rows = try f.assignments.all()
            #expect(throws: CatalogEditorError.changedSince(created.id), "\(label)") { try f.editor.undo(created.id, actor: .user) }
            #expect(f.taxonomy == snapshot, "\(label)")
            #expect(try f.assignments.all() == rows, "\(label)")
            #expect(try f.editor.changes().allSatisfy { $0.undoneAt == nil }, "\(label)")
        }
    }

    @Test("undoing a create into an off preset turns it off, unless a project was placed there since")
    func undoKeepsUsedPresetOn() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let research = ProjectGroup.researchKey
        let first = try f.editor.apply(.createProject(ProjectEntry(key: "", name: "Paper", group: research)), actor: .curator)
        try f.editor.undo(first.id, actor: .user)
        #expect(f.taxonomy.group(key: research)?.enabled == false)

        let second = try f.editor.apply(.createProject(ProjectEntry(key: "", name: "Thesis", group: research)), actor: .curator)
        try f.editor.apply(.setGroup(project: "old", group: research), actor: .curator)
        try f.editor.undo(second.id, actor: .user)
        #expect(f.taxonomy.project(key: "thesis") == nil)
        #expect(f.taxonomy.project(key: "old")?.group == research)
        #expect(f.taxonomy.group(key: research)?.enabled == true)
    }

    @Test("an operation that changes nothing writes no line")
    func noChangeWritesNothing() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let version = f.taxonomy.version
        let same = try f.editor.apply(.setGroup(project: "daytrace", group: ProjectGroup.sideKey), actor: .curator)
        #expect(same.id == 0)
        let notesOnly = try f.editor.apply(.updateEntity(key: "org:globex", CatalogEntityPatch(notes: "Theirs")), actor: .curator)
        #expect(notesOnly.id == 0)
        #expect(try f.editor.changes().isEmpty)
        #expect(f.taxonomy.version == version)

        #expect(try f.editor.apply(.revive(project: "old"), actor: .curator).id > 0)
        #expect(try f.editor.apply(.revive(project: "old"), actor: .curator).id == 0)
        #expect(try f.editor.changes().count == 1)
    }

    @Test("only the migration creates a preset group")
    func onlyMigrationCreatesPresets() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try f.editor.apply(.createGroup(ProjectGroup(key: "", name: "Clients", enabled: false, preset: true)), actor: .agent("claude"))
        let clients = try #require(f.taxonomy.group(key: "clients"))
        #expect(clients.preset == nil && clients.createdBy == .agent("claude"))
        try f.editor.apply(.createProject(ProjectEntry(key: "", name: "Pitch", group: "clients")), actor: .curator)
        #expect(f.taxonomy.group(key: "clients")?.enabled == false)
    }

    @Test("archive and revive write the local day, not the UTC one")
    func localDay() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        // 00:30 on 22 September in Tokyo, still 21 September in UTC.
        let editor = CatalogEditor(
            db: f.db, taxonomy: f.store, timeZone: TimeZone(identifier: "Asia/Tokyo")!,
            now: { Date(timeIntervalSince1970: 1_790_004_600) }
        )
        try editor.apply(.archive(project: "daytrace"), actor: .user)
        #expect(f.taxonomy.project(key: "daytrace")?.archivedOn == "2026-09-22")
        try editor.apply(.revive(project: "old"), actor: .curator)
        #expect(f.taxonomy.project(key: "old")?.revivedOn == "2026-09-22")
    }

    @Test("merging a company domain with no entry adds it to the target; undo leaves the never-merge pair")
    func mergeCompanyDomain() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let before = comparable(f.taxonomy)
        let source = MeetingAttribution.companyKeyPrefix + "example.org"
        let change = try f.editor.apply(.merge(source: source, into: "daytrace"), actor: .curator)
        #expect(change.summary == "Merged \u{201C}example.org\u{201D} into Daytrace")
        #expect(f.taxonomy.project(key: "daytrace")?.domains == ["example.org"])
        try f.editor.undo(change.id, actor: .user)
        var expected = before
        expected.neverMerge = [NeverMergePair(source, "daytrace", createdBy: .user, createdAt: Self.stamp)]
        #expect(comparable(f.taxonomy) == expected)
        #expect(throws: CatalogEditorError.neverMerge(source, "daytrace")) {
            try f.editor.apply(.merge(source: source, into: "daytrace"), actor: .curator)
        }
    }

    @Test("a merge drops a repointed rule the target already has, and undo brings it back")
    func mergeDropsDuplicateRule() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try f.editor.apply(
            .addRule(CatalogRule(kind: .title, match: "launch", target: .project("daytrace"), createdBy: .user, createdAt: Self.stamp)),
            actor: .user
        )
        let before = comparable(f.taxonomy)
        let change = try f.editor.apply(.merge(source: "daytrace launch video", into: "daytrace"), actor: .curator)
        #expect(f.taxonomy.catalogRuleList.map(\.id) == ["keyword:globex->entity:org:globex", "title:launch->project:daytrace"])
        try f.editor.undo(change.id, actor: .user)
        var expected = before
        expected.neverMerge = [NeverMergePair("daytrace launch video", "daytrace", createdBy: .user, createdAt: Self.stamp)]
        #expect(comparable(f.taxonomy) == expected)
    }

    @Test("an edit reads the file, not a cached copy another process has since written over")
    func editReadsTheFile() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        _ = f.store.current
        let otherStore = try TaxonomyStore(dataDir: f.dir)
        let other = CatalogEditor(db: f.db, taxonomy: otherStore, timeZone: TimeZone(identifier: "UTC")!, now: { Self.now })
        let created = try other.apply(.createProject(ProjectEntry(key: "", name: "Paper")), actor: .agent("claude"))

        try f.editor.apply(.rename(.project("daytrace"), to: "Daytrace app"), actor: .user)
        let onDisk = try TaxonomyStore(dataDir: f.dir).current
        #expect(onDisk.project(key: "paper") != nil)
        #expect(onDisk.project(key: "daytrace")?.name == "Daytrace app")

        try f.editor.undo(created.id, actor: .user)
        #expect(try TaxonomyStore(dataDir: f.dir).current.project(key: "paper") == nil)
    }

    @Test("an alias stored twice, differing only by case, shows once and is cleaned on the next write to its project (C13)")
    func repeatedAliases() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let repeated = ["Worklens", "worklens", "day trace", "Day  Trace"]
        let others = ["Relic", "relic"]
        var seeded = f.taxonomy
        seeded.projects = seeded.projectList.map { project in
            var project = project
            if project.key == "daytrace" { project.aliases = repeated }
            if project.key == "old" { project.aliases = others }
            return project
        }
        try f.store.save(seeded)
        func aliases(_ key: String) -> [String]? { f.taxonomy.projectList.first { $0.key == key }?.aliases }
        #expect(f.taxonomy.projectList.first { $0.key == "daytrace" }?.distinctAliases == ["Worklens", "day trace"])

        // A write to another project leaves both as they are.
        try f.editor.apply(.updateProject(key: "acme", ProjectPatch(about: "Work")), actor: .user)
        #expect(aliases("daytrace") == repeated)

        let line = try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(about: "A timeline")), actor: .user)
        #expect(aliases("daytrace") == ["Worklens", "day trace"])
        #expect(aliases("old") == others)
        try f.editor.undo(line.id, actor: .user)
        #expect(aliases("daytrace") == repeated)

        // The older write path does the same.
        try ProjectCatalog(db: f.db, taxonomy: f.store).addAlias("tracer", to: "daytrace")
        #expect(aliases("daytrace") == ["Worklens", "day trace", "tracer"])
        #expect(aliases("old") == others)

        // Taking a repeated alias off takes every spelling of it, and reads as one alias.
        let removed = try f.editor.apply(.updateProject(key: "old", ProjectPatch(removeAliases: ["Relic"])), actor: .user)
        #expect(aliases("old") == nil)
        #expect(removed.summary.hasPrefix("Removed the alias"))
    }
}
