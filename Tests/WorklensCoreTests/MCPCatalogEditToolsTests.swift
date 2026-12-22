import Foundation
import Testing
@testable import WorklensCore

/// #52: the four catalog tools an agent uses to fix a catalog by hand: `rename` (with a new key),
/// `create_group`, `make_organisation` and `not_a_project`. Each is one undoable line under the
/// agent's name, with a dry run, and refuses in words.
private struct EditHarness {
    let dataDir: URL
    let db: Database
    let taxonomy: TaxonomyStore
    let server: MCPServer

    init(
        projects: [ProjectEntry], entities: [CatalogEntity] = [], rules: [CatalogRule] = [],
        neverMerge: [NeverMergePair] = []
    ) throws {
        dataDir = FileManager.default.temporaryDirectory.appendingPathComponent("worklens-mcp-edit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        var config = Config.defaults()
        config.dataDir = dataDir
        db = try Database.inMemory()
        taxonomy = try TaxonomyStore(dataDir: dataDir)
        var seeded = taxonomy.current
        seeded.projects = projects
        seeded.entities = entities.isEmpty ? nil : entities
        seeded.catalogRules = rules.isEmpty ? nil : rules
        seeded.neverMerge = neverMerge.isEmpty ? nil : neverMerge
        try taxonomy.save(seeded)
        let registry = WorklensMCPTools.registry(config: config, db: db, taxonomy: taxonomy, timeZone: .current)
        server = MCPServer(registry: registry, dataDir: dataDir)
        _ = try send(1, "initialize", #"{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"Claude Code","version":"1"}}"#)
    }

    func send(_ id: Int, _ method: String, _ params: String? = nil) throws -> JSONValue {
        var line = #"{"jsonrpc":"2.0","id":\#(id),"method":"\#(method)""#
        if let params { line += #","params":\#(params)"# }
        line += "}"
        let response = try #require(server.handle(line: line))
        return try JSONDecoder().decode(JSONValue.self, from: Data(response.utf8))
    }

    func call(_ name: String, _ arguments: String) throws -> (text: String, isError: Bool) {
        let response = try send(9, "tools/call", #"{"name":"\#(name)","arguments":\#(arguments)}"#)
        let result = try #require(response["result"])
        return (result["content"]?[0]?["text"]?.stringValue ?? "", result["isError"]?.boolValue ?? false)
    }

    /// The call, which must succeed, and the one line it wrote.
    func write(_ name: String, _ arguments: String) throws -> CatalogChange {
        let before = try lines().count
        let result = try call(name, arguments)
        #expect(!result.isError, "\(name) failed: \(result.text)")
        let log = try lines()
        #expect(log.count == before + 1, "\(name) should write exactly one line")
        let line = try #require(log.first)
        #expect(line.actor == .agent("Claude Code"))
        #expect(result.text.contains("call `undo` with change \(line.id)"))
        return line
    }

    func undo(_ id: Int64) throws {
        let result = try call("undo", #"{"change":\#(id)}"#)
        #expect(!result.isError, "undo failed: \(result.text)")
    }

    func lines() throws -> [CatalogChange] { try CatalogChangeStore(db).recent(limit: 50) }

    /// The sentence Settings › What changed shows for `line`.
    func sentence(_ line: CatalogChange) throws -> String? {
        CatalogChangeLines.lines(try lines(), names: .init(try file())).first { $0.id == line.id }?.sentence
    }

    /// The catalog as the editor last wrote it: the store's cache may be up to 30 s old.
    func file() throws -> Taxonomy { try Taxonomy.decode(Data(contentsOf: taxonomy.fileURL)) }
    func project(_ key: String) throws -> ProjectEntry? { try file().projectList.first { $0.key == key } }
}

private let stamp = "2026-12-01T00:00:00Z"

private func filedStretch(_ db: Database, under key: String, by actor: CatalogActor = .user) throws {
    _ = try ProjectAssignmentStore(db).insert(
        from: Date(timeIntervalSince1970: 1_790_000_000), to: Date(timeIntervalSince1970: 1_790_003_600),
        projectKey: key, createdAt: Date(timeIntervalSince1970: 1_790_010_000), createdBy: actor
    )
}

@Suite("MCP catalog edit tools (#52)")
struct MCPCatalogEditToolsTests {
    // MARK: rename with a new key

    private static let titleRule = CatalogRule(
        kind: .title, match: "daytrace", target: .project("worklens"), createdBy: .user, createdAt: stamp
    )
    private static let neverAgainStretch = CatalogRule(
        kind: .stretch, match: "2026-11-01T10:00:00Z/2026-11-01T11:00:00Z", target: .project("worklens"), negative: true,
        createdBy: .agent("Claude Code"), createdAt: stamp
    )

    private func worklensHarness() throws -> EditHarness {
        try EditHarness(
            projects: [
                ProjectEntry(
                    key: "worklens", name: "Daytrace", aliases: ["worklens", "Worklens"], rules: ProjectRules(repos: ["me/worklens"]),
                    group: ProjectGroup.sideKey, status: .active, lastSeen: "2026-12-01"
                ),
                ProjectEntry(key: "acme", name: "Acme", aliases: ["daytrace app"], group: ProjectGroup.workKey),
                ProjectEntry(key: "oldthing", name: "Old Thing", group: ProjectGroup.sideKey),
            ],
            rules: [Self.titleRule, Self.neverAgainStretch],
            neverMerge: [NeverMergePair("worklens", "oldthing", createdBy: .user, createdAt: stamp)]
        )
    }

    @Test("rename with a key: worklens becomes daytrace and every reference follows; undo puts it all back")
    func rekey() throws {
        let harness = try worklensHarness()
        let assignments = ProjectAssignmentStore(harness.db)
        try filedStretch(harness.db, under: "worklens")
        try RuleVoteStore(harness.db).record(ruleID: Self.titleRule.id, day: "2026-12-01", agreed: true)
        try RuleVoteStore(harness.db).record(ruleID: Self.titleRule.id, day: "2026-12-02", agreed: false)
        try AppStateStore(harness.db).setCodable(CuratorRunner.groupingDueKey, ["oldthing", "worklens"])
        let fileBefore = try harness.file()
        let rowsBefore = try assignments.all()

        // A dry run says what it would do and changes nothing.
        let dry = try harness.call("rename", #"{"project":"worklens","key":"daytrace","dry_run":true}"#)
        #expect(!dry.isError, "\(dry.text)")
        #expect(dry.text.contains("Changed the key of Daytrace to daytrace; worklens still finds it"))
        #expect(dry.text.contains("Nothing was saved"))
        #expect(try harness.lines().isEmpty)
        #expect(try harness.project("worklens") != nil)

        let line = try harness.write("rename", #"{"project":"worklens","key":"daytrace"}"#)
        #expect(line.action == .rename)
        #expect(line.summary == "Changed the key of Daytrace to daytrace; worklens still finds it")
        #expect(try harness.sentence(line) == line.summary)

        let after = try harness.file()
        #expect(after.projectList.first { $0.key == "worklens" } == nil)
        let moved = try #require(after.projectList.first { $0.key == "daytrace" })
        #expect(moved.name == "Daytrace")
        #expect(moved.group == ProjectGroup.sideKey)
        // One spelling, stored twice in two cases, is written once.
        #expect(moved.aliases == ["worklens"])
        #expect(moved.rules?.repos == ["me/worklens"])
        // The old key still finds it, which is how every stored describer answer, shipped output
        // and also-about ref that says worklens keeps counting under it.
        #expect(ProjectEntry.lookup(key: "worklens", in: after.projectList)?.key == "daytrace")
        #expect(after.catalogRuleList.allSatisfy { $0.target == .project("daytrace") })
        #expect(after.catalogRuleList.count == 2)
        let newTitleID = CatalogRule.id(kind: .title, match: "daytrace", target: .project("daytrace"), negative: false)
        #expect(after.catalogRuleList.contains { $0.id == newTitleID })
        #expect(after.neverMergeList.map { [$0.a, $0.b] } == [["daytrace", "oldthing"]])
        #expect(try assignments.all().map(\.projectKey) == ["daytrace"])
        let votes = try RuleVoteStore(harness.db).totals()
        #expect(votes[Self.titleRule.id] == nil)
        #expect(votes[newTitleID] == RuleVoteStore.Totals(agreed: 1, disagreed: 1))
        #expect(try AppStateStore(harness.db).getCodable(CuratorRunner.groupingDueKey) == ["oldthing", "daytrace"])

        // Undo puts back the key, the rules, the pair, the stretch, the votes and the list.
        try harness.undo(line.id)
        let undone = try harness.file()
        #expect(undone.projectList == fileBefore.projectList)
        #expect(undone.catalogRuleList == fileBefore.catalogRuleList)
        #expect(undone.neverMergeList == fileBefore.neverMergeList)
        #expect(try assignments.all().map(\.projectKey) == ["worklens"])
        #expect(try assignments.all().map(\.id) == rowsBefore.map(\.id))
        let votesBack = try RuleVoteStore(harness.db).totals()
        #expect(votesBack[Self.titleRule.id] == RuleVoteStore.Totals(agreed: 1, disagreed: 1))
        #expect(votesBack[newTitleID] == nil)
        #expect(try AppStateStore(harness.db).getCodable(CuratorRunner.groupingDueKey) == ["oldthing", "worklens"])
    }

    @Test("rename with a key and a name is one line; the old key joins the aliases when it was not one")
    func rekeyAndRename() throws {
        let harness = try EditHarness(projects: [ProjectEntry(key: "tt", name: "Timeline Thing", group: ProjectGroup.sideKey)])
        let line = try harness.write("rename", #"{"project":"tt","key":"atlas","name":"Atlas"}"#)
        #expect(line.summary == "Renamed \u{201C}Timeline Thing\u{201D} to Atlas and changed its key to atlas; tt still finds it")
        let moved = try #require(try harness.project("atlas"))
        #expect(moved.name == "Atlas")
        #expect(moved.aliases == ["Timeline Thing", "tt"])
        try harness.undo(line.id)
        #expect(try harness.project("tt")?.name == "Timeline Thing")
        #expect(try harness.project("atlas") == nil)
        // Whatever was described as atlas while the line stood still finds the project.
        #expect(ProjectEntry.lookup(key: "atlas", in: try harness.file().projectList)?.key == "tt")
    }

    @Test("undoing a key-only change keeps the new key as an alias, unless another project answers to it")
    func rekeyUndoKeepsNewKey() throws {
        let harness = try EditHarness(projects: [ProjectEntry(key: "proj x", name: "Proj X", group: ProjectGroup.sideKey)])
        let line = try harness.write("rename", #"{"project":"proj x","key":"px"}"#)
        try harness.undo(line.id)
        let restored = try #require(try harness.project("proj x"))
        #expect(restored.aliases == ["px"])
        #expect(ProjectEntry.lookup(key: "px", in: try harness.file().projectList)?.key == "proj x")
    }

    @Test("a new key that earlier lines left rules and pairs on takes them out in the same line, and undo puts them back")
    func rekeyClearsWhatTheNewKeyHeld() throws {
        // An undone create of "Daytrace" left its never-again rule; a stretch negative and a
        // never-merge pair were left on the key too. None may start applying to the moved project.
        let staleKeyword = CatalogRule(
            kind: .keyword, match: "daytrace", target: .project("daytrace"), negative: true,
            createdBy: .user, createdAt: stamp
        )
        let staleStretch = CatalogRule(
            kind: .stretch, match: Self.neverAgainStretch.match, target: .project("daytrace"), negative: true,
            createdBy: .curator, createdAt: stamp
        )
        let harness = try EditHarness(
            projects: [
                ProjectEntry(key: "worklens", name: "Daytrace", aliases: ["worklens", "Worklens"], group: ProjectGroup.sideKey),
                ProjectEntry(key: "acme", name: "Acme", group: ProjectGroup.workKey),
                ProjectEntry(key: "oldthing", name: "Old Thing", group: ProjectGroup.sideKey),
            ],
            rules: [Self.titleRule, Self.neverAgainStretch, staleKeyword, staleStretch],
            neverMerge: [
                NeverMergePair("worklens", "oldthing", createdBy: .user, createdAt: stamp),
                NeverMergePair("acme", "daytrace", createdBy: .user, createdAt: stamp),
            ]
        )
        let votes = RuleVoteStore(harness.db)
        try votes.record(ruleID: Self.neverAgainStretch.id, day: "2026-12-01", agreed: true)
        try votes.record(ruleID: staleStretch.id, day: "2026-12-01", agreed: false)
        try votes.record(ruleID: staleStretch.id, day: "2026-12-02", agreed: false)
        let fileBefore = try harness.file()

        let line = try harness.write("rename", #"{"project":"worklens","key":"daytrace"}"#)
        let after = try harness.file()
        #expect(!after.catalogRuleList.contains { $0.isNegative && $0.kind == .keyword })
        #expect(after.catalogRuleList.count == 2)
        #expect(after.catalogRuleList.allSatisfy { $0.target == .project("daytrace") })
        let moved = try #require(after.catalogRuleList.first { $0.kind == .stretch })
        #expect(moved.createdBy == .agent("Claude Code"))
        #expect(after.neverMergeList.map { [$0.a, $0.b] } == [["daytrace", "oldthing"]])
        // The moved rule's id is the stale one's: it carries its own votes, not the stale rule's.
        #expect(moved.id == staleStretch.id)
        #expect(try votes.totals()[moved.id] == RuleVoteStore.Totals(agreed: 1, disagreed: 0))

        try harness.undo(line.id)
        let undone = try harness.file()
        #expect(undone.catalogRuleList == fileBefore.catalogRuleList)
        #expect(undone.neverMergeList == fileBefore.neverMergeList)
        let back = try votes.totals()
        #expect(back[Self.neverAgainStretch.id] == RuleVoteStore.Totals(agreed: 1, disagreed: 0))
        #expect(back[staleStretch.id] == RuleVoteStore.Totals(agreed: 0, disagreed: 2))
    }

    @Test("rename without a key still renames a project, a group or an entity")
    func plainRename() throws {
        let harness = try EditHarness(
            projects: [ProjectEntry(key: "wl", name: "Worklens", group: ProjectGroup.sideKey)],
            entities: [CatalogEntity(key: "org:globex", kind: .organisation, name: "Globex")]
        )
        let project = try harness.write("rename", #"{"project":"wl","name":"Timeline Thing"}"#)
        #expect(try harness.project("wl")?.name == "Timeline Thing")
        let group = try harness.write("rename", #"{"group":"side","name":"Evenings"}"#)
        #expect(try harness.file().group(key: "side")?.name == "Evenings")
        let entity = try harness.write("rename", #"{"entity":"org:globex","name":"Globex Corp"}"#)
        #expect(try harness.file().entity(key: "org:globex")?.name == "Globex Corp")
        for id in [entity.id, group.id, project.id] { try harness.undo(id) }
        #expect(try harness.project("wl")?.name == "Worklens")
    }

    @Test("rename refuses a key another project has or answers to, an unusable key, and no name or key")
    func rekeyRefusals() throws {
        let harness = try worklensHarness()
        let taken = try harness.call("rename", #"{"project":"worklens","key":"acme"}"#)
        #expect(taken.isError)
        #expect(taken.text.contains(CatalogEditorError.keyTaken("acme").description))
        let spelling = try harness.call("rename", #"{"project":"worklens","key":"daytrace app"}"#)
        #expect(spelling.isError)
        #expect(spelling.text.contains("already names"))
        for bad in ["Daytrace", "day:trace", "me/daytrace", "a|b", "two  spaces"] {
            let result = try harness.call("rename", #"{"project":"worklens","key":"\#(bad)"}"#)
            #expect(result.isError, "\(bad) should be refused")
            #expect(result.text.contains("cannot be a project's key"), "\(bad): \(result.text)")
        }
        #expect(try harness.call("rename", #"{"project":"worklens"}"#).isError)
        #expect(try harness.call("rename", #"{"group":"side","key":"x"}"#).isError)
        #expect(try harness.lines().isEmpty)
        #expect(try harness.project("worklens") != nil)
    }

    @Test("an undo after a stretch was filed under the new key is refused, so that stretch is not lost")
    func rekeyUndoGuardsLaterTime() throws {
        let harness = try worklensHarness()
        let line = try harness.write("rename", #"{"project":"worklens","key":"daytrace"}"#)
        try filedStretch(harness.db, under: "daytrace")
        let refused = try harness.call("undo", #"{"change":\#(line.id)}"#)
        #expect(refused.isError)
        #expect(refused.text == CatalogEditorError.changedSince(line.id).description)
        #expect(try harness.project("daytrace") != nil)
    }

    @Test("the curator never changes a key, and never gets the agent-only tools")
    func curatorKeepsKeys() throws {
        let harness = try worklensHarness()
        let tools = CuratorTools(db: harness.db, taxonomy: harness.taxonomy, scope: .init(days: ["2026-12-01"]))
        let rekey = try tools.run(CuratorCall(.rename, CuratorArgs(project: "worklens", key: "daytrace")))
        #expect(!rekey.ok)
        for tool in [CuratorTool.makeOrganisation, .notAProject] {
            let result = try tools.run(CuratorCall(tool, CuratorArgs(project: "acme", isA: "app")))
            #expect(!result.ok)
        }
        #expect(try harness.lines().isEmpty)
        let offered = CuratorPrompt.schema["properties"]?["calls"]?["items"]?["properties"]?["tool"]?["enum"]?.arrayValue ?? []
        #expect(!offered.isEmpty)
        #expect(!offered.contains(.string("make_organisation")))
        #expect(!offered.contains(.string("not_a_project")))
        let reply = try CuratorReply.decode(#"{"calls":[{"tool":"not_a_project","args":{"project":"acme","is":"app"}}],"done":true}"#)
        #expect(reply.calls.isEmpty)
        #expect(reply.unknownTools == 1)
    }

    // MARK: create_group

    @Test("create_group: a group of one is one line for an agent, and undo takes the group and the move back")
    func createGroupOfOne() throws {
        let harness = try EditHarness(projects: [
            ProjectEntry(key: "dengue alert", name: "Dengue Alert", group: ProjectGroup.sideKey),
            ProjectEntry(key: "acme", name: "Acme", group: ProjectGroup.workKey),
        ])
        let dry = try harness.call("create_group", #"{"name":"Hackathons","projects":["Dengue Alert"],"dry_run":true}"#)
        #expect(!dry.isError, "\(dry.text)")
        #expect(dry.text.contains("Created group Hackathons with Dengue Alert"))
        #expect(try harness.lines().isEmpty)
        #expect(try harness.file().group(key: "hackathons") == nil)

        let line = try harness.write("create_group", #"{"name":"Hackathons","projects":["dengue alert"]}"#)
        #expect(line.action == .create)
        #expect(line.summary == "Created group Hackathons with Dengue Alert")
        // What changed says the whole line, so an undo there does not move Dengue Alert unseen.
        #expect(try harness.sentence(line) == line.summary)
        let group = try #require(try harness.file().group(key: "hackathons"))
        #expect(group.name == "Hackathons" && group.enabled)
        #expect(group.createdBy == .agent("Claude Code"))
        #expect(try harness.project("dengue alert")?.group == "hackathons")

        try harness.undo(line.id)
        #expect(try harness.file().group(key: "hackathons") == nil)
        #expect(try harness.project("dengue alert")?.group == ProjectGroup.sideKey)
    }

    @Test("create_group with several projects names them all in its one line")
    func createGroupOfThree() throws {
        let harness = try EditHarness(projects: [
            ProjectEntry(key: "a", name: "Alpha"), ProjectEntry(key: "b", name: "Bravo"), ProjectEntry(key: "c", name: "Charlie"),
        ])
        let line = try harness.write("create_group", #"{"name":"Hackathons","projects":["a","b","c"]}"#)
        #expect(line.summary == "Created group Hackathons with Alpha, Bravo and Charlie")
        #expect(try harness.file().projectList.allSatisfy { $0.group == "hackathons" })
    }

    @Test("create_group refuses no projects, an unknown one and a name another group has; the curator still needs 3")
    func createGroupRefusals() throws {
        let harness = try EditHarness(projects: [ProjectEntry(key: "dengue alert", name: "Dengue Alert")])
        #expect(try harness.call("create_group", #"{"name":"Hackathons","projects":[]}"#).isError)
        let unknown = try harness.call("create_group", #"{"name":"Hackathons","projects":["nope"]}"#)
        #expect(unknown.isError && unknown.text.contains("There is no project"))
        let taken = try harness.call("create_group", #"{"name":"Side projects","projects":["dengue alert"]}"#)
        #expect(taken.isError)
        #expect(try harness.lines().isEmpty)

        let curator = CuratorTools(db: harness.db, taxonomy: harness.taxonomy, scope: .init(days: ["2026-12-01"]))
        let result = try curator.run(CuratorCall(.createGroup, CuratorArgs(name: "Hackathons", projects: ["dengue alert"])))
        #expect(!result.ok && result.text.contains("3 or more"))
        #expect(CuratorTools.minimumGroupSize(for: .curator) == 3)
        #expect(CuratorTools.minimumGroupSize(for: .agent("x")) == 1)
    }

    // MARK: make_organisation

    @Test("make_organisation: unicamp becomes the organisation Unicamp with its spellings and rules, as one undoable line")
    func makeOrganisation() throws {
        let rule = CatalogRule(kind: .keyword, match: "unicamp", target: .project("unicamp"), createdBy: .curator, createdAt: stamp)
        let harness = try EditHarness(
            projects: [
                ProjectEntry(
                    key: "unicamp", name: "Unicamp",
                    aliases: ["Universidade Estadual de Campinas", "You are reading the Unicamp course page today."],
                    domains: ["unicamp.br"], group: ProjectGroup.studiesKey
                ),
                ProjectEntry(key: "acme", name: "Acme", group: ProjectGroup.workKey),
            ],
            rules: [rule]
        )
        let fileBefore = try harness.file()
        let dry = try harness.call("make_organisation", #"{"project":"Unicamp","dry_run":true}"#)
        #expect(!dry.isError, "\(dry.text)")
        #expect(try harness.lines().isEmpty)

        let line = try harness.write("make_organisation", #"{"project":"unicamp"}"#)
        #expect(line.summary == "Made Unicamp an organisation rather than a project, so meetings with it count as general time in Studies")
        #expect(try harness.sentence(line) == line.summary)
        let after = try harness.file()
        #expect(after.projectList.map(\.key) == ["acme"])
        let organisation = try #require(after.entity(key: "org:unicamp"))
        #expect(organisation.kind == .organisation)
        #expect(organisation.name == "Unicamp")
        #expect(organisation.spellings == ["Universidade Estadual de Campinas"])
        #expect(organisation.domains == ["unicamp.br"])
        #expect(organisation.createdBy == .agent("Claude Code"))
        // Its general time stays in the project's group.
        #expect(organisation.group == ProjectGroup.studiesKey)
        #expect(after.catalogRuleList.map(\.target) == [.entity("org:unicamp"), .project("unicamp")])
        let neverAgain = try #require(after.catalogRuleList.last)
        #expect(neverAgain.isNegative && neverAgain.kind == .keyword && neverAgain.match == "unicamp")
        #expect(neverAgain.createdBy == .agent("Claude Code"))
        // The curator cannot learn it back as a project; you still can.
        let editor = CatalogEditor(db: harness.db, taxonomy: harness.taxonomy)
        #expect(throws: CatalogEditorError.self) {
            try editor.apply(.createProject(ProjectEntry(key: "", name: "Unicamp")), actor: .curator)
        }
        #expect(try editor.apply(.createProject(ProjectEntry(key: "", name: "Unicamp")), actor: .user, dryRun: true).id == 0)

        try harness.undo(line.id)
        let undone = try harness.file()
        #expect(undone.projectList == fileBefore.projectList)
        #expect(undone.entityList.isEmpty)
        #expect(undone.catalogRuleList == fileBefore.catalogRuleList)
    }

    @Test("make_organisation joins an organisation that has the name, and without domains says time about it counts")
    func makeOrganisationJoinsExisting() throws {
        let harness = try EditHarness(
            projects: [
                ProjectEntry(key: "unicamp", name: "Unicamp", aliases: ["UNICAMP SP"], group: ProjectGroup.studiesKey),
                ProjectEntry(key: "mate", name: "MATE", group: ProjectGroup.sideKey),
            ],
            entities: [CatalogEntity(key: "org:unicamp", kind: .organisation, name: "Unicamp", domains: ["unicamp.br"])]
        )
        let line = try harness.write("make_organisation", #"{"project":"unicamp"}"#)
        #expect(line.summary == "Moved Unicamp from your projects to the organisation Unicamp, so time about it counts as general time in Work")
        #expect(try harness.file().entity(key: "org:unicamp")?.spellings == ["UNICAMP SP"])
        try harness.undo(line.id)
        #expect(try harness.file().entity(key: "org:unicamp")?.spellings == nil)
        #expect(try harness.project("unicamp") != nil)

        let bare = try harness.write("make_organisation", #"{"project":"mate"}"#)
        #expect(bare.summary == "Made MATE an organisation rather than a project, so time about it counts as general time in Side projects")
        #expect(try harness.file().entity(key: "org:mate")?.group == ProjectGroup.sideKey)
    }

    @Test("make_organisation refuses while time is filed under the project, for the house, and with repo rules")
    func makeOrganisationRefusals() throws {
        let harness = try EditHarness(projects: [
            ProjectEntry(key: "unicamp", name: "Unicamp", group: ProjectGroup.studiesKey),
            ProjectEntry(key: "firm", name: "Firm", kind: .house, group: ProjectGroup.workKey),
            ProjectEntry(key: "tool", name: "Tool", rules: ProjectRules(repos: ["me/tool"])),
        ])
        try filedStretch(harness.db, under: "unicamp")
        let filed = try harness.call("make_organisation", #"{"project":"unicamp"}"#)
        #expect(filed.isError)
        #expect(filed.text.contains("1 stretch is filed under unicamp, so it stays a project. Merge it into another project"))
        #expect(try harness.call("make_organisation", #"{"project":"firm"}"#).text.contains("your workplace"))
        let rules = try harness.call("make_organisation", #"{"project":"tool"}"#)
        #expect(rules.isError && rules.text.contains("repo or URL rules"))
        #expect(rules.text.contains("Ask the person to remove those rules in Daytrace first"))
        #expect(try harness.lines().isEmpty)
        #expect(try harness.file().entityList.isEmpty)
    }

    @Test("the migration's company step makes the same plan through the general one, and only for company entries")
    func migrationPlanUnchanged() throws {
        var taxonomy = try Taxonomy.decode(Data(TaxonomySeed.json.utf8))
        taxonomy.projects = [
            ProjectEntry(key: "company:globex.example", name: "Globex", aliases: ["GC"], kind: .company),
            ProjectEntry(key: "unicamp", name: "Unicamp"),
        ]
        let plans = CatalogMigration.organisationPlans(taxonomy)
        #expect(plans.keys == ["company:globex.example"])
        #expect(plans.operations == [.batch(
            [
                .createEntity(CatalogEntity(
                    key: "org:globex", kind: .organisation, name: "Globex", spellings: ["GC"], domains: ["globex.example"]
                )),
                .removeProject(key: "company:globex.example"),
            ],
            action: .create,
            summary: "Made Globex an organisation rather than a project, so meetings with it count as your Work group's general time"
        )])
    }

    // MARK: not_a_project

    @Test("not_a_project: claude code leaves as an app, with a never-again rule, as one undoable line")
    func notAProject() throws {
        let rule = CatalogRule(kind: .keyword, match: "claude", target: .project("claude code"), createdBy: .curator, createdAt: stamp)
        let harness = try EditHarness(
            projects: [
                ProjectEntry(key: "claude code", name: "Claude Code", group: ProjectGroup.sideKey),
                ProjectEntry(key: "acme", name: "Acme", group: ProjectGroup.workKey),
            ],
            rules: [rule]
        )
        let fileBefore = try harness.file()
        let dry = try harness.call("not_a_project", #"{"project":"Claude Code","is":"app","dry_run":true}"#)
        #expect(!dry.isError, "\(dry.text)")
        #expect(try harness.lines().isEmpty)

        let line = try harness.write("not_a_project", #"{"project":"claude code","is":"app"}"#)
        #expect(line.action == .remove)
        #expect(line.summary == "Took Claude Code out of your projects: it is an app, so its time shows as what you did in it")
        #expect(try harness.sentence(line) == line.summary)
        let after = try harness.file()
        #expect(after.projectList.map(\.key) == ["acme"])
        #expect(after.catalogRuleList.count == 1)
        let neverAgain = try #require(after.catalogRuleList.first)
        #expect(neverAgain.isNegative && neverAgain.kind == .keyword && neverAgain.match == "claude code")
        #expect(neverAgain.target == .project("claude code"))
        #expect(neverAgain.createdBy == .agent("Claude Code"))

        try harness.undo(line.id)
        let undone = try harness.file()
        #expect(undone.projectList == fileBefore.projectList)
        #expect(undone.catalogRuleList == fileBefore.catalogRuleList)

        let activity = try harness.write("not_a_project", #"{"project":"claude code","is":"activity"}"#)
        #expect(activity.summary.hasSuffix("it is something you do, so its time shows as an activity"))
    }

    @Test("not_a_project refuses without app or activity, while time is filed, and for the house")
    func notAProjectRefusals() throws {
        let harness = try EditHarness(projects: [
            ProjectEntry(key: "claude code", name: "Claude Code"),
            ProjectEntry(key: "firm", name: "Firm", kind: .house, group: ProjectGroup.workKey),
        ])
        #expect(try harness.call("not_a_project", #"{"project":"claude code"}"#).text.contains("an app or an activity"))
        #expect(try harness.call("not_a_project", #"{"project":"claude code","is":"tool"}"#).text.contains("an app or an activity"))
        #expect(try harness.call("not_a_project", #"{"project":"firm","is":"app"}"#).text.contains("your workplace"))
        try filedStretch(harness.db, under: "claude code", by: .curator)
        let filed = try harness.call("not_a_project", #"{"project":"claude code","is":"app"}"#)
        #expect(filed.isError && filed.text.contains("filed under claude code"))
        #expect(try harness.lines().isEmpty)
    }
}
