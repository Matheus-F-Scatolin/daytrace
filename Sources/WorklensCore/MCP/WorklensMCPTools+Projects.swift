import Foundation

/// The catalog reads an agent starts from (#52): `projects` (the tree, with status and heat),
/// `entities` (organisations and people, with who each is to you), `search_projects` (the
/// archive included) and the `project://<key>/brief` resources. Reads only; nothing here logs a
/// name, a key or an argument.
extension WorklensMCPTools {
    /// What an agent sees by default (#52): the workplace, projects whose status (as `agentStatus`
    /// reads it) is active, cooling or not yet computed, and recurring ones that are not archived.
    /// Dormant and archived projects are there only when asked for.
    public static func isListedForAgents(
        _ entry: ProjectEntry, today: String, settings: LifecycleSettings = .default
    ) -> Bool {
        if entry.kind == .house { return true }
        let status = ProjectLifecycle.effectiveStatus(entry, today: today, settings: settings)
        if entry.recurring == true, status != .archived { return true }
        return status?.isListed ?? true
    }

    /// The status an agent reads: the stored one with `archive` and `revive` laid over it, so an
    /// agent sees its own write at once rather than after the next refresh.
    static func agentStatus(
        _ entry: ProjectEntry, today: String, settings: LifecycleSettings = .default
    ) -> String? {
        ProjectLifecycle.effectiveStatus(entry, today: today, settings: settings)?.rawValue
    }

    /// Today, as the status readers take it.
    static func agentToday(_ timeZone: TimeZone, now: Date = Date()) -> String {
        DayBoundaries.dayString(now, timeZone: timeZone)
    }

    // MARK: - projects

    struct ProjectNode: Codable, Sendable {
        var key: String
        var name: String
        var status: String?
        var heat: Double?
        var lastSeen: String?
        var recurring: Bool?
        var kind: String?
        var about: String?
        var brief: String

        enum CodingKeys: String, CodingKey {
            case key, name, status, heat, recurring, kind, about, brief
            case lastSeen = "last_seen"
        }
    }

    struct GroupNode: Codable, Sendable {
        /// Nil for the projects in no group.
        var key: String?
        var name: String
        var projects: [ProjectNode]
    }

    struct ProjectTree: Codable, Sendable {
        var groups: [GroupNode]
        /// How many archived projects were left out; absent when none were, or when they are shown.
        var archivedHidden: Int?

        enum CodingKeys: String, CodingKey {
            case groups
            case archivedHidden = "archived_hidden"
        }
    }

    /// `project://<key>/brief`, with the key percent-encoded: keys are folded names and may hold spaces.
    public static func briefURI(key: String) -> String {
        "project://" + (key.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? key) + "/brief"
    }

    /// The key a brief URI names, or nil for any other URI.
    static func briefKey(uri: String) -> String? {
        guard uri.hasPrefix("project://"), uri.hasSuffix("/brief") else { return nil }
        let encoded = uri.dropFirst("project://".count).dropLast("/brief".count)
        guard !encoded.isEmpty, !encoded.contains("/") else { return nil }
        return String(encoded).removingPercentEncoding
    }

    private static let statusOrder: [String?] = ["active", "cooling", "dormant", "archived", nil]

    static func projectsTool(
        taxonomy: TaxonomyStore, timeZone: TimeZone, settings: LifecycleSettings = .default
    ) -> MCPTool {
        MCPTool(
            name: "projects",
            title: "Your projects, by group",
            description: """
                Your project catalog as a tree, as JSON: each group with its projects, then the \
                projects in no group. Each project has its status (active, cooling, dormant or \
                archived), its heat (how much recent time it had, decaying day by day; a label for \
                sorting, not a measure of you), the last day it was seen, whether it is recurring, \
                its one-line description and the URI of its brief. Archived projects are left out \
                unless `include_archived` is true. \(ownership)
                """,
            inputSchema: .object([
                "type": "object",
                "properties": .object([
                    "include_archived": .object(["type": "boolean", "description": "Also list archived projects."]),
                ]),
            ]),
            annotations: .read
        ) { arguments in
            let includeArchived = try arguments.bool("include_archived", default: false)
            return try StatsAggregator.prettyJSON(projectTree(
                taxonomy.current, includeArchived: includeArchived, today: agentToday(timeZone), settings: settings
            ))
        }
    }

    static func projectTree(
        _ taxonomy: Taxonomy, includeArchived: Bool, today: String, settings: LifecycleSettings = .default
    ) -> ProjectTree {
        let all = taxonomy.projectList
        let status = Dictionary(
            all.map { ($0.key, agentStatus($0, today: today, settings: settings)) }, uniquingKeysWith: { first, _ in first }
        )
        let shown = all.filter { includeArchived || status[$0.key] ?? nil != ProjectStatus.archived.rawValue }
        func node(_ entry: ProjectEntry) -> ProjectNode {
            ProjectNode(
                key: entry.key, name: entry.name, status: status[entry.key] ?? nil, heat: entry.heat,
                lastSeen: entry.lastSeen, recurring: entry.recurring, kind: entry.kind?.rawValue,
                about: entry.about, brief: briefURI(key: entry.key)
            )
        }
        func sorted(_ entries: [ProjectEntry]) -> [ProjectNode] {
            entries.map(node).sorted { left, right in
                let l = statusOrder.firstIndex(of: left.status) ?? statusOrder.count
                let r = statusOrder.firstIndex(of: right.status) ?? statusOrder.count
                if l != r { return l < r }
                if (left.heat ?? 0) != (right.heat ?? 0) { return (left.heat ?? 0) > (right.heat ?? 0) }
                return left.name.localizedCaseInsensitiveCompare(right.name) == .orderedAscending
            }
        }
        var groups: [GroupNode] = []
        var placed: Set<String> = []
        for group in taxonomy.groupList {
            let members = shown.filter { $0.group == group.key }
            placed.formUnion(members.map(\.key))
            guard group.enabled || !members.isEmpty else { continue }
            groups.append(GroupNode(key: group.key, name: group.name, projects: sorted(members)))
        }
        // A group key the list does not hold (a hand edit) is shown under its own key.
        let strays = Dictionary(grouping: shown.filter { $0.group != nil && !placed.contains($0.key) }) { $0.group! }
        for key in strays.keys.sorted() {
            groups.append(GroupNode(key: key, name: key, projects: sorted(strays[key] ?? [])))
        }
        let ungrouped = shown.filter { $0.group == nil }
        if !ungrouped.isEmpty { groups.append(GroupNode(key: nil, name: "No group", projects: sorted(ungrouped))) }
        let hidden = all.count - shown.count
        return ProjectTree(groups: groups, archivedHidden: hidden > 0 ? hidden : nil)
    }

    // MARK: - entities

    struct EntityLine: Codable, Sendable {
        var key: String
        var kind: String
        var name: String
        var whoToYou: String?
        var organisation: String?
        var role: String?
        var domains: [String]?
        var notes: String?
        var status: String?
        var lastSeen: String?

        enum CodingKeys: String, CodingKey {
            case key, kind, name, organisation, role, domains, notes, status
            case whoToYou = "who_to_you"
            case lastSeen = "last_seen"
        }
    }

    static func entitiesTool(taxonomy: TaxonomyStore) -> MCPTool {
        MCPTool(
            name: "entities",
            title: "The organisations and people Daytrace knows",
            description: """
                The organisations and people in your catalog, as JSON: each with its key, its name, \
                who it is to you in one line, the organisation a person is at and their role, its \
                domains, your notes on it unless you marked them private, its status and the last \
                day it was seen. `kind` narrows to organisation or person. An entity's key is what \
                `create_project` takes as an anchor. \(ownership)
                """,
            inputSchema: .object([
                "type": "object",
                "properties": .object([
                    "kind": .object([
                        "type": "string", "enum": .array(["organisation", "person"]),
                        "description": "Optional: organisation or person.",
                    ]),
                ]),
            ]),
            annotations: .read
        ) { arguments in
            var kind: EntityKind?
            if let raw = arguments.optionalString("kind") {
                guard let parsed = EntityKind(rawValue: raw.lowercased()) else {
                    throw MCPToolError("kind must be \"organisation\" or \"person\" (got \"\(raw)\")")
                }
                kind = parsed
            }
            return try StatsAggregator.prettyJSON(entityLines(taxonomy.current, kind: kind))
        }
    }

    /// Never a private note, and never an email address or a handle: those identify a person
    /// outside this Mac, and an agent needs neither to place them.
    static func entityLines(_ taxonomy: Taxonomy, kind: EntityKind?) -> [EntityLine] {
        taxonomy.entityList
            .filter { kind == nil || $0.kind == kind }
            .map { entity in
                EntityLine(
                    key: entity.key, kind: entity.kind.rawValue, name: entity.name, whoToYou: entity.whoToYou,
                    organisation: entity.organisation, role: entity.role,
                    domains: (entity.domains ?? []).isEmpty ? nil : entity.domains,
                    notes: entity.notesPrivate == true ? nil : entity.notes?.nonEmpty,
                    status: entity.status?.rawValue, lastSeen: entity.lastSeen
                )
            }
            .sorted { ($0.kind, $0.name.lowercased()) < ($1.kind, $1.name.lowercased()) }
    }

    // MARK: - search_projects

    static func searchProjectsTool(
        db: Database, taxonomy: TaxonomyStore, timeZone: TimeZone, settings: LifecycleSettings = .default
    ) -> MCPTool {
        MCPTool(
            name: "search_projects",
            title: "Search your projects, the archive included",
            description: """
                Finds projects in your whole catalog, dormant and archived ones included, by name or \
                spelling, repo, domain, URL prefix, one-line description, or a person or \
                organisation (who they are to you, their role); a project named after a matching \
                organisation is found too. One line per match: its key, name, group, status, last \
                seen, spellings, repos, domains and description, then the matching organisations \
                and people. Call it before `create_project`, and to find an archived project to \
                `revive`. \(ownership)
                """,
            inputSchema: .object([
                "type": "object",
                "properties": .object([
                    "query": .object(["type": "string", "description": "A name, repo, domain, person or words."]),
                ]),
                "required": .array(["query"]),
            ]),
            annotations: .read
        ) { arguments in
            let query = try arguments.requiredString("query", "a name, a repo, a person or words")
            // The curator's own search, so an agent and the curator find the same things.
            let result = CuratorTools(
                db: db, taxonomy: taxonomy, scope: CuratorTools.Scope(days: []), timeZone: timeZone, lifecycle: settings
            ).search(query)
            guard result.ok else { throw MCPToolError("query must have at least two letters") }
            return result.text == "no match"
                ? "No project, organisation or person matches \"\(query)\"."
                : result.text
        }
    }

    // MARK: - Briefs

    /// The brief's line about what happened last stays one line.
    static let lastStepLimit = 200

    static func briefResources(config: Config, db: Database, taxonomy: TaxonomyStore, timeZone: TimeZone) -> MCPResources {
        MCPResources(
            templates: [
                MCPResourceTemplate(
                    uriTemplate: "project://{key}/brief", name: "project-brief", title: "A project's brief",
                    description: "One project from your catalog in a few lines: its group, what it is, "
                        + "the last thing you did on it, its repos, rules and who else it is about."
                ),
            ],
            list: {
                let today = agentToday(timeZone)
                let settings = LifecycleSettings(config: config)
                return taxonomy.current.projectList.filter {
                    isListedForAgents($0, today: today, settings: settings)
                }.map { entry in
                    MCPResource(
                        uri: briefURI(key: entry.key), name: entry.name, title: "\(entry.name): brief",
                        description: entry.about ?? "Your project \(entry.name), in a few lines."
                    )
                }
            },
            read: { uri in
                guard let key = briefKey(uri: uri),
                      let entry = ProjectEntry.lookup(key: key, in: taxonomy.current.projectList)
                else { return nil }
                return try projectBrief(entry, config: config, db: db, taxonomy: taxonomy, timeZone: timeZone)
            }
        )
    }

    /// A short markdown brief: group, status, description, last step, repos, domains, rules and the
    /// organisations and people the project's last day was also about.
    static func projectBrief(
        _ entry: ProjectEntry, config: Config, db: Database, taxonomy: TaxonomyStore, timeZone: TimeZone
    ) throws -> String {
        let current = taxonomy.current
        var lines = ["# \(entry.name)", ""]
        var facts: [String] = []
        if let group = entry.group { facts.append("Group: " + (current.group(key: group)?.name ?? group)) }
        else { facts.append("Group: none") }
        if let status = agentStatus(entry, today: agentToday(timeZone), settings: LifecycleSettings(config: config)) {
            facts.append("Status: " + status)
        }
        if entry.recurring == true { facts.append("Recurring") }
        if let seen = entry.lastSeen { facts.append("Last seen: " + seen) }
        lines.append(facts.joined(separator: ". ") + ".")
        if let about = entry.about?.nonEmpty { lines.append("About: " + oneLine(about)) }
        if let aliases = entry.aliases, !aliases.isEmpty {
            lines.append("Also spelled: " + aliases.prefix(6).joined(separator: ", "))
        }

        let recent = try lastDay(of: entry, config: config, db: db, taxonomy: taxonomy, timeZone: timeZone)
        if let step = recent.lastStep { lines.append("Last step (\(recent.day ?? "")): " + step) }

        let repos = entry.rules?.repos ?? []
        if !repos.isEmpty { lines.append("Repos: " + repos.joined(separator: ", ")) }
        if entry.kind != .house, let domains = entry.domains, !domains.isEmpty {
            lines.append("Domains: " + domains.joined(separator: ", "))
        }
        if let prefixes = entry.rules?.urlPrefixes, !prefixes.isEmpty {
            lines.append("Pages: " + prefixes.joined(separator: ", "))
        }
        let rules = current.catalogRuleList.filter { $0.target == .project(entry.key) }
        if !rules.isEmpty {
            lines.append("Rules: " + rules.prefix(12).map { rule in
                (rule.isNegative ? "never " : "") + rule.kind.rawValue + " \"" + rule.match + "\""
            }.joined(separator: "; "))
        }

        var about: [String] = []
        for entity in current.entityList where entity.kind == .organisation && entry.spellings.contains(where: entity.matches) {
            about.append(entityLabel(entity))
        }
        for ref in recent.alsoAbout {
            let entity = CatalogRef(rawValue: ref).flatMap { $0.kind == .entity ? current.entity(key: $0.key) : nil }
                ?? current.entityList.first { $0.matches(ref) }
            guard let entity else { continue }
            let label = entityLabel(entity)
            if !about.contains(label) { about.append(label) }
        }
        if !about.isEmpty { lines.append("Also about: " + about.prefix(8).joined(separator: "; ")) }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func entityLabel(_ entity: CatalogEntity) -> String {
        var label = "\(entity.name) (\(entity.kind.rawValue)"
        if let who = entity.whoToYou?.nonEmpty { label += ", " + oneLine(who) }
        return label + ")"
    }

    /// The project's last seen day, read through its spans: what the last of them was doing, in the
    /// describer's own words (never a window title or an address), and the other refs its spans
    /// touched. Empty when the project was never seen or that day has no accounting.
    static func lastDay(
        of entry: ProjectEntry, config: Config, db: Database, taxonomy: TaxonomyStore, timeZone: TimeZone
    ) throws -> (day: String?, lastStep: String?, alsoAbout: [String]) {
        guard let day = entry.lastSeen else { return (nil, nil, []) }
        let service = ProjectSpanService(
            db, timeZone: timeZone, taxonomy: taxonomy, baseIntervals: DayAccounting.BaseIntervals(config: config)
        )
        let key = ProjectSpanService.spanKey(for: entry)
        let spans = (try? service.spans(day: day))?.filter { $0.project == key } ?? []
        let alsoAbout = Array(Set(spans.flatMap { $0.alsoAbout ?? [] })).sorted()
        guard let last = spans.max(by: { $0.end < $1.end }) else { return (day, nil, alsoAbout) }
        let evidence = CuratorEvidence(
            db: db, timeZone: timeZone, tick: TimeInterval(DayAccounting.BaseIntervals(config: config).capture)
        )
        let step = try evidence.frames(from: last.start, to: last.end)
            .last { !$0.isSensitive && ($0.summary?.nonEmpty != nil) }
            .flatMap(\.summary)
            .map { String(oneLine($0).prefix(lastStepLimit)) }
        return (day, step, alsoAbout)
    }
}
