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

    private func section(_ id: String, _ tree: ProjectsTree) -> ProjectsTree.Section? {
        tree.sections.first { $0.id == id }
    }

    @Test("groups in catalog order, the workplace first, then by status and name; no group last")
    func grouping() {
        let tree = ProjectsTree.build(catalog(), today: Self.today)
        #expect(tree.sections.map(\.id) == ["work", "side", "research", ProjectsTree.ungroupedID])
        #expect(tree.sections[0].rows.map(\.id) == ["acme", "alpha", "zeta", "beta"])
        // A project in no group, or in a group the catalog no longer has, lands in the last section.
        #expect(Set(tree.sections[3].rows.map(\.id)) == ["loose", "lost"])
        #expect(tree.sections[3].group == nil)
        // A project never recomputed reads as active, as the screenshot model treats it.
        #expect(tree.sections[3].rows.first { $0.id == "lost" }?.status == .active)
    }

    @Test("dormant and archived projects wait apart from the rows a group counts, but never the workplace")
    func quietRows() {
        let tree = ProjectsTree.build(catalog(), today: Self.today)
        #expect(section("side", tree)?.rows.map(\.id) == ["daytrace"])
        #expect(section("side", tree)?.quiet.map(\.id) == ["old", "gone"])
        #expect(section("work", tree)?.rows.first?.id == "acme")
        #expect(section("work", tree)?.quiet.isEmpty == true)
        #expect(tree.section(holding: "gone")?.id == "side")
        #expect(tree.section(holding: "lost")?.id == ProjectsTree.ungroupedID)
        #expect(tree.section(holding: "nobody") == nil)
    }

    @Test("a group with only quiet projects still shows, counting none; one with no project does not")
    func onlyQuiet() {
        var taxonomy = catalog()
        taxonomy.projects = [ProjectEntry(key: "gone", name: "Gone", group: ProjectGroup.sideKey, status: .archived)]
        let tree = ProjectsTree.build(taxonomy, today: Self.today)
        #expect(tree.sections.map(\.id) == ["side"])
        #expect(tree.sections[0].rows.isEmpty)
        // The detail window's menu lists active and cooling projects only, so this group is not in it.
        #expect(MomentProjectMenu(tree).choices.count == 1)
    }

    @Test("the link at a group's foot counts the quiet projects and says which kind they are")
    func quietTitle() {
        func title(_ statuses: [ProjectStatus], unfolded: Bool = false) -> String? {
            let quiet = statuses.enumerated().map { index, status in
                ProjectsTree.Row(project: ProjectEntry(key: "p\(index)", name: "P\(index)"), status: status)
            }
            return ProjectsTree.Section(id: "s", group: nil, rows: [], quiet: quiet)
                .quietTitle(unfolded: unfolded, locale: Locale(identifier: "en_US"))
        }
        #expect(title([]) == nil)
        #expect(title([], unfolded: true) == nil)
        #expect(title([.dormant, .dormant, .dormant]) == "Show 3 dormant")
        #expect(title([.archived]) == "Show 1 archived")
        #expect(title([.dormant, .archived]) == "Show 2 dormant and archived")
        #expect(title([.dormant], unfolded: true) == "Hide dormant")
        #expect(title([.archived], unfolded: true) == "Hide archived")
        #expect(title([.dormant, .archived], unfolded: true) == "Hide dormant and archived")
    }

    // MARK: Find

    private func findable() -> ProjectsTree {
        var taxonomy = catalog()
        taxonomy.groups = [ProjectGroup(key: "work", name: "Work", enabled: true), ProjectGroup(key: "home", name: "Home", enabled: true)]
        taxonomy.projects = [
            ProjectEntry(key: "billing", name: "Billing API", aliases: ["invoices", "Faturação"], group: "work", status: .active),
            ProjectEntry(key: "atlas", name: "Atlas", group: "work", status: .active),
            ProjectEntry(key: "bills", name: "Old bills", group: "home", status: .archived),
            ProjectEntry(key: "garden", name: "Garden", group: "home", status: .active),
            ProjectEntry(key: "homework", name: "Homework", status: .active),
        ]
        return ProjectsTree.build(taxonomy, today: Self.today)
    }

    @Test("find matches names under their groups, dormant and archived included, whatever the case")
    func findByName() {
        let found = findable().finding("  BILL ")
        #expect(found.map(\.id) == ["work", "home"])
        #expect(found.map { $0.rows.map(\.id) } == [["billing"], ["bills"]])
        #expect(found[0].rows[0].name == [MomentHit.Piece("Bill", matches: true), MomentHit.Piece("ing API")])
        #expect(found[1].rows[0].name == [
            MomentHit.Piece("Old "), MomentHit.Piece("bill", matches: true), MomentHit.Piece("s"),
        ])
        #expect(found[0].rows[0].aliases.isEmpty)
        #expect(found[0].name == [MomentHit.Piece("Work")])
    }

    @Test("find reads aliases, accents aside, and says which one matched")
    func findByAlias() {
        let found = findable().finding("faturacao")
        #expect(found.flatMap { $0.rows.map(\.id) } == ["billing"])
        #expect(found[0].rows[0].aliases == ["Faturação"])
        #expect(found[0].rows[0].name == [MomentHit.Piece("Billing API")])
    }

    @Test("a group's name shows the whole group, and other groups only their own matches")
    func findByGroup() {
        let found = findable().finding("home")
        #expect(found.map(\.id) == ["home", ProjectsTree.ungroupedID])
        #expect(found[0].rows.map(\.id) == ["garden", "bills"])
        #expect(found[0].name == [MomentHit.Piece("Home", matches: true)])
        #expect(found[1].rows.map(\.id) == ["homework"])
    }

    @Test("nothing typed and nothing matching both find nothing")
    func findNothing() {
        #expect(findable().finding("  ").isEmpty)
        #expect(findable().finding("zzz").isEmpty)
        #expect(ProjectsTree.pieces("Atlas", finding: "") == [MomentHit.Piece("Atlas")])
    }

    @Test("the letters are marked whatever spaces surround what is typed")
    func piecesTrim() {
        let marked = [MomentHit.Piece("Acme", matches: true), MomentHit.Piece(" Corp")]
        #expect(ProjectsTree.pieces("Acme Corp", finding: "acme") == marked)
        #expect(ProjectsTree.pieces("Acme Corp", finding: " acme ") == marked)
        #expect(ProjectsTree.pieces("Acme Corp", finding: "  ") == [MomentHit.Piece("Acme Corp")])
    }

    @Test("a new project goes in the open group, or in the only one found")
    func inView() {
        let tree = findable()
        #expect(tree.inView(open: "home")?.id == "home")
        #expect(tree.inView(open: nil) == nil)
        #expect(tree.inView(open: "home", finding: "billing")?.id == "work")
        #expect(tree.inView(open: "home", finding: "bill") == nil)
        #expect(tree.inView(open: "home", finding: "zzz") == nil)
    }

    @Test("a row is drawn in the open group, when unfolded if it is quiet, or when it is found")
    func shows() throws {
        let tree = ProjectsTree.build(catalog(), today: Self.today)
        let section = try #require(tree.sections.first { !$0.rows.isEmpty && !$0.quiet.isEmpty })
        let (row, quiet) = (section.rows[0], section.quiet[0])
        #expect(tree.shows(row.id, open: section.id, unfolded: []))
        #expect(!tree.shows(row.id, open: nil, unfolded: [section.id]))
        #expect(!tree.shows(row.id, open: "elsewhere", unfolded: []))
        #expect(!tree.shows(quiet.id, open: section.id, unfolded: []))
        #expect(tree.shows(quiet.id, open: section.id, unfolded: [section.id]))
        // Finding, only what matches counts, open or not.
        #expect(tree.shows(quiet.id, open: nil, unfolded: [], finding: quiet.project.name))
        #expect(!tree.shows(row.id, open: section.id, unfolded: [], finding: "nothing like it"))
        #expect(!tree.shows("no-such-key", open: section.id, unfolded: [section.id]))
    }

    @Test("an undo names the one project it brought back or changed")
    func touched() {
        let whole = catalog()
        var without = whole
        without.projects = whole.projectList.filter { $0.key != "alpha" }
        #expect(ProjectsTree.touched(from: without, to: whole) == "alpha")
        #expect(ProjectsTree.touched(from: whole, to: without) == nil)
        #expect(ProjectsTree.touched(from: whole, to: whole) == nil)
        var moved = whole
        moved.projects = whole.projectList.map { entry in
            var entry = entry
            if entry.key == "beta" { entry.group = ProjectGroup.sideKey }
            return entry
        }
        #expect(ProjectsTree.touched(from: moved, to: whole) == "beta")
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
        try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(addAliases: ["dt"])), actor: .user)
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

    @Test("a new group and the move into it are one line and one undo")
    func newGroupLine() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let project = try #require(f.store.current.projectList.first { $0.key == "dt video" })
        guard case let .create(operation, name) = ProjectNaming.newGroup("  Films ", for: project, in: f.store.current) else {
            Issue.record("expected a new group")
            return
        }
        #expect(name == "Films")
        let result = try f.editor.apply(operation, actor: .user)
        #expect(f.store.current.groupList.contains { $0.name == "Films" })
        #expect(f.store.current.projectList.first { $0.key == "dt video" }?.group == ProjectEntry.fold("Films"))
        #expect(try lines(f).map(\.sentence) == ["Moved Daytrace video to Films, a new group"])
        #expect(try f.editor.changeCount() == 1)
        try f.editor.undo(result.id, actor: .user)
        #expect(!f.store.current.groupList.contains { $0.name == "Films" })
        #expect(f.store.current.projectList.first { $0.key == "dt video" }?.group == nil)
    }

    @Test("New group with the name of a group there is moves to it, and the project's own does nothing")
    func newGroupThatExists() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let taxonomy = f.store.current
        let project = try #require(taxonomy.projectList.first { $0.key == "daytrace" })
        let own = try #require(taxonomy.groupList.first { $0.key == ProjectGroup.sideKey })
        let other = try #require(taxonomy.groupList.first { $0.key != ProjectGroup.sideKey })
        #expect(ProjectNaming.newGroup("   ", for: project, in: taxonomy) == .empty)
        #expect(ProjectNaming.newGroup(own.name.uppercased(), for: project, in: taxonomy) == .already)
        #expect(ProjectNaming.newGroup(other.name, for: project, in: taxonomy) == .move(other))
    }

    @Test("a name typed over another is saved, left alone, or refused with whose it is")
    func typedNames() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let taxonomy = f.store.current
        #expect(ProjectNaming.project("acme", typed: " Acme ", in: taxonomy) == .same)
        #expect(ProjectNaming.project("acme", typed: " ", in: taxonomy) == .empty)
        #expect(ProjectNaming.project("acme", typed: "ACME", in: taxonomy) == .save("ACME"))
        #expect(ProjectNaming.project("acme", typed: "Worklens", in: taxonomy) == .taken(by: "daytrace"))
        let groups = taxonomy.groupList
        #expect(ProjectNaming.group(groups[0].key, typed: groups[1].name, in: taxonomy) == .taken(by: groups[1].key))
        #expect(ProjectNaming.group(groups[0].key, typed: "Films", in: taxonomy) == .save("Films"))
    }

    @Test("changes are grouped by day, with the year only on another year's days")
    func changeDays() {
        func line(_ id: Int64, _ daysAgo: Double) -> CatalogChangeLine {
            CatalogChangeLine(
                id: id, sentence: "x", who: "You", at: Self.now.addingTimeInterval(-daysAgo * 86_400), undone: false, canUndo: true)
        }
        let days = CatalogChangeLines.days(
            [line(5, 0), line(4, 0), line(3, 1), line(2, 5), line(1, 400)], now: Self.now, timeZone: utc, locale: gb)
        #expect(days.map { $0.lines.map(\.id) } == [[5, 4], [3], [2], [1]])
        #expect(days.prefix(2).map(\.title) == ["Today", "Yesterday"])
        #expect(!days[2].title.contains("202"))
        #expect(days[3].title.contains("202"))
        #expect(CatalogChangeLines.total(1, locale: gb) == "1 change")
        #expect(CatalogChangeLines.total(1200, locale: gb) == "1,200 changes")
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
        // An agent cannot pass for one of the reserved actors.
        for name in ["You", "you!", "Daytrace.", "The  Curator", "curator", "Migration", "The move to groups", "---"] {
            #expect(CatalogChangeLines.who(.agent(name)) == "An agent")
        }
        #expect(CatalogChangeLines.who(.migration) == "The move to groups")
        // A nameless agent is stored as `agent:unknown`; that placeholder is never shown.
        #expect(CatalogChangeLines.who(.agent("")) == "An agent")
        #expect(CatalogChangeLines.who(.agent("  ")) == "An agent")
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

    @Test("aliases are edited through the editor as changes: one line each, a taken spelling refused")
    func aliases() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let added = try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(addAliases: ["dt"])), actor: .user)
        #expect(added.summary == "Added the alias “dt” to Daytrace")
        #expect(f.store.current.projectList.first { $0.key == "daytrace" }?.aliases == ["worklens", "dt"])
        let removed = try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(removeAliases: ["Worklens"])), actor: .user)
        #expect(removed.summary == "Removed the alias “worklens” from Daytrace")
        #expect(throws: CatalogEditorError.spellingTaken("Acme", owner: "acme")) {
            try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(addAliases: ["Acme"])), actor: .user)
        }
        try f.editor.undo(removed.id, actor: .user)
        #expect(f.store.current.projectList.first { $0.key == "daytrace" }?.aliases == ["worklens", "dt"])
        // The name itself and an alias it already has change nothing, so no line is written.
        let same = try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(addAliases: ["Daytrace", "DT"])), actor: .user)
        #expect(same.id == 0)
        #expect(f.store.current.projectList.first { $0.key == "daytrace" }?.aliases == ["worklens", "dt"])
    }

    @Test("an alias another writer added after Settings read the list survives your alias edits")
    func aliasesKeepOtherWriters() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        // Settings read the row with ["worklens"]; then the curator adds one.
        try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(addAliases: ["dtrace"])), actor: .curator)
        try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(addAliases: ["dt"])), actor: .user)
        try f.editor.apply(.updateProject(key: "daytrace", ProjectPatch(removeAliases: ["worklens"])), actor: .user)
        #expect(f.store.current.projectList.first { $0.key == "daytrace" }?.aliases == ["dtrace", "dt"])
    }

    // MARK: Create, undo, create again

    @Test("a project you add, undo and add again comes back; the curator stays blocked")
    func createUndoCreate() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let entry = ProjectEntry(key: "", name: "Acme Web", group: ProjectGroup.workKey)
        let first = try f.editor.apply(.createProject(entry), actor: .user)
        try f.editor.undo(first.id, actor: .user)
        // The undo wrote the never-again rule, which keeps the curator from bringing it back.
        #expect(f.store.current.catalogRuleList.contains { $0.isNegative && $0.target == .project("acme web") })
        #expect(throws: CatalogEditorError.negativeRuleBlocks("acme web")) {
            try f.editor.apply(.createProject(entry), actor: .curator)
        }
        // You adding it lifts the rule, in the same line.
        let again = try f.editor.apply(.createProject(entry), actor: .user)
        #expect(f.store.current.projectList.contains { $0.key == "acme web" })
        #expect(!f.store.current.catalogRuleList.contains { $0.target == .project("acme web") })
        // Undoing that puts the rule back with the project gone, and adding it once more works.
        try f.editor.undo(again.id, actor: .user)
        #expect(f.store.current.catalogRuleList.filter { $0.target == .project("acme web") }.count == 1)
        try f.editor.apply(.createProject(entry), actor: .user)
        #expect(f.store.current.projectList.contains { $0.key == "acme web" })
    }

    @Test("a blocked name with no project left to name reads without a key")
    func negativeRuleSentence() {
        let sentence = ProjectsCopy.sentence(for: CatalogEditorError.negativeRuleBlocks("acme web"), names: ["acme": "Acme"])
        #expect(sentence == "That project was taken back before, so Daytrace does not bring it back under that name.")
        #expect(ProjectsCopy.sentence(for: CatalogEditorError.negativeRuleBlocks("acme"), names: ["acme": "Acme"])
            == "Acme was taken back before, so Daytrace does not bring it back under that name.")
    }

    // MARK: Delete

    @Test("delete takes the project and its rules out, reads as a line, and Undo puts it back where it was")
    func forgetProject() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try f.editor.apply(
            .addRule(CatalogRule(kind: .title, match: "launch", target: .project("dt video"), createdBy: .user, createdAt: "")),
            actor: .user
        )
        let before = f.store.current.projectList.map(\.key)
        let forget = try f.editor.apply(.forgetProject(key: "dt video"), actor: .user)
        #expect(forget.action == .forget)
        #expect(!f.store.current.projectList.contains { $0.key == "dt video" })
        #expect(!f.store.current.catalogRuleList.contains { $0.target == .project("dt video") })
        #expect(try lines(f).first?.sentence == "Removed Daytrace video")
        try f.editor.undo(forget.id, actor: .user)
        #expect(f.store.current.projectList.map(\.key) == before)
        #expect(f.store.current.catalogRuleList.contains { $0.target == .project("dt video") })
        // Delete is a correction, not a block list: the learner may find it again.
        try f.editor.apply(.forgetProject(key: "dt video"), actor: .user)
        try f.editor.apply(.createProject(ProjectEntry(key: "dt video", name: "Daytrace video")), actor: .learner)
    }

    @Test("deleting a company entry ignores its domain, and Undo takes that back too")
    func forgetCompany() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try f.editor.apply(.createProject(ProjectEntry(key: "company:globex.com", name: "Globex")), actor: .learner)
        let forget = try f.editor.apply(.forgetProject(key: "company:globex.com"), actor: .user)
        #expect(f.store.current.ignoredDomains == ["globex.com"])
        try f.editor.undo(forget.id, actor: .user)
        #expect(f.store.current.ignoredDomains == nil)
        #expect(f.store.current.projectList.contains { $0.key == "company:globex.com" })
    }

    @Test("delete is refused while stretches are filed under the project, and offers Merge into")
    func forgetRefusedWithStretches() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try f.editor.apply(.assign(from: Self.now.addingTimeInterval(-3_600), to: Self.now, project: "dt video"), actor: .user)
        let error = #expect(throws: CatalogEditorError.self) {
            try f.editor.apply(.forgetProject(key: "dt video"), actor: .user)
        }
        #expect(error == .stretchesFiled("dt video", 1))
        #expect(f.store.current.projectList.contains { $0.key == "dt video" })
        #expect(ProjectsCopy.fix(for: CatalogEditorError.stretchesFiled("dt video", 1)) == .mergeInto)
        #expect(ProjectsCopy.sentence(for: CatalogEditorError.stretchesFiled("dt video", 1), names: ["dt video": "Daytrace video"])
            == "You filed 1 stretch of your timeline under Daytrace video by hand. Merge Daytrace video into another project to keep it; it goes away with the merge.")
    }

    @Test("an alias a project already goes by is answered in a sentence; so is an edit that changes nothing")
    func nothingChangedCopy() {
        #expect(ProjectsCopy.alreadyGoesBy(project: "Daytrace", alias: "dt") == "Daytrace already goes by “dt”.")
        #expect(!ProjectsCopy.nothingChanged.contains("—") && ProjectsCopy.nothingChanged.hasSuffix("."))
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
            .changedSince(12), .invalidTaxonomy(["duplicate key acme"]), .stretchesFiled("acme", 3),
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
