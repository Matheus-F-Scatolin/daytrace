import Foundation
import Testing
@testable import WorklensCore

/// #52: the catalog over MCP. Reads that keep dormant and archived projects out of the way by
/// default, the project briefs as resources, and writes any agent may make, each one a line of the
/// change log under the agent's name that `undo` takes back.
private struct CatalogHarness {
    let dataDir: URL
    let db: Database
    let taxonomy: TaxonomyStore
    let registry: MCPToolRegistry
    let server: MCPServer
    let timeZone: TimeZone

    init(projects: [ProjectEntry], entities: [CatalogEntity] = [], rules: [CatalogRule] = [], timeZone: TimeZone = .current) throws {
        self.timeZone = timeZone
        dataDir = FileManager.default.temporaryDirectory.appendingPathComponent("worklens-mcp-catalog-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        var config = Config.defaults()
        config.dataDir = dataDir
        db = try Database.inMemory()
        taxonomy = try TaxonomyStore(dataDir: dataDir)
        var seeded = taxonomy.current
        seeded.projects = projects
        seeded.entities = entities.isEmpty ? nil : entities
        seeded.catalogRules = rules.isEmpty ? nil : rules
        try taxonomy.save(seeded)
        registry = WorklensMCPTools.registry(config: config, db: db, taxonomy: taxonomy, timeZone: timeZone)
        server = MCPServer(registry: registry, dataDir: dataDir)
    }

    /// One JSON-RPC exchange through the server, decoded.
    func send(_ id: Int, _ method: String, _ params: String? = nil) throws -> JSONValue {
        var line = #"{"jsonrpc":"2.0","id":\#(id),"method":"\#(method)""#
        if let params { line += #","params":\#(params)"# }
        line += "}"
        let response = try #require(server.handle(line: line))
        return try JSONDecoder().decode(JSONValue.self, from: Data(response.utf8))
    }

    func initialize(client: String) throws {
        _ = try send(1, "initialize", #"{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"\#(client)","version":"1"}}"#)
    }

    /// A `tools/call` through the server: the result's text and whether it was an error.
    func call(_ name: String, _ arguments: String = "{}") throws -> (text: String, isError: Bool) {
        let response = try send(9, "tools/call", #"{"name":"\#(name)","arguments":\#(arguments)}"#)
        let result = try #require(response["result"])
        return (result["content"]?[0]?["text"]?.stringValue ?? "", result["isError"]?.boolValue ?? false)
    }

    func json(_ name: String, _ arguments: String = "{}") throws -> JSONValue {
        let (text, isError) = try call(name, arguments)
        #expect(!isError, "\(name) failed: \(text)")
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    /// One described screenshot a minute from `start`, for `minutes`, under one screen block.
    /// `details` is the describer's JSON (a `project_key`, or `project_none`).
    func frames(from start: Date, minutes: Int, details: String? = nil) throws {
        try ActivityBlockStore(db).upsert(ActivityBlock(
            day: DayBoundaries.dayString(start, timeZone: timeZone), startAt: start,
            endAt: start.addingTimeInterval(Double(minutes) * 60), appKey: "textedit",
            taskKey: "writing", captureCount: minutes, source: .screen
        ))
        for minute in 0..<minutes {
            let capture = Capture(
                capturedAt: start.addingTimeInterval(Double(minute) * 60), imagePath: "screenshots/x.jpg",
                appBundleId: "com.apple.TextEdit", appName: "TextEdit", windowTitle: "Draft",
                intervalSeconds: 60, describeStatus: .described
            )
            try CaptureStore(db).insert(capture)
            try DescriptionStore(db).insert(Description(
                captureId: capture.id, provider: "fake", model: "fake", appKey: "textedit", taskKey: "writing",
                summaryMd: "Edits a draft.", detailsJson: details
            ))
        }
    }

    func project(_ key: String) -> ProjectEntry? {
        // The file, as the editor wrote it: the store's cache may be up to 30 s old.
        let data = try? Data(contentsOf: taxonomy.fileURL)
        return data.flatMap { try? Taxonomy.decode($0) }?.projectList.first { $0.key == key }
    }
}

private let catalog: [ProjectEntry] = [
    ProjectEntry(key: "firm", name: "Firm", kind: .house, group: ProjectGroup.workKey, status: .active),
    ProjectEntry(key: "acme", name: "Acme Corp", kind: .company, group: ProjectGroup.workKey, status: .active, heat: 2.5),
    ProjectEntry(
        key: "daytrace", name: "Daytrace", group: ProjectGroup.sideKey, status: .cooling,
        about: "Your screen timeline app.", lastSeen: "2026-12-01"
    ),
    ProjectEntry(key: "standup", name: "Team standup", group: ProjectGroup.workKey, status: .dormant, recurring: true),
    ProjectEntry(key: "oldthing", name: "Old Thing", group: ProjectGroup.sideKey, status: .dormant),
    ProjectEntry(key: "legacy", name: "Legacy Deck", status: .archived, archivedOn: "2026-10-01"),
]

@Suite("MCP catalog tools (#52)")
struct MCPCatalogToolsTests {
    @Test("the tool list: every read is read-only, every write says it writes and takes dry_run")
    func declared() throws {
        let harness = try CatalogHarness(projects: catalog)
        let writes = [
            "create_project", "revive", "archive", "merge", "rename", "set_group", "create_group", "make_organisation",
            "not_a_project", "add_rule", "assign", "undo",
        ]
        for name in writes {
            let tool = try #require(harness.registry.tool(named: name))
            #expect(tool.annotations == .write)
            #expect(tool.description.contains("Settings, What changed"))
            if name != "undo" { #expect(tool.inputSchema["properties"]?["dry_run"] != nil) }
        }
        for tool in harness.registry.tools where !writes.contains(tool.name) {
            #expect(tool.annotations == .read, "\(tool.name) should be a read")
        }
        let list = try harness.send(2, "tools/list")
        let entry = try #require(list["result"]?["tools"]?.arrayValue?.first { $0["name"]?.stringValue == "archive" })
        #expect(entry["annotations"]?["readOnlyHint"]?.boolValue == false)
        #expect(entry["annotations"]?["destructiveHint"]?.boolValue == false)
    }

    @Test("a write is logged under the agent's name from initialize, and undo takes it back")
    func writeLogsAndUndoes() throws {
        let harness = try CatalogHarness(projects: catalog)
        try harness.initialize(client: "Claude Code")
        #expect(harness.server.clientName == "Claude Code")

        // A dry run writes nothing.
        let dry = try harness.call("archive", #"{"project":"Acme Corp","dry_run":true}"#)
        #expect(!dry.isError, "\(dry.text)")
        #expect(dry.text.contains("Nothing was saved"))
        #expect(try CatalogChangeStore(harness.db).recent(limit: 10).isEmpty)
        #expect(harness.project("acme")?.archivedOn == nil)

        let done = try harness.call("archive", #"{"project":"acme"}"#)
        #expect(!done.isError, "\(done.text)")
        #expect(harness.project("acme")?.archivedOn != nil)
        let line = try #require(try CatalogChangeStore(harness.db).recent(limit: 10).first)
        #expect(line.actor == .agent("Claude Code"))
        #expect(line.action == .archive)
        #expect(done.text.contains("call `undo` with change \(line.id)"))

        // `changes` shows the line with the agent's name and that it can be undone.
        let changes = try #require(try harness.json("changes").arrayValue)
        #expect(changes.first?["actor"]?.stringValue == "agent:Claude Code")
        #expect(changes.first?["can_undo"]?.boolValue == true)

        let undone = try harness.call("undo", #"{"change":\#(line.id)}"#)
        #expect(!undone.isError, "\(undone.text)")
        #expect(harness.project("acme")?.archivedOn == nil)
        let log = try CatalogChangeStore(harness.db).recent(limit: 10)
        #expect(log.first?.action == .undo)
        #expect(log.first?.actor == .agent("Claude Code"))
        #expect(log.first?.undoes == line.id)

        // The editor's refusals come back as tool errors: twice, and an undo itself.
        let again = try harness.call("undo", #"{"change":\#(line.id)}"#)
        #expect(again.isError)
        #expect(again.text == CatalogEditorError.alreadyUndone(line.id).description)
        let undoOfUndo = try harness.call("undo", #"{"change":\#(log[0].id)}"#)
        #expect(undoOfUndo.isError)
        #expect(try harness.call("undo", #"{"change":999}"#).isError)
    }

    @Test("undo refuses a line you made yourself; changes says it cannot be undone there")
    func undoRefusesUserLines() throws {
        let harness = try CatalogHarness(projects: catalog)
        try harness.initialize(client: "Claude Code")
        let editor = CatalogEditor(db: harness.db, taxonomy: harness.taxonomy, timeZone: harness.timeZone)
        let line = try editor.apply(.archive(project: "acme"), actor: .user)
        #expect(harness.project("acme")?.archivedOn != nil)

        let changes = try #require(try harness.json("changes").arrayValue)
        #expect(changes.first?["actor"]?.stringValue == "user")
        #expect(changes.first?["can_undo"]?.boolValue == false)

        let refused = try harness.call("undo", #"{"change":\#(line.id)}"#)
        #expect(refused.isError)
        #expect(refused.text == WorklensMCPTools.userLineRefusal(line.id))
        #expect(harness.project("acme")?.archivedOn != nil)
        #expect(try CatalogChangeStore(harness.db).recent(limit: 10).count == 1)
    }

    @Test("a client name with line breaks, tabs or bidi overrides is cleaned before it reaches the change log")
    func clientNameCleaned() throws {
        let harness = try CatalogHarness(projects: catalog)
        try harness.initialize(client: #"evil\nuser\u202e\t  x\u200b"#)
        #expect(harness.server.clientName == "evil user x")
        #expect(!(try harness.call("set_group", #"{"project":"daytrace","group":"work"}"#).isError))
        let line = try #require(try CatalogChangeStore(harness.db).recent(limit: 1).first)
        #expect(line.actor.rawValue == "agent:evil user x")

        #expect(CatalogActor.agent("a\u{0}b\u{2066}c\r\nd").rawValue == "agent:a b c d")
        #expect(CatalogActor.agent("\u{202E}\n ").rawValue == "agent:unknown")
        #expect(CatalogActor.agent(String(repeating: "x", count: 100)).agentName?.count == CatalogActor.agentNameLimit)
        #expect(CatalogActor.agent("Claude Code").rawValue == "agent:Claude Code")
    }

    @Test("set_group, add_rule, revive and merge write lines as the agent; a client with no name is agent:unknown")
    func otherWrites() throws {
        let harness = try CatalogHarness(projects: catalog)
        // No initialize: the call still goes through, as agent:unknown.
        #expect(!(try harness.call("set_group", #"{"project":"daytrace","group":"work"}"#).isError))
        #expect(harness.project("daytrace")?.group == ProjectGroup.workKey)
        #expect(!(try harness.call("add_rule", #"{"rule_kind":"repo","match":"me/daytrace","project":"daytrace"}"#).isError))
        #expect(!(try harness.call("revive", #"{"project":"legacy"}"#).isError))
        #expect(!(try harness.call("merge", #"{"project":"oldthing","into":"daytrace"}"#).isError))
        #expect(harness.project("oldthing") == nil)
        let log = try CatalogChangeStore(harness.db).recent(limit: 10)
        #expect(log.map(\.action) == [.merge, .revive, .addRule, .setGroup])
        #expect(log.allSatisfy { $0.actor == .agent("unknown") })
        // An unknown project is refused in the editor's words.
        let unknown = try harness.call("archive", #"{"project":"Nope"}"#)
        #expect(unknown.isError)
        #expect(unknown.text.contains("There is no project"))
    }

    @Test("create_project meets the curator's bar: an entity anchor passes, nothing at all is refused")
    func createProjectBar() throws {
        let harness = try CatalogHarness(
            projects: catalog,
            entities: [CatalogEntity(key: "org:globex", kind: .organisation, name: "Globex")]
        )
        try harness.initialize(client: "Codex")
        let refused = try harness.call("create_project", #"{"name":"Initech Migration"}"#)
        #expect(refused.isError)
        #expect(refused.text.contains("below the bar"))
        let generic = try harness.call("create_project", #"{"name":"Meetings","entity":"org:globex"}"#)
        #expect(generic.isError)

        let created = try harness.call("create_project", #"{"name":"Globex","entity":"org:globex","group":"work"}"#)
        #expect(!created.isError, "\(created.text)")
        #expect(harness.project("globex")?.group == ProjectGroup.workKey)
        let line = try #require(try CatalogChangeStore(harness.db).recent(limit: 1).first)
        #expect(line.action == .create)
        #expect(line.actor == .agent("Codex"))
    }

    @Test("assign is a dry run unless asked otherwise; dry_run false files the time as the agent, and undo takes it back")
    func assignDryRunByDefault() throws {
        let utc = TimeZone(identifier: "UTC")!
        let harness = try CatalogHarness(projects: catalog, timeZone: utc)
        try harness.initialize(client: "Claude Code")
        // Half an hour no project claimed, 2026-12-01 09:00 to 09:30 UTC.
        let nine = Date(timeIntervalSince1970: 1_796_115_600)
        try harness.frames(from: nine, minutes: 30, details: #"{"project_none":true}"#)
        let stretch = #""project":"acme","from":"2026-12-01 09:00","to":"2026-12-01 09:30""#

        // No dry_run: a dry run, which says what would move and writes nothing.
        let dry = try harness.call("assign", "{\(stretch)}")
        #expect(!dry.isError, "\(dry.text)")
        #expect(dry.text.contains("Nothing was saved"))
        #expect(dry.text.contains(" min)"))
        #expect(try CatalogChangeStore(harness.db).recent(limit: 10).isEmpty)
        #expect(try ProjectAssignmentStore(harness.db).all().isEmpty)

        let filed = try harness.call("assign", "{\(stretch),\"dry_run\":false}")
        #expect(!filed.isError, "\(filed.text)")
        let line = try #require(try CatalogChangeStore(harness.db).recent(limit: 10).first)
        #expect(try CatalogChangeStore(harness.db).recent(limit: 10).count == 1)
        #expect(line.action == .assign)
        #expect(line.actor == .agent("Claude Code"))
        let rows = try ProjectAssignmentStore(harness.db).all()
        #expect(rows.count == 1)
        #expect(rows.first?.createdBy == .agent("Claude Code"))
        #expect(rows.first?.projectKey == "acme")

        let undone = try harness.call("undo", #"{"change":\#(line.id)}"#)
        #expect(!undone.isError, "\(undone.text)")
        #expect(try ProjectAssignmentStore(harness.db).all().isEmpty)
        // Undo teaches: that time is now kept off acme.
        let taught = harness.taxonomy.current.catalogRuleList.filter { $0.kind == .stretch && $0.isNegative }
        #expect(taught.count == 1)
        #expect(taught.first?.target == .project("acme"))

        let bad = try harness.call("assign", #"{"project":"acme","from":"yesterday","to":"today"}"#)
        #expect(bad.isError)
        #expect(bad.text.contains("not a time"))
    }

    @Test("an archive or a revive shows in vocabulary, projects, resources and search at once, before any refresh")
    func archiveAndReviveShowAtOnce() throws {
        let harness = try CatalogHarness(projects: catalog)
        try harness.initialize(client: "Claude Code")
        #expect(!(try harness.call("archive", #"{"project":"acme"}"#).isError))
        #expect(!(try harness.call("revive", #"{"project":"legacy"}"#).isError))
        // The stored status waits for the next refresh; the reads must not.
        #expect(harness.project("acme")?.status == .active)
        #expect(harness.project("legacy")?.status == .archived)

        let vocabulary = try harness.json("vocabulary")
        let keys = Set(vocabulary["projects"]?.arrayValue?.compactMap { $0["key"]?.stringValue } ?? [])
        #expect(!keys.contains("acme"))
        #expect(keys.contains("legacy"))
        let legacy = try #require(vocabulary["projects"]?.arrayValue?.first { $0["key"]?.stringValue == "legacy" })
        #expect(legacy["status"]?.stringValue == "active")

        let tree = try harness.json("projects")
        let shown = (tree["groups"]?.arrayValue ?? []).flatMap { $0["projects"]?.arrayValue ?? [] }
        #expect(!shown.contains { $0["key"]?.stringValue == "acme" })
        #expect(shown.first { $0["key"]?.stringValue == "legacy" }?["status"]?.stringValue == "active")
        let all = try harness.json("projects", #"{"include_archived":true}"#)
        let every = (all["groups"]?.arrayValue ?? []).flatMap { $0["projects"]?.arrayValue ?? [] }
        #expect(every.first { $0["key"]?.stringValue == "acme" }?["status"]?.stringValue == "archived")

        let list = try #require(try harness.send(2, "resources/list")["result"]?["resources"]?.arrayValue)
        let uris = Set(list.compactMap { $0["uri"]?.stringValue })
        #expect(!uris.contains("project://acme/brief"))
        #expect(uris.contains("project://legacy/brief"))

        #expect(try harness.call("search_projects", #"{"query":"legacy"}"#).text.contains("status active"))
        #expect(try harness.call("search_projects", #"{"query":"acme"}"#).text.contains("status archived"))
    }

    @Test("vocabulary hides dormant and archived projects by default and shows them when asked")
    func vocabularyHidesInactive() throws {
        let harness = try CatalogHarness(projects: catalog)
        let answer = try harness.json("vocabulary")
        let keys = Set(answer["projects"]?.arrayValue?.compactMap { $0["key"]?.stringValue } ?? [])
        // Active, cooling, the workplace, and a recurring project even while it is dormant.
        #expect(keys.isSuperset(of: ["firm", "acme", "daytrace", "standup"]))
        #expect(!keys.contains("oldthing"))
        #expect(!keys.contains("legacy"))
        #expect(answer["inactive_hidden"]?.intValue == 2)
        let work = try #require(answer["groups"]?.arrayValue?.first { $0["key"]?.stringValue == "work" })
        #expect(Set(work["projects"]?.arrayValue?.compactMap(\.stringValue) ?? []) == ["firm", "acme", "standup"])
        #expect(answer["activities"]?.arrayValue?.isEmpty == false)
        let acme = try #require(answer["projects"]?.arrayValue?.first { $0["key"]?.stringValue == "acme" })
        #expect(acme["status"]?.stringValue == "active")
        #expect(acme["group"]?.stringValue == "work")

        let all = try harness.json("vocabulary", #"{"include_inactive":true}"#)
        let allKeys = Set(all["projects"]?.arrayValue?.compactMap { $0["key"]?.stringValue } ?? [])
        #expect(allKeys.isSuperset(of: ["oldthing", "legacy"]))
        #expect(all["inactive_hidden"] == nil)
    }

    @Test("projects is the tree by group with status and heat; archived only when asked")
    func projectsTree() throws {
        let harness = try CatalogHarness(projects: catalog)
        let tree = try harness.json("projects")
        let groups = try #require(tree["groups"]?.arrayValue)
        let work = try #require(groups.first { $0["key"]?.stringValue == "work" })
        let names = work["projects"]?.arrayValue?.compactMap { $0["key"]?.stringValue }
        // Active first, the warmer one first; then dormant.
        #expect(names == ["acme", "firm", "standup"])
        #expect(work["projects"]?[0]?["heat"]?.numberValue == 2.5)
        #expect(work["projects"]?[0]?["brief"]?.stringValue == "project://acme/brief")
        #expect(!groups.contains { $0["projects"]?.arrayValue?.contains { $0["key"]?.stringValue == "legacy" } == true })
        #expect(tree["archived_hidden"]?.intValue == 1)
        let all = try harness.json("projects", #"{"include_archived":true}"#)
        let none = try #require(all["groups"]?.arrayValue?.first { $0["key"] == nil || $0["key"]?.isNull == true })
        #expect(none["projects"]?[0]?["status"]?.stringValue == "archived")
    }

    @Test("entities shows who each is to you and never a private note, an email or a handle")
    func entities() throws {
        let harness = try CatalogHarness(projects: catalog, entities: [
            CatalogEntity(
                key: "person:jane doe", kind: .person, name: "Jane Doe", emails: ["jane@acme.com"], handles: ["@jane"],
                organisation: "org:acme corp", role: "CFO", whoToYou: "Acme's CFO, your main contact",
                notes: "Prefers mornings.", notesPrivate: true
            ),
            CatalogEntity(key: "org:acme corp", kind: .organisation, name: "Acme Corp", whoToYou: "A client", notes: "Pays late."),
        ])
        let text = try harness.call("entities").text
        #expect(text.contains("your main contact"))
        #expect(text.contains("Pays late."))
        #expect(!text.contains("Prefers mornings."))
        #expect(!text.contains("jane@acme.com"))
        #expect(!text.contains("@jane"))
        let people = try #require(try harness.json("entities", #"{"kind":"person"}"#).arrayValue)
        #expect(people.count == 1)
        #expect(try harness.call("entities", #"{"kind":"robot"}"#).isError)
    }

    @Test("search_projects reaches the archive, by name, repo and person")
    func searchProjects() throws {
        var projects = catalog
        projects[5].rules = ProjectRules(repos: ["me/legacy-deck"])
        let harness = try CatalogHarness(projects: projects, entities: [
            CatalogEntity(key: "org:acme corp", kind: .organisation, name: "Acme Corp", whoToYou: "Your biggest client"),
            CatalogEntity(
                key: "person:jane roe", kind: .person, name: "Jane Roe", emails: ["jane@roe-mail.com"],
                handles: ["@jroe_secret"], whoToYou: "A friend"
            ),
        ])
        // Never on a handle or an email address: `entities` does not show them either.
        #expect(try harness.call("search_projects", #"{"query":"jroe_secret"}"#).text.contains("No project"))
        #expect(try harness.call("search_projects", #"{"query":"jr"}"#).text.contains("No project"))
        #expect(try harness.call("search_projects", #"{"query":"roe-mail"}"#).text.contains("No project"))
        #expect(try harness.call("search_projects", #"{"query":"jane roe"}"#).text.contains("person person:jane roe"))
        #expect(try harness.call("search_projects", #"{"query":"legacy"}"#).text.contains("project legacy"))
        #expect(try harness.call("search_projects", #"{"query":"me/legacy-deck"}"#).text.contains("status archived"))
        #expect(try harness.call("search_projects", #"{"query":"biggest client"}"#).text.contains("project acme"))
        #expect(try harness.call("search_projects", #"{"query":"zzzz"}"#).text.contains("No project"))
    }

    @Test("resources: the listed projects' briefs, any project readable, an unknown URI not found")
    func resources() throws {
        let harness = try CatalogHarness(
            projects: catalog,
            entities: [CatalogEntity(key: "org:acme corp", kind: .organisation, name: "Acme Corp", whoToYou: "A client")],
            rules: [CatalogRule(
                kind: .keyword, match: "acme deck", target: .project("acme"), createdBy: .user, createdAt: "2026-12-01T09:00:00Z"
            )]
        )
        let initialize = try harness.send(1, "initialize", "{}")
        #expect(initialize["result"]?["capabilities"]?["resources"]?.objectValue != nil)
        let instructions = initialize["result"]?["instructions"]?.stringValue ?? ""
        #expect(instructions.contains("Settings, What changed"))
        #expect(!instructions.contains("no write tools"))

        let list = try #require(try harness.send(2, "resources/list")["result"]?["resources"]?.arrayValue)
        let uris = Set(list.compactMap { $0["uri"]?.stringValue })
        #expect(uris.contains("project://acme/brief"))
        #expect(uris.contains("project://standup/brief"))
        #expect(!uris.contains("project://legacy/brief"))
        #expect(!uris.contains("project://oldthing/brief"))

        let templates = try harness.send(3, "resources/templates/list")
        #expect(templates["result"]?["resourceTemplates"]?[0]?["uriTemplate"]?.stringValue == "project://{key}/brief")

        let read = try harness.send(4, "resources/read", #"{"uri":"project://acme/brief"}"#)
        let content = try #require(read["result"]?["contents"]?[0])
        #expect(content["uri"]?.stringValue == "project://acme/brief")
        #expect(content["mimeType"]?.stringValue == "text/markdown")
        let brief = try #require(content["text"]?.stringValue)
        #expect(brief.hasPrefix("# Acme Corp"))
        #expect(brief.contains("Group: Work"))
        #expect(brief.contains("Status: active"))
        #expect(brief.contains("keyword \"acme deck\""))
        #expect(brief.contains("Also about: Acme Corp (organisation, A client)"))
        #expect(brief.split(separator: "\n").count < 15)

        // Archived projects are still readable by URI, and a key with a space round-trips.
        let archived = try harness.send(5, "resources/read", #"{"uri":"project://legacy/brief"}"#)
        #expect(archived["result"]?["contents"]?[0]?["text"]?.stringValue?.contains("Status: archived") == true)
        #expect(WorklensMCPTools.briefKey(uri: WorklensMCPTools.briefURI(key: "acme corp")) == "acme corp")

        let missing = try harness.send(6, "resources/read", #"{"uri":"project://nope/brief"}"#)
        #expect(missing["error"]?["code"]?.intValue == -32_002)
        let nameless = try harness.send(7, "resources/read", "{}")
        #expect(nameless["error"]?["code"]?.intValue == -32_602)
    }

    @Test("a registry with no resources declares none and answers resources/list with method not found")
    func noResources() throws {
        let server = MCPServer(registry: MCPToolRegistry([]))
        let line = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#
        let initialize = try JSONDecoder().decode(JSONValue.self, from: Data(try #require(server.handle(line: line)).utf8))
        #expect(initialize["result"]?["capabilities"]?["resources"] == nil)
        let list = try #require(server.handle(line: #"{"jsonrpc":"2.0","id":2,"method":"resources/list"}"#))
        #expect(list.contains("-32601"))
    }
}

@Suite("MCP agent sessions by project (#52)")
struct MCPAgentSessionsByProjectTests {
    let utc = TimeZone(identifier: "UTC")!
    /// 2026-10-07 09:00 UTC.
    let nine = Date(timeIntervalSince1970: 1_791_363_600)

    @Test("a repo no project is named after lands on its project by a catalog repo rule")
    func repoRule() throws {
        let rule = CatalogRule(
            kind: .repo, match: "acme/widgets", target: .project("factory"), createdBy: .user, createdAt: "2026-10-01T09:00:00Z"
        )
        let harness = try CatalogHarness(
            projects: [ProjectEntry(key: "factory", name: "Widget Factory", group: ProjectGroup.workKey, status: .active)],
            rules: [rule], timeZone: utc
        )
        var write = AgentWrite()
        write.sessions = [
            AgentSession(id: "claude-1", tool: AgentStoreParsers.claudeCode, host: "claude-desktop",
                         startAt: nine, endAt: nine + 3_000, cwd: "/Users/me/code/widgets", vcsRepo: "acme/widgets", edited: 3),
            AgentSession(id: "claude-2", tool: AgentStoreParsers.claudeCode, host: "claude-desktop",
                         startAt: nine, endAt: nine + 600, cwd: "/Users/me/code/elsewhere", vcsRepo: "me/elsewhere"),
        ]
        write.prompts = [
            AgentPrompt(recordId: "p1", sessionId: "claude-1", at: nine),
            AgentPrompt(recordId: "p2", sessionId: "claude-2", at: nine + 60),
        ]
        write.turns = [
            AgentTurn(sessionId: "claude-1", startAt: nine, endAt: nine + 1_200),
            AgentTurn(sessionId: "claude-2", startAt: nine, endAt: nine + 600),
        ]
        _ = try AgentSessionStore(harness.db).apply(write)
        _ = try AgentSessionStore(harness.db).resolveRepos()

        let answer = try harness.json("agent_sessions", #"{"from":"2026-10-07","to":"2026-10-07"}"#)
        let projects = try #require(answer["projects"]?.arrayValue)
        let factory = try #require(projects.first { $0["project"]?.stringValue == "factory" })
        #expect(factory["name"]?.stringValue == "Widget Factory")
        #expect(factory["group"]?.stringValue == "work")
        #expect(factory["repos"]?.arrayValue?.compactMap(\.stringValue) == ["acme/widgets"])
        #expect(factory["sessions"]?.arrayValue?.compactMap(\.stringValue) == ["claude-1"])
        #expect(factory["agent_minutes"]?.intValue == 20)
        #expect(factory["attributed_by"]?["repo_rule"]?.intValue == 1)
        // The other session found no project and is last, under no key.
        #expect(projects.last?["project"] == nil || projects.last?["project"]?.isNull == true)
        #expect(projects.last?["sessions"]?.arrayValue?.compactMap(\.stringValue) == ["claude-2"])
        // The per-repo rows are still there.
        #expect(answer["repos"]?.arrayValue?.count == 2)
    }

    @Test("the house's screen time, agent time and brief are read under its group's general key")
    func houseReadsUnderItsGroup() throws {
        let house = ProjectEntry(
            key: "halyard", name: "Halyard", kind: .house, rules: ProjectRules(repos: ["halyard/app"]),
            group: ProjectGroup.workKey, status: .active, lastSeen: "2026-10-07"
        )
        let harness = try CatalogHarness(projects: [house], timeZone: utc)
        #expect(ProjectSpanService.spanKey(for: house) == ProjectSpans.groupKey(ProjectGroup.workKey))
        #expect(ProjectSpanService.spanKey(for: ProjectEntry(key: "acme", name: "Acme")) == "acme")
        try harness.frames(from: nine, minutes: 30, details: #"{"project_key":"halyard"}"#)
        var write = AgentWrite()
        write.sessions = [
            AgentSession(id: "claude-1", tool: AgentStoreParsers.claudeCode, host: "claude-desktop",
                         startAt: nine, endAt: nine + 1_800, cwd: "/Users/me/code/app", vcsRepo: "halyard/app"),
        ]
        write.prompts = [AgentPrompt(recordId: "p1", sessionId: "claude-1", at: nine + 300)]
        write.turns = [AgentTurn(sessionId: "claude-1", startAt: nine + 300, endAt: nine + 900)]
        _ = try AgentSessionStore(harness.db).apply(write)
        _ = try AgentSessionStore(harness.db).resolveRepos()

        // One row, under the group's key, with the screen and the agent minutes on it.
        let answer = try harness.json("span", #"{"from":"2026-10-07","to":"2026-10-07","by":"project","project":"Halyard"}"#)
        let rows = try #require(answer["projects"]?.arrayValue)
        #expect(rows.count == 1, "\(answer)")
        #expect(rows.first?["key"]?.stringValue == ProjectSpans.groupKey(ProjectGroup.workKey))
        #expect((rows.first?["screenMinutes"]?.intValue ?? 0) > 0, "\(answer)")
        #expect(rows.first?["agentMinutes"]?.intValue == 10, "\(answer)")
        let all = try harness.json("span", #"{"from":"2026-10-07","to":"2026-10-07","by":"project"}"#)
        #expect(!(all["projects"]?.arrayValue ?? []).contains { $0["key"]?.stringValue == "halyard" }, "\(all)")

        // The brief finds the last step on that row.
        let read = try harness.send(4, "resources/read", #"{"uri":"project://halyard/brief"}"#)
        let brief = try #require(read["result"]?["contents"]?[0]?["text"]?.stringValue)
        #expect(brief.contains("Last step (2026-10-07): Edits a draft."), "\(brief)")
    }

    @Test("a repo no rule or name claims lands on the project the screen named around its prompts")
    func screenVote() throws {
        let harness = try CatalogHarness(
            projects: [ProjectEntry(key: "factory", name: "Widget Factory", group: ProjectGroup.workKey, status: .active)],
            timeZone: utc
        )
        // 09:00 to 09:30 on Widget Factory; 10:00 to 10:30 on no project.
        try harness.frames(from: nine, minutes: 30, details: #"{"project_key":"factory"}"#)
        try harness.frames(from: nine + 3_600, minutes: 30, details: #"{"project_none":true}"#)
        var write = AgentWrite()
        write.sessions = [
            AgentSession(id: "claude-1", tool: AgentStoreParsers.claudeCode, host: "claude-desktop",
                         startAt: nine, endAt: nine + 1_800, cwd: "/Users/me/code/gears", vcsRepo: "me/gears"),
            AgentSession(id: "claude-2", tool: AgentStoreParsers.claudeCode, host: "claude-desktop",
                         startAt: nine + 3_600, endAt: nine + 4_800, cwd: "/Users/me/code/misc", vcsRepo: "me/misc"),
        ]
        write.prompts = [
            AgentPrompt(recordId: "p1", sessionId: "claude-1", at: nine + 300),
            AgentPrompt(recordId: "p2", sessionId: "claude-1", at: nine + 600),
            AgentPrompt(recordId: "p3", sessionId: "claude-2", at: nine + 3_900),
        ]
        write.turns = [
            AgentTurn(sessionId: "claude-1", startAt: nine + 300, endAt: nine + 900),
            AgentTurn(sessionId: "claude-2", startAt: nine + 3_900, endAt: nine + 4_200),
        ]
        _ = try AgentSessionStore(harness.db).apply(write)
        _ = try AgentSessionStore(harness.db).resolveRepos()

        let answer = try harness.json("agent_sessions", #"{"from":"2026-10-07","to":"2026-10-07"}"#)
        let projects = try #require(answer["projects"]?.arrayValue)
        let factory = try #require(projects.first { $0["project"]?.stringValue == "factory" })
        #expect(factory["sessions"]?.arrayValue?.compactMap(\.stringValue) == ["claude-1"])
        #expect(factory["repos"]?.arrayValue?.compactMap(\.stringValue) == ["me/gears"])
        #expect(factory["attributed_by"]?["screen"]?.intValue == 1)
        let none = try #require(projects.last)
        #expect(none["project"] == nil || none["project"]?.isNull == true)
        #expect(none["name"]?.stringValue == "No project")
        #expect(none["sessions"]?.arrayValue?.compactMap(\.stringValue) == ["claude-2"])
    }
}
