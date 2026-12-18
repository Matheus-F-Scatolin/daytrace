import Foundation
import Testing

@testable import WorklensCore

/// #52: Settings → Projects' view model: the grouped tree, what the switch hides, the change log
/// in plain words, and the editor's refusals as sentences.
@Suite("Projects settings")
struct ProjectsSettingsTests {
    private static let today = "2026-09-20"
    private static let now = Date(timeIntervalSince1970: 1_790_000_000)  // 2026-09-21 14:13 UTC
    private let utc = TimeZone(identifier: "UTC")!
    private let gb = Locale(identifier: "en_GB")

    private func catalog() -> Taxonomy {
        var taxonomy = Taxonomy(version: 1, apps: [], universalTasks: [])
        taxonomy.groups = ProjectGroup.presets
        taxonomy.projects = [
            ProjectEntry(key: "acme", name: "Acme", kind: .house, group: ProjectGroup.workKey, status: .dormant),
            ProjectEntry(key: "zeta", name: "Zeta deal", group: ProjectGroup.workKey, status: .active),
            ProjectEntry(key: "beta", name: "Beta deal", group: ProjectGroup.workKey, status: .cooling),
            ProjectEntry(key: "alpha", name: "Alpha deal", group: ProjectGroup.workKey, status: .active),
            ProjectEntry(key: "daytrace", name: "Daytrace", group: ProjectGroup.sideKey, status: .active),
            ProjectEntry(key: "old", name: "Old thing", group: ProjectGroup.sideKey, status: .dormant),
            ProjectEntry(key: "gone", name: "Gone", group: ProjectGroup.sideKey, status: .archived),
            ProjectEntry(key: "paper", name: "Paper", group: ProjectGroup.researchKey, status: .active),
            ProjectEntry(key: "loose", name: "Loose end", status: .cooling),
            ProjectEntry(key: "lost", name: "Lost group", group: "nowhere", status: nil),
        ]
        return taxonomy
    }

    // MARK: Tree

    @Test("groups in catalog order, the workplace first, then by status and name; no group last")
    func grouping() {
        let tree = ProjectsTree.build(catalog(), showQuiet: true, today: Self.today)
        #expect(tree.sections.map(\.id) == ["work", "side", "research", ProjectsTree.ungroupedID])
        #expect(tree.sections[0].rows.map(\.id) == ["acme", "alpha", "zeta", "beta"])
        #expect(tree.sections[1].rows.map(\.id) == ["daytrace", "old", "gone"])
        // A project in no group, or in a group the catalog no longer has, lands in the last section.
        #expect(Set(tree.sections[3].rows.map(\.id)) == ["loose", "lost"])
        #expect(tree.sections[3].group == nil)
        #expect(tree.hidden == 0)
    }

    @Test("the switch off hides dormant and archived, but never the workplace, and counts them")
    func quietHidden() {
        let tree = ProjectsTree.build(catalog(), showQuiet: false, today: Self.today)
        #expect(tree.sections.first { $0.id == "side" }?.rows.map(\.id) == ["daytrace"])
        #expect(tree.sections.first { $0.id == "work" }?.rows.first?.id == "acme")
        #expect(tree.hidden == 2)
        // A project never recomputed reads as active, as the screenshot model treats it.
        #expect(tree.rows.first { $0.id == "lost" }?.status == .active)
    }

    @Test("a group whose projects are all hidden is left out")
    func emptyGroupLeftOut() {
        var taxonomy = catalog()
        taxonomy.projects = [ProjectEntry(key: "gone", name: "Gone", group: ProjectGroup.sideKey, status: .archived)]
        #expect(ProjectsTree.build(taxonomy, showQuiet: false, today: Self.today).sections.isEmpty)
        #expect(ProjectsTree.build(taxonomy, showQuiet: true, today: Self.today).sections.map(\.id) == ["side"])
    }

    @Test("each shown group the model is offered has its general line; one it is not offered has none")
    func general() {
        var taxonomy = catalog()
        taxonomy.groups = ProjectGroup.presets.map { group in
            var group = group
            if group.key == ProjectGroup.researchKey { group.enabled = false }
            if group.key == ProjectGroup.workKey { group.name = "Acme" }
            return group
        }
        let tree = ProjectsTree.build(taxonomy, showQuiet: true, today: Self.today)
        #expect(tree.sections.first { $0.id == "work" }?.generalName == "Acme · general")
        #expect(tree.sections.first { $0.id == "research" }?.generalName == nil)
        #expect(tree.sections.first { $0.id == ProjectsTree.ungroupedID }?.generalName == nil)
    }

    @Test("an archive or a revival made since the last recompute shows at once")
    func liveStatus() {
        let archived = ProjectEntry(key: "a", name: "A", status: .active, archivedOn: "2026-09-20", lastSeen: "2026-09-19")
        #expect(ProjectsTree.status(of: archived, today: Self.today) == .archived)
        // Evidence after the archive day revives it: the stored status stands.
        let since = ProjectEntry(key: "a", name: "A", status: .active, archivedOn: "2026-09-10", lastSeen: "2026-09-19")
        #expect(ProjectsTree.status(of: since, today: Self.today) == .active)
        // Revived today: one full day of evidence, so active until the recompute says otherwise.
        let revived = ProjectEntry(key: "a", name: "A", status: .archived, revivedOn: Self.today, lastSeen: "2026-05-01")
        #expect(ProjectsTree.status(of: revived, today: Self.today) == .active)
        // Undoing the revival puts `archivedOn` back and clears `revivedOn`.
        let undone = ProjectEntry(key: "a", name: "A", status: .archived, archivedOn: "2026-08-01", lastSeen: "2026-05-01")
        #expect(ProjectsTree.status(of: undone, today: Self.today) == .archived)
        #expect(ProjectsTree.status(of: ProjectEntry(key: "a", name: "A", status: .cooling), today: Self.today) == .cooling)
    }

    @Test("move offers every group but the current one; rules are the project's own")
    func destinationsAndRules() {
        var taxonomy = catalog()
        taxonomy.catalogRules = [
            CatalogRule(kind: .title, match: "launch", target: .project("daytrace"), createdBy: .user, createdAt: "x"),
            CatalogRule(kind: .keyword, match: "globex", target: .project("acme"), createdBy: .curator, createdAt: "x"),
        ]
        let daytrace = taxonomy.projectList.first { $0.key == "daytrace" }!
        #expect(!ProjectsTree.destinations(for: daytrace, in: taxonomy).map(\.key).contains("side"))
        #expect(ProjectsTree.destinations(for: daytrace, in: taxonomy).count == ProjectGroup.presets.count - 1)
        #expect(ProjectsTree.rules(for: "daytrace", in: taxonomy).map(\.match) == ["launch"])
    }

    // MARK: Change log

    private struct Fixture {
        let dir: URL
        let store: TaxonomyStore
        let editor: CatalogEditor
        func cleanUp() { try? FileManager.default.removeItem(at: dir) }
    }

    private func fixture() throws -> Fixture {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("worklens-projects-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try TaxonomyStore(dataDir: dir)
        var seeded = store.current
        seeded.projects = [
            ProjectEntry(key: "acme", name: "Acme", kind: .house, group: ProjectGroup.workKey),
            ProjectEntry(key: "daytrace", name: "Daytrace", aliases: ["worklens"], group: ProjectGroup.sideKey, status: .active),
            ProjectEntry(key: "dt video", name: "Daytrace video", status: .cooling),
        ]
        try store.save(seeded)
        let editor = CatalogEditor(db: try Database.inMemory(), taxonomy: store, timeZone: utc, now: { Self.now })
        return Fixture(dir: dir, store: store, editor: editor)
    }

    private func lines(_ f: Fixture) throws -> [CatalogChangeLine] {
        CatalogChangeLines.lines(try f.editor.changes(), names: .init(f.store.current), timeZone: utc, locale: gb)
    }

    @Test("every write reads as a sentence with names, newest first, with who made it")
    func wording() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try f.editor.apply(.createProject(ProjectEntry(key: "", name: "Paper", group: ProjectGroup.researchKey)), actor: .curator)
        try f.editor.apply(.rename(.project("daytrace"), to: "Daytrace app"), actor: .user)
        try f.editor.apply(.setGroup(project: "dt video", group: ProjectGroup.sideKey), actor: .agent("claude-code"))
        try f.editor.apply(.merge(source: "dt video", into: "daytrace"), actor: .user)
        try f.editor.apply(.archive(project: "paper"), actor: .learner)
        try f.editor.apply(.revive(project: "paper"), actor: .migration)
        try f.editor.apply(
            .addRule(CatalogRule(kind: .title, match: "Launch", target: .project("daytrace"), createdBy: .user, createdAt: "")),
            actor: .user
        )
        let aliases = f.store.current.projectList.first { $0.key == "daytrace" }?.aliases ?? []
        try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(aliases: aliases + ["dt"])), actor: .user)
        try f.editor.apply(.setGroup(project: "paper", group: nil), actor: .user)
        try f.editor.apply(.assign(from: Self.now.addingTimeInterval(-3_600), to: Self.now, project: "acme"), actor: .user)
        try f.editor.apply(.createGroup(ProjectGroup(key: "", name: "Clients", enabled: true)), actor: .user)

        let all = try lines(f)
        #expect(all.map(\.sentence) == [
            "Created the group Clients",
            "Filed 21 Sep, 13:13-14:13 under Acme",
            "Took Paper out of Research",
            "Added the alias “dt” to Daytrace app",
            "Added a rule for Daytrace app: Window title: launch",
            "Revived Paper",
            "Archived Paper",
            "Merged “Daytrace video” into Daytrace app",
            "Moved Daytrace video to Side projects",
            "Renamed “Daytrace” to Daytrace app",
            "Created Paper in Research",
        ])
        #expect(all.map(\.who) == [
            "You", "You", "You", "You", "You", "The move to groups", "Daytrace", "You", "claude-code", "You", "The curator",
        ])
        #expect(all.allSatisfy { $0.canUndo && !$0.undone })
        #expect(all.allSatisfy { !$0.sentence.contains("—") && !$0.sentence.contains("–") })
    }

    @Test("an undo line quotes what it undid, and the line it undid shows undone with no Undo")
    func undoLines() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let rename = try f.editor.apply(.rename(.project("daytrace"), to: "Daytrace app"), actor: .user)
        try f.editor.undo(rename.id, actor: .user)
        let all = try lines(f)
        #expect(all.count == 2)
        #expect(all[0].sentence == "Undid: Renamed “Daytrace” to Daytrace app")
        #expect(all[0].canUndo == false)
        #expect(all[1].undone && !all[1].canUndo)
        // Without the undone line in the page, the undo still reads as a sentence.
        let alone = CatalogChangeLines.lines(Array(try f.editor.changes().prefix(1)), names: .init(f.store.current), timeZone: utc, locale: gb)
        #expect(alone[0].sentence == "Undid an earlier change")
    }

    @Test("a line whose payload cannot be read falls back to the stored summary")
    func fallback() {
        let change = CatalogChange(id: 3, at: Self.now, actor: .user, action: .merge, summary: "Merged “x” into Y", before: "{", after: "{")
        #expect(CatalogChangeLines.lines([change], names: .init()).first?.sentence == "Merged “x” into Y")
    }

    @Test("who: you, Daytrace, the curator, an agent by its name, the move to groups")
    func who() {
        #expect(CatalogChangeLines.who(.user) == "You")
        #expect(CatalogChangeLines.who(.learner) == "Daytrace")
        #expect(CatalogChangeLines.who(.curator) == "The curator")
        #expect(CatalogChangeLines.who(.agent("Claude Desktop")) == "Claude Desktop")
        #expect(CatalogChangeLines.who(.migration) == "The move to groups")
    }

    @Test("when: the time today, the day this year, the day with its year before that")
    func when() {
        let today = CatalogChangeLines.when(Self.now.addingTimeInterval(-600), now: Self.now, timeZone: utc, locale: gb)
        #expect(today == "14:03")
        let earlier = CatalogChangeLines.when(Self.now.addingTimeInterval(-86_400 * 3), now: Self.now, timeZone: utc, locale: gb)
        #expect(earlier == "18 Sep")
        let lastYear = CatalogChangeLines.when(Self.now.addingTimeInterval(-86_400 * 400), now: Self.now, timeZone: utc, locale: gb)
        #expect(lastYear.hasSuffix("2025"))
    }

    // MARK: Aliases through the editor

    @Test("aliases are edited through the editor: one line each, a taken spelling refused")
    func aliases() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let added = try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(aliases: ["worklens", "dt"])), actor: .user)
        #expect(added.summary == "Added the alias “dt” to Daytrace")
        #expect(f.store.current.projectList.first { $0.key == "daytrace" }?.aliases == ["worklens", "dt"])
        let removed = try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(aliases: ["dt"])), actor: .user)
        #expect(removed.summary == "Removed the alias “worklens” from Daytrace")
        #expect(throws: CatalogEditorError.spellingTaken("Acme", owner: "acme")) {
            try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(aliases: ["dt", "Acme"])), actor: .user)
        }
        try f.editor.undo(removed.id, actor: .user)
        #expect(f.store.current.projectList.first { $0.key == "daytrace" }?.aliases == ["worklens", "dt"])
        // The name itself and repeats are dropped rather than stored.
        try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(aliases: ["Daytrace", "dt", "DT"])), actor: .user)
        #expect(f.store.current.projectList.first { $0.key == "daytrace" }?.aliases == ["dt"])
    }

    // MARK: Refusals

    @Test("every editor refusal reads as a sentence with names, never a key, an id or a command")
    func editorRefusals() {
        let names = ["acme": "Acme", "daytrace": "Daytrace", "work": "Work"]
        let errors: [CatalogEditorError] = [
            .unknownProject("acme"), .unknownGroup("work"), .unknownEntity("org:globex"), .unknownRule("title|x|project:acme|+"),
            .unknownChange(12), .keyTaken("daytrace"), .spellingTaken("dt", owner: "daytrace"), .emptyName,
            .cannotMergeIntoItself("acme"), .mergeWouldDropHouse("acme"), .neverMerge("acme", "daytrace"),
            .negativeRuleBlocks("daytrace"), .forgottenEntity("Globex"), .invalidRule("the match is empty"),
            .ruleTaken("title|x|project:acme|+"), .emptyRange, .alreadyUndone(12), .cannotUndoUndo(12),
            .changedSince(12), .invalidTaxonomy(["duplicate key acme"]),
        ]
        for error in errors {
            let sentence = ProjectsCopy.sentence(for: error, names: names)
            #expect(sentence != error.description, "\(error)")
            #expect(!sentence.contains("12") && !sentence.contains("|") && !sentence.contains("\""), "\(error)")
            #expect(!sentence.contains("`") && !sentence.contains("worklens"), "\(error)")
            #expect(!sentence.contains("—") && !sentence.contains("–"), "\(error)")
            #expect(sentence.first?.isUppercase == true || sentence.first == "“", "\(error)")
            #expect(sentence.hasSuffix("."), "\(error)")
        }
        #expect(ProjectsCopy.sentence(for: CatalogEditorError.neverMerge("acme", "daytrace"), names: names)
            == "Acme and Daytrace were kept apart before, so Daytrace does not merge them.")
        #expect(ProjectsCopy.fix(for: CatalogEditorError.spellingTaken("dt", owner: "daytrace")) == .show(projectKey: "daytrace"))
        #expect(ProjectsCopy.fix(for: CatalogEditorError.changedSince(3)) == nil)
        #expect(ProjectsCopy.sentence(for: TaxonomyError.invalidTaxonomy(["x"]), names: names).hasPrefix("Daytrace did not save"))
    }

    @Test("rule labels name the kind and the match, and say never for a negative rule")
    func ruleLabels() {
        let rule = CatalogRule(kind: .repo, match: "me/daytrace", target: .project("daytrace"), createdBy: .user, createdAt: "")
        #expect(CatalogChangeLines.ruleLabel(rule) == "Repository: me/daytrace")
        var never = rule
        never.negative = true
        #expect(CatalogChangeLines.ruleLabel(never) == "Never: Repository: me/daytrace")
        let stretch = CatalogRule(kind: .stretch, match: "a/b", target: .project("daytrace"), negative: true, createdBy: .user, createdAt: "")
        #expect(CatalogChangeLines.ruleLabel(stretch) == "Never: Stretch of time")
    }
}
