import Foundation

/// The catalog writes an agent may make over MCP (#52): `create_project`, `revive`, `archive`,
/// `merge`, `rename` (a new key too), `set_group`, `create_group`, `make_organisation`,
/// `not_a_project`, `add_rule`, `assign` and `undo`, plus `changes`, the change log they write
/// to, so an agent can find the line it wants to take back.
///
/// Every write runs through `CuratorTools`, the curator's own toolbox, as `agent:<clientInfo.name>`:
/// the same bar for a new project (an anchor, or about two hours over three days), the same
/// refusals, and through it `CatalogEditor`, so each change is one line of `catalog_changes` that
/// `undo` and Settings, What changed can take back. Nothing here logs a name or an argument.
extension WorklensMCPTools {
    /// The newest change-log lines `changes` returns by default, and at most.
    public static let changesDefaultLimit = 20
    public static let changesMaxLimit = 200

    private static let writeNote =
        "This changes only your own Daytrace project catalog, on this Mac. The change is logged under this client's name "
            + "and you can undo it in Settings, What changed, or with `undo`."

    /// The writes, in the order `tools/list` shows them.
    static func catalogWriteTools(
        config: Config, db: Database, taxonomy: TaxonomyStore, timeZone: TimeZone,
        now: @escaping @Sendable () -> Date = { Date() }
    ) -> [MCPTool] {
        let tick = TimeInterval(DayAccounting.BaseIntervals(config: config).capture)
        func tool(
            _ curatorTool: CuratorTool, title: String, description: String, properties: [String: JSONValue],
            required: [String], dryRunByDefault: Bool = false
        ) -> MCPTool {
            var schema = properties
            schema["dry_run"] = .object([
                "type": "boolean",
                "description": .string(
                    dryRunByDefault
                        ? "Default true: check the change and say what it would do, saving nothing. Pass false to make it."
                        : "Pass true to check the change and say what it would do, saving nothing. Default false."
                ),
            ])
            return MCPTool(
                name: curatorTool.rawValue,
                title: title,
                description: description + " " + writeNote,
                inputSchema: .object([
                    "type": "object",
                    "properties": .object(schema),
                    "required": .array(required.map { .string($0) }),
                ]),
                annotations: .write
            ) { arguments, context in
                let dryRun = try arguments.bool("dry_run", default: dryRunByDefault)
                return try runWrite(
                    curatorTool, arguments: arguments, dryRun: dryRun, actor: context.actor,
                    db: db, taxonomy: taxonomy, timeZone: timeZone, tick: tick, now: now
                )
            }
        }
        let project: JSONValue = ["type": "string", "description": "A project's key or any of its spellings."]
        return [
            tool(
                .createProject, title: "Create a project",
                description: """
                    Adds a project to your catalog, under the bar the curator uses: an anchor that \
                    ties it to what you did (a `repo` as owner/name or a `domain` you had on screen in \
                    the last weeks, an `entity` named like the project, or a `rule_id` whose match is \
                    its name), or else about two hours over three or more days of screenshots naming \
                    it. A name that is generic, an app, a group, a file or an address is refused. Call \
                    `search_projects` first: the project may exist under another name, or be archived \
                    and need `revive` instead.
                    """,
                properties: [
                    "name": ["type": "string", "description": "The project's name, as you would say it."],
                    "aliases": ["type": "array", "items": ["type": "string"], "description": "Other spellings."],
                    "group": ["type": "string", "description": "A group key from `vocabulary`, or none."],
                    "repo": ["type": "string", "description": "Anchor: a repo as owner/name."],
                    "domain": ["type": "string", "description": "Anchor: a domain, e.g. acme.com."],
                    "entity": ["type": "string", "description": "Anchor: an entity key from `entities`."],
                    "rule_id": ["type": "string", "description": "Anchor: the id of a rule whose match is the name."],
                ],
                required: ["name"]
            ),
            tool(
                .revive, title: "Revive a project",
                description: "Brings a dormant or archived project back to your active list.",
                properties: ["project": project], required: ["project"]
            ),
            tool(
                .archive, title: "Archive a project",
                description: """
                    Archives a project: it leaves your active list and the screenshot model stops \
                    offering it. Any later screenshot about it revives it.
                    """,
                properties: ["project": project], required: ["project"]
            ),
            tool(
                .merge, title: "Merge two projects",
                description: """
                    Merges `project` into `into`: its spellings, rules and time move to `into`, and \
                    its key keeps resolving there. Undoing it keeps the two apart from then on.
                    """,
                properties: [
                    "project": project,
                    "into": ["type": "string", "description": "The project to keep."],
                ],
                required: ["project", "into"]
            ),
            tool(
                .rename, title: "Rename a project, group or entity",
                description: """
                    Renames a project, a group or an organisation or person (name exactly one of \
                    `project`, `group` or `entity`). A project's old name stays one of its spellings. \
                    For a project, `key` instead (or as well) gives it a new key: its old key keeps \
                    finding it, and its rules, never-merge pairs and filed stretches move to the new \
                    key. A key is lowercase words; one another project has or answers to is refused.
                    """,
                properties: [
                    "project": project,
                    "group": ["type": "string", "description": "Instead of project: a group key from `vocabulary`."],
                    "entity": ["type": "string", "description": "Instead of project: an entity key from `entities`."],
                    "name": ["type": "string", "description": "The new name."],
                    "key": ["type": "string", "description": "A project only: its new key, e.g. daytrace."],
                ],
                required: []
            ),
            tool(
                .setGroup, title: "Move a project to a group",
                description: "Puts a project in a group (a key from `vocabulary`), or in none.",
                properties: [
                    "project": project,
                    "group": ["type": "string", "description": "A group key, or none to take it out of its group."],
                ],
                required: ["project", "group"]
            ),
            tool(
                .createGroup, title: "Create a group",
                description: """
                    Creates a group named `name` and moves the projects in `projects` (one or more) \
                    into it, as one change. Check `vocabulary` first: a group of that name may exist, \
                    and `set_group` puts a project in it.
                    """,
                properties: [
                    "name": ["type": "string", "description": "The group's name, e.g. Hackathons."],
                    "projects": [
                        "type": "array", "items": ["type": "string"],
                        "description": "The projects to move into it: keys or spellings.",
                    ],
                ],
                required: ["name", "projects"]
            ),
            tool(
                .makeOrganisation, title: "Make a project an organisation",
                description: """
                    Turns a project into an organisation (see `entities`), as one change: the \
                    organisation takes its name, spellings and domains, or they join an organisation \
                    that already has its name, and the project leaves your list, with a rule that \
                    keeps it from being learned again as a project. Its rules then send screenshots to \
                    the organisation, and time about it counts as the general time of the project's \
                    group (a new organisation keeps it; with no group, the Work group); the dry run's \
                    summary names that group. Refused while time is filed under the project.
                    """,
                properties: ["project": project], required: ["project"]
            ),
            tool(
                .notAProject, title: "Take something that is not a project off the list",
                description: """
                    Takes a project off your list because it is an app or something you do, as one \
                    change, with a rule that keeps it from being learned again. `is` says which: an \
                    app's time then shows as what you did in it, an activity's as that activity. \
                    Refused while time is filed under it.
                    """,
                properties: [
                    "project": project,
                    "is": ["type": "string", "enum": ["app", "activity"], "description": "What it is instead."],
                ],
                required: ["project", "is"]
            ),
            tool(
                .addRule, title: "Add a rule",
                description: """
                    Adds a rule that sends matching screenshots to a project: `rule_kind` is title, \
                    keyword, app, url, domain or repo, `match` what to look for. `negative` true \
                    instead keeps matching screenshots off that project. `target` may name a group \
                    (group:<key>) or an entity (entity:<key>) instead of a project.
                    """,
                properties: [
                    "rule_kind": [
                        "type": "string", "enum": ["title", "keyword", "app", "url", "domain", "repo"],
                        "description": "What the rule looks at.",
                    ],
                    "match": ["type": "string", "description": "The text, app key, address, domain or owner/name."],
                    "project": project,
                    "target": ["type": "string", "description": "Instead of project: group:<key> or entity:<key>."],
                    "negative": ["type": "boolean", "description": "True: never this target for what matches."],
                ],
                required: ["rule_kind", "match"]
            ),
            tool(
                .assign, title: "File a stretch of time under a project",
                description: """
                    Files the time from `from` to `to` under a project. Dry run by default: the answer \
                    says how many minutes would move; call again with dry_run false to file them. \
                    Time you filed yourself is never moved, and a stretch that would move no time is \
                    refused. `from` and `to` are local times like 2026-09-07 14:30, or ISO 8601 with \
                    an offset.
                    """,
                properties: [
                    "project": project,
                    "from": ["type": "string", "description": "Start, local time YYYY-MM-DD HH:MM."],
                    "to": ["type": "string", "description": "End, local time YYYY-MM-DD HH:MM."],
                ],
                required: ["project", "from", "to"],
                dryRunByDefault: true
            ),
            undoTool(db: db, taxonomy: taxonomy, timeZone: timeZone, now: now),
        ]
    }

    // MARK: - Running a write

    /// Builds the curator's toolbox for one call and runs it. The bar's window ends today; an
    /// assignment is allowed inside the days its stretch covers, which is what the curator's own
    /// scope check reads.
    static func runWrite(
        _ curatorTool: CuratorTool, arguments: JSONValue, dryRun: Bool, actor: CatalogActor,
        db: Database, taxonomy: TaxonomyStore, timeZone: TimeZone, tick: TimeInterval,
        now: @escaping @Sendable () -> Date
    ) throws -> String {
        var args = try curatorArgs(arguments)
        var days = [DayBoundaries.dayString(now(), timeZone: timeZone)]
        if curatorTool == .assign {
            let from = try instant(arguments.requiredString("from", "a local time like 2026-09-07 14:30"), timeZone: timeZone)
            let to = try instant(arguments.requiredString("to", "a local time like 2026-09-07 16:00"), timeZone: timeZone)
            guard from < to else { throw MCPToolError("from must be before to") }
            args.from = isoString(from)
            args.to = isoString(to)
            days = StatsService.days(
                from: DayBoundaries.dayString(from, timeZone: timeZone),
                to: DayBoundaries.dayString(to.addingTimeInterval(-0.001), timeZone: timeZone),
                timeZone: timeZone
            )
        }
        let tools = CuratorTools(
            db: db, taxonomy: taxonomy, scope: CuratorTools.Scope(days: days, dryRun: dryRun, acceptsRuleIDs: true),
            timeZone: timeZone, tick: tick, now: now, actor: actor
        )
        let result = try tools.run(CuratorCall(curatorTool, args))
        guard result.ok else { throw MCPToolError(result.text) }
        return writeAnswer(result, dryRun: dryRun)
    }

    /// The text a write answers with: what happened, then how to take it back or make it.
    static func writeAnswer(_ result: CuratorToolResult, dryRun: Bool) -> String {
        if dryRun {
            return result.text + "\nNothing was saved. Call again with dry_run false to make this change."
        }
        let ids = result.changes.map(\.id).filter { $0 != 0 }
        guard !ids.isEmpty else { return result.text + "\nNothing needed to change." }
        let list = ids.map(String.init).joined(separator: ", ")
        return result.text
            + "\nChange \(list) in the log. To take it back, call `undo` with change \(ids[0])."
    }

    /// The flat arguments the curator's tools read, from what an MCP client sent. Lists may come
    /// as arrays or as one comma-separated string.
    static func curatorArgs(_ arguments: JSONValue) throws -> CuratorArgs {
        CuratorArgs(
            project: arguments.optionalString("project"),
            into: arguments.optionalString("into"),
            name: arguments.optionalString("name"),
            group: arguments.optionalString("group"),
            projects: arguments.optionalStrings("projects")?.compactMap(\.nonEmpty),
            aliases: arguments.optionalStrings("aliases")?.compactMap(\.nonEmpty),
            repo: arguments.optionalString("repo"),
            domain: arguments.optionalString("domain"),
            entity: arguments.optionalString("entity"),
            ruleKind: arguments.optionalString("rule_kind"),
            match: arguments.optionalString("match"),
            target: arguments.optionalString("target"),
            negative: try arguments.bool("negative", default: false),
            ruleId: arguments.optionalString("rule_id"),
            key: arguments.optionalString("key"),
            isA: arguments.optionalString("is")
        )
    }

    /// An instant from a local `YYYY-MM-DD HH:MM` (or with a `T`, or with seconds), or from ISO
    /// 8601 with an offset.
    static func instant(_ text: String, timeZone: TimeZone) throws -> Date {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let date = CuratorTools.instant(trimmed) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        for format in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return date }
        }
        throw MCPToolError("\"\(trimmed)\" is not a time: use a local time like 2026-09-07 14:30")
    }

    private static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    // MARK: - undo

    static func undoTool(
        db: Database, taxonomy: TaxonomyStore, timeZone: TimeZone, now: @escaping @Sendable () -> Date
    ) -> MCPTool {
        MCPTool(
            name: "undo",
            title: "Undo a catalog change",
            description: """
                Takes back one line of your catalog's change log, by the number a write answered \
                with or `changes` lists. It is refused when the line was already undone, is itself \
                an undo, or touched something that has changed since, and for a line you made \
                yourself: those are yours to undo, in Daytrace's Settings under Projects, What \
                changed. Undoing teaches: an undone \
                merge keeps the two projects apart, an undone project keeps its name from coming \
                back, an undone assignment keeps that time off the project. \(writeNote)
                """,
            inputSchema: .object([
                "type": "object",
                "properties": .object([
                    "change": .object(["type": "integer", "description": "The change's number in the log."]),
                ]),
                "required": .array(["change"]),
            ]),
            annotations: .write
        ) { arguments, context in
            guard let id = try arguments.optionalInt("change") else {
                throw MCPToolError("change is required: the number of a line in the log, from `changes`")
            }
            // Your own lines are yours to undo: an agent taking one back would remove time you filed
            // or a rule you wrote, and teach the opposite of your decision under its own name.
            if let target = try CatalogChangeStore(db).change(id: Int64(id)), target.actor == .user {
                throw MCPToolError(Self.userLineRefusal(Int64(id)))
            }
            let editor = CatalogEditor(db: db, taxonomy: taxonomy, timeZone: timeZone, now: now)
            do {
                let line = try editor.undo(Int64(id), actor: context.actor)
                return "done: \(line.summary)\nThis undo is change \(line.id) in the log; an undo cannot itself be undone."
            } catch let error as CatalogEditorError {
                throw MCPToolError(error.description)
            }
        }
    }

    /// What `undo` answers for a line the person made.
    static func userLineRefusal(_ id: Int64) -> String {
        "change \(id) is one you made yourself, so only you can undo it: in Daytrace's Settings "
            + "under Projects, What changed."
    }

    // MARK: - changes

    struct ChangeLine: Codable, Sendable {
        var id: Int64
        var at: String
        var actor: String
        var action: String
        var summary: String
        var undone: Bool
        var canUndo: Bool
        var undoes: Int64?

        enum CodingKeys: String, CodingKey {
            case id, at, actor, action, summary, undone, undoes
            case canUndo = "can_undo"
        }
    }

    static func changesTool(db: Database, taxonomy: TaxonomyStore, timeZone: TimeZone) -> MCPTool {
        MCPTool(
            name: "changes",
            title: "What changed in your catalog",
            description: """
                The newest lines of your project catalog's change log, newest first, as JSON: each \
                with its number, when, who made it (you, the learner, the curator, the migration, or \
                agent:<name> for an agent like this one), what it did in plain words, and whether it \
                can still be undone with `undo` (never a line you made yourself). `limit` defaults to \(changesDefaultLimit), at most \
                \(changesMaxLimit). Everything this returns is your own catalog on this Mac, stored \
                locally by Daytrace.
                """,
            inputSchema: .object([
                "type": "object",
                "properties": .object([
                    "limit": .object([
                        "type": "integer",
                        "description": .string("How many lines, default \(changesDefaultLimit), max \(changesMaxLimit)."),
                    ]),
                ]),
            ]),
            annotations: .read
        ) { arguments in
            let limit = try arguments.int("limit", default: changesDefaultLimit, range: 1...changesMaxLimit)
            let local = ISO8601DateFormatter()
            local.timeZone = timeZone
            local.formatOptions = [.withInternetDateTime]
            let lines = try CatalogEditor(db: db, taxonomy: taxonomy, timeZone: timeZone).changes(limit: limit)
                .map { change in
                    ChangeLine(
                        id: change.id, at: local.string(from: change.at), actor: change.actor.rawValue,
                        action: change.action.rawValue, summary: change.summary, undone: change.undoneAt != nil,
                        canUndo: change.canUndo && change.actor != .user, undoes: change.undoes
                    )
                }
            return try StatsAggregator.prettyJSON(lines)
        }
    }
}
