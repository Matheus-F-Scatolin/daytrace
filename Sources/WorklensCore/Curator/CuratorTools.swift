import Foundation

/// The bar a project must clear before the curator creates it (#51): an anchor, or enough
/// evidence, and a name that stands on its own.
public enum ProjectBar {
    /// About two hours in total…
    public static let minimumMinutes: Double = 120
    /// …over this many different local days.
    public static let minimumDays = 3
    static let maximumWords = 6
    static let maximumLength = 60

    /// Words that name a kind of thing rather than a thing.
    static let generic: Set<String> = [
        "project", "projects", "new project", "side project", "work", "misc", "miscellaneous", "other", "others",
        "unknown", "none", "general", "untitled", "untitled document", "document", "documents", "doc", "docs",
        "file", "files", "folder", "page", "pages", "tab", "tabs", "email", "emails", "mail", "inbox", "meeting",
        "meetings", "call", "calls", "chat", "chats", "message", "messages", "notes", "note", "todo", "to do",
        "tasks", "task", "research", "browsing", "reading", "coding", "writing", "admin", "personal", "home",
        "dashboard", "settings", "terminal", "editor", "browser", "spreadsheet", "presentation", "slides", "video",
        "videos", "music", "news", "social media", "shopping", "planning", "learning", "study", "studies",
        "homework", "code", "app", "apps", "website", "site", "web", "search", "draft", "drafts", "report",
        "reports", "invoice", "invoices", "calendar", "schedule", "break", "lunch", "idle",
    ]

    static let fileSuffix = #"\.(pdf|docx?|xlsx?|pptx?|key|numbers|pages|md|txt|rtf|swift|py|js|ts|tsx|jsx|html?|css|csv|png|jpe?g|gif|json|ya?ml|zip)$"#

    /// Why `name` does not stand on its own as a project name, or nil when it does.
    public static func nameProblem(_ name: String, taxonomy: Taxonomy) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let folded = ProjectEntry.fold(trimmed)
        let letters = folded.filter { $0.isLetter || $0.isNumber }
        guard letters.count >= 3, folded.contains(where: \.isLetter) else { return "the name is too short" }
        guard trimmed.count <= maximumLength, folded.split(separator: " ").count <= maximumWords else {
            return "the name reads like a sentence, not a name"
        }
        if trimmed.contains("/") || trimmed.contains("\\") || trimmed.contains("://") || trimmed.contains("@") {
            return "the name looks like a path, an address or a handle"
        }
        if folded.range(of: fileSuffix, options: .regularExpression) != nil { return "the name looks like a file" }
        if !folded.contains(" "), folded.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)+$"#, options: .regularExpression) != nil {
            return "the name looks like a web address"
        }
        if generic.contains(folded) { return "the name is a generic word" }
        let appNames = taxonomy.apps.flatMap { app in [app.name, app.key] + (app.webApps ?? []).flatMap { [$0.name, $0.key] } }
        if appNames.contains(where: { ProjectEntry.fold($0) == folded }) { return "the name is an app" }
        if taxonomy.groupList.contains(where: { ProjectEntry.fold($0.name) == folded || $0.key == folded }) {
            return "the name is a group"
        }
        return nil
    }

    /// Enough evidence without an anchor.
    public static func evidenceSuffices(_ tally: CuratorEvidence.Tally) -> Bool {
        tally.minutes >= minimumMinutes - 0.5 && tally.days.count >= minimumDays
    }
}

/// What one tool call did, for the next round's prompt and the run's tally.
public struct CuratorToolResult: Sendable, Equatable {
    public var ok: Bool
    /// One line for the model: what happened, or why not.
    public var text: String
    /// The change-log lines the call wrote (or, in a dry run, planned with id 0).
    public var changes: [CatalogChange]

    public init(ok: Bool, text: String, changes: [CatalogChange] = []) {
        self.ok = ok
        self.text = text
        self.changes = changes
    }

    static func refused(_ why: String) -> CuratorToolResult { CuratorToolResult(ok: false, text: "refused: " + why) }
}

/// The curator's tools over the local catalog (#51). Every write goes through `CatalogEditor` as
/// `actor`, which is `curator` for the curator's own runs and `agent:<name>` for the MCP write
/// tools (#52), which reuse these so an agent meets the same bar; nothing asks the person. In a
/// dry run each write is checked and planned with `apply(dryRun:)` and nothing is saved.
public struct CuratorTools: Sendable {
    /// The run this toolbox serves: the days it curates and the stretches it showed.
    public struct Scope: Sendable, Equatable {
        public var days: [String]
        public var stretches: [String: (from: Date, to: Date)]
        /// The prompt's rule handles (`R1`…) → rule ids, which are kept out of the prompt.
        public var rules: [String: String]
        public var dryRun: Bool
        /// Whether a raw rule id is taken too. An agent over MCP names rules by the ids it read;
        /// the curator's own runs only ever see handles.
        public var acceptsRuleIDs: Bool

        public init(
            days: [String], stretches: [String: (from: Date, to: Date)] = [:], rules: [String: String] = [:],
            dryRun: Bool = false, acceptsRuleIDs: Bool = false
        ) {
            self.days = days
            self.stretches = stretches
            self.rules = rules
            self.dryRun = dryRun
            self.acceptsRuleIDs = acceptsRuleIDs
        }

        public static func == (lhs: Scope, rhs: Scope) -> Bool {
            lhs.days == rhs.days && lhs.dryRun == rhs.dryRun && lhs.rules == rhs.rules
                && lhs.acceptsRuleIDs == rhs.acceptsRuleIDs
                && lhs.stretches.keys.sorted() == rhs.stretches.keys.sorted()
        }

        /// The rule id a `rule_id` argument names: a handle the prompt listed, or for an agent a
        /// raw id. The curator never gets a raw id through, so it cannot reach a rule it was not
        /// shown (one of yours, or a "never again" rule an undo left).
        func ruleID(_ value: String) throws -> String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if let id = rules[trimmed] ?? rules[trimmed.uppercased()] { return id }
            if acceptsRuleIDs, !trimmed.isEmpty { return trimmed }
            throw CuratorToolError.invalid("rule_id", "use an R number from the work list")
        }
    }

    static let maxSearchResults = 15

    private let db: Database
    private let taxonomy: TaxonomyStore
    private let editor: CatalogEditor
    private let evidence: CuratorEvidence
    private let timeZone: TimeZone
    private let now: @Sendable () -> Date
    private let tick: TimeInterval
    public let scope: Scope
    /// The catalog as it was when the run began. An entity counts as an anchor only as it stood
    /// then, so a spelling the curator adds in this run cannot anchor a project it creates.
    private let baseline: Taxonomy

    /// Whether the curator may drop `rule`: never one you wrote, and never a negative rule it did
    /// not write itself (the "never again" rule an undo leaves is yours to drop).
    public static func mayDrop(_ rule: CatalogRule) -> Bool {
        guard rule.createdBy != .user else { return false }
        return !rule.isNegative || rule.createdBy == .curator
    }
    /// Who the change log names for every write.
    public let actor: CatalogActor
    /// The PROJECT_* thresholds `search` reads a status with, so it says what `projects` says.
    private let lifecycle: LifecycleSettings

    public init(
        db: Database, taxonomy: TaxonomyStore, scope: Scope, timeZone: TimeZone = .current,
        tick: TimeInterval = TimeInterval(DayAccounting.BaseIntervals.shipped.capture),
        now: @escaping @Sendable () -> Date = { Date() }, actor: CatalogActor = .curator,
        lifecycle: LifecycleSettings = .default
    ) {
        self.actor = actor
        self.lifecycle = lifecycle
        self.db = db
        self.taxonomy = taxonomy
        self.scope = scope
        self.timeZone = timeZone
        self.tick = tick
        self.now = now
        self.editor = CatalogEditor(db: db, taxonomy: taxonomy, timeZone: timeZone, now: now)
        self.evidence = CuratorEvidence(db: db, timeZone: timeZone, tick: tick)
        self.baseline = taxonomy.current
    }

    /// The refusal a write gets once the run's cap is reached.
    public static let capRefusal = "this run's write cap is reached"

    /// Runs one call. Catalog refusals come back as results, never as throws, so the model can
    /// read why; only a storage failure throws. `writesLeft` is what the run's cap still allows:
    /// a call that would need more change lines than that is refused whole.
    public func run(_ call: CuratorCall, writesLeft: Int = .max) throws -> CuratorToolResult {
        if call.tool.writes, writesLeft < 1 { return .refused(Self.capRefusal) }
        if call.tool.agentOnly, actor == .curator { return .refused("that tool is not the curator's") }
        let args = call.args
        do {
            switch call.tool {
            case .searchProjects: return search(args.query ?? args.name ?? "")
            case .revive: return try write(.revive(project: try projectKey(args.project)))
            case .archive: return try write(.archive(project: try projectKey(args.project)))
            case .createProject: return try createProject(args)
            case .merge: return try write(.merge(source: try projectKey(args.project), into: try projectKey(args.into)))
            case .rename: return try rename(args)
            case .setGroup:
                let group = args.group.map(CatalogDraft.trimmed)
                let key = (group == nil || group == "" || group == "none") ? nil : group
                return try write(.setGroup(project: try projectKey(args.project), group: key))
            case .createGroup: return try createGroup(args, writesLeft: writesLeft)
            case .addRule: return try addRule(args)
            case .dropRule: return try dropRule(args)
            case .assign: return try assign(args)
            case .updateEntity: return try updateEntity(args)
            case .makeOrganisation: return try makeOrganisation(args)
            case .notAProject: return try notAProject(args)
            }
        } catch let error as CatalogEditorError {
            return .refused(error.description)
        } catch let error as CuratorToolError {
            return .refused(error.description)
        } catch let error as ProjectCatalogError {
            return .refused("\(error)")
        } catch let error as ProjectCorrectionError {
            return .refused(error.description)
        }
    }

    // MARK: Reads

    func search(_ query: String) -> CuratorToolResult {
        let folded = ProjectEntry.fold(query)
        guard folded.count >= 2 else { return .refused("the query is empty") }
        let current = taxonomy.current
        func hit(_ values: [String?]) -> Bool {
            values.compactMap { $0 }.contains { ProjectEntry.fold($0).contains(folded) }
        }
        // A person is matched on what `entities` shows: never a handle or an email address, which
        // identify them outside this Mac, so the search cannot confirm one a letter at a time.
        let people = current.entityList.filter { (entity: CatalogEntity) -> Bool in
            var values: [String?] = entity.allSpellings.map { Optional($0) }
            values.append(entity.role)
            values.append(entity.whoToYou)
            values += (entity.domains ?? []).map { Optional($0) }
            return hit(values.filter { !($0?.contains("@") ?? false) })
        }
        // Spelled out step by step: as one expression the release build gives up type-checking it.
        let projects = current.projectList.filter { (project: ProjectEntry) -> Bool in
            var values: [String?] = project.spellings.map { Optional($0) }
            values.append(project.key)
            values.append(project.about)
            values += (project.domains ?? []).map { Optional($0) }
            values += (project.rules?.repos ?? []).map { Optional($0) }
            values += (project.rules?.urlPrefixes ?? []).map { Optional($0) }
            if hit(values) { return true }
            // A person's organisation: projects named after it.
            return people.contains { $0.kind == .organisation && project.matches($0.name) }
        }
        var lines: [String] = []
        for project in projects.prefix(Self.maxSearchResults) {
            var parts = ["project \(project.key): \(project.name)"]
            parts.append("group \(project.group ?? "none")")
            // Hand-set days count before the next refresh, so a revival shows at once (#52).
            let today = DayBoundaries.dayString(now(), timeZone: timeZone)
            let status = ProjectLifecycle.effectiveStatus(project, today: today, settings: lifecycle)
            parts.append("status \(status?.rawValue ?? "unknown")")
            if let seen = project.lastSeen { parts.append("last seen \(seen)") }
            if let aliases = project.aliases, !aliases.isEmpty { parts.append("aliases " + aliases.prefix(5).joined(separator: ", ")) }
            if let repos = project.rules?.repos, !repos.isEmpty { parts.append("repos " + repos.joined(separator: ", ")) }
            if let domains = project.domains, !domains.isEmpty { parts.append("domains " + domains.joined(separator: ", ")) }
            if let about = project.about { parts.append("about: " + about) }
            lines.append(parts.joined(separator: "; "))
        }
        for entity in people.prefix(Self.maxSearchResults) {
            var parts = ["\(entity.kind.rawValue) \(entity.key): \(entity.name)"]
            if let line = entity.whoToYou { parts.append("who: " + line) }
            if let org = entity.organisation { parts.append("at \(org)") }
            lines.append(parts.joined(separator: "; "))
        }
        guard !lines.isEmpty else { return CuratorToolResult(ok: true, text: "no match") }
        return CuratorToolResult(ok: true, text: lines.joined(separator: "\n"))
    }

    // MARK: Writes

    private func write(_ operation: CatalogOperation) throws -> CuratorToolResult {
        let change = try editor.apply(operation, actor: actor, dryRun: scope.dryRun)
        return CuratorToolResult(ok: true, text: (scope.dryRun ? "dry run: " : "done: ") + change.summary, changes: [change])
    }

    private func createProject(_ args: CuratorArgs) throws -> CuratorToolResult {
        guard let name = args.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            throw CuratorToolError.missing("name")
        }
        let current = taxonomy.current
        if let problem = ProjectBar.nameProblem(name, taxonomy: current) { return .refused(problem) }
        var entry = ProjectEntry(key: "", name: name, aliases: args.aliases, group: args.group.map(CatalogDraft.trimmed))
        if entry.group == "" || entry.group == "none" { entry.group = nil }

        // An anchor counts only when it ties to this project and to what you did: a repo or a
        // domain you had on screen in the bar's window, an entity named like the project, or a
        // rule whose match is the project's name. An anchor that ties to nothing is refused
        // rather than falling back to the evidence, so the model learns what an anchor is.
        let spellings = [name] + (args.aliases ?? [])
        let folded = Set(spellings.map(ProjectEntry.fold).filter { !$0.isEmpty })
        let window = barWindow()
        var anchored = false
        if let repo = args.repo, !repo.isEmpty {
            guard let normalized = CatalogRuleMatcher.normalized(repo, kind: .repo) else {
                throw CuratorToolError.invalid("repo", "it is not owner/name")
            }
            if let owner = current.projectList.first(where: { ($0.rules?.repos ?? []).contains(normalized) }) {
                return .refused("that repo already belongs to \(owner.key)")
            }
            guard let window, try evidence.repoSeen(normalized, from: window.start, to: window.end) else {
                return .refused("that repo was not on screen in the last \(CuratorWorkList.hintWindowDays) days")
            }
            entry.rules = ProjectRules(repos: [normalized])
            anchored = true
        }
        if let domain = args.domain, !domain.isEmpty {
            guard let normalized = CatalogRuleMatcher.normalized(domain, kind: .domain) else {
                throw CuratorToolError.invalid("domain", "it is not a domain")
            }
            if let owner = current.projectList.first(where: { ($0.domains ?? []).contains(normalized) }) {
                return .refused("that domain already belongs to \(owner.key)")
            }
            guard let window, try evidence.domainSeen(normalized, from: window.start, to: window.end) else {
                return .refused("that domain was not on screen in the last \(CuratorWorkList.hintWindowDays) days")
            }
            entry.domains = [normalized]
            anchored = true
        }
        if let key = args.entity, !key.isEmpty {
            guard current.entity(key: key) != nil else { throw CatalogEditorError.unknownEntity(key) }
            // The project answers to the entity's name, which is the link `search_projects` follows.
            // Only the names the entity had before this run count.
            guard let entity = baseline.entity(key: key), spellings.contains(where: entity.matches) else {
                return .refused("\(key) is named otherwise; an entity anchors only a project named after it")
            }
            anchored = true
        }
        if let handle = args.ruleId, !handle.isEmpty {
            let id = try scope.ruleID(handle)
            guard let rule = current.catalogRuleList.first(where: { $0.id == id }) else {
                throw CatalogEditorError.unknownRule(handle)
            }
            guard !rule.isNegative, Self.ruleNames(rule, oneOf: folded) else {
                return .refused("rule \(handle) does not match the project's name, so it is no anchor for it")
            }
            anchored = true
        }
        if !anchored {
            let tally = try barTally(for: [name] + (args.aliases ?? []))
            guard ProjectBar.evidenceSuffices(tally) else {
                return .refused(
                    "below the bar: no anchor, and \(Int(tally.minutes.rounded())) min over \(tally.days.count) days "
                        + "(about \(Int(ProjectBar.minimumMinutes)) min over \(ProjectBar.minimumDays)+ days needed)"
                )
            }
        }
        return try write(.createProject(entry))
    }

    /// The bar's window: `hintWindowDays` local days ending with the last day this run curates.
    func barWindow() -> (start: Date, end: Date)? {
        guard let last = scope.days.max(), let end = DayBoundaries.range(day: last, timeZone: timeZone)?.end,
              let firstDay = DayBoundaries.shift(day: last, by: -(CuratorWorkList.hintWindowDays - 1), timeZone: timeZone),
              let start = DayBoundaries.range(day: firstDay, timeZone: timeZone)?.start
        else { return nil }
        return (start, end)
    }

    /// Evidence over the bar's window.
    func barTally(for spellings: [String]) throws -> CuratorEvidence.Tally {
        guard let window = barWindow() else { return CuratorEvidence.Tally() }
        return CuratorEvidence.tally(for: spellings, in: try evidence.hintTallies(from: window.start, to: window.end))
    }

    /// A rule names a project when its match is one of the project's folded spellings: the whole
    /// match for a title, keyword or app rule, the name half of `owner/name` for a repo rule.
    static func ruleNames(_ rule: CatalogRule, oneOf folded: Set<String>) -> Bool {
        switch rule.kind {
        case .title, .keyword, .app:
            return folded.contains(ProjectEntry.fold(rule.match))
        case .repo:
            guard let name = rule.match.split(separator: "/").last else { return false }
            let text = String(name)
            return folded.contains(ProjectEntry.fold(text))
                || folded.contains(ProjectEntry.fold(text.replacingOccurrences(of: "-", with: " ")))
        case .url, .domain, .stretch:
            return false
        }
    }

    /// A project's, group's or entity's name; for a project, an agent may also give it a new key
    /// (`key`), its old key staying an alias (`CatalogOperation.rekey`). The curator keeps keys as
    /// they are.
    private func rename(_ args: CuratorArgs) throws -> CuratorToolResult {
        let name = args.name.map(CatalogDraft.trimmed).flatMap { $0.isEmpty ? nil : $0 }
        let newKey = args.key.map(CatalogDraft.trimmed).flatMap { $0.isEmpty ? nil : $0 }
        if let newKey {
            guard actor != .curator else { return .refused("the curator does not change a project's key") }
            guard let project = args.project, !project.isEmpty else {
                return .refused("only a project has a key to change; name the project")
            }
            let key = try projectKey(project)
            if let name, let current = taxonomy.current.projectList.first(where: { $0.key == key }),
               ProjectEntry.fold(name) != ProjectEntry.fold(current.name),
               let problem = ProjectBar.nameProblem(name, taxonomy: taxonomy.current) {
                return .refused(problem)
            }
            return try write(.rekey(project: key, key: newKey, name: name))
        }
        guard let name else { throw CuratorToolError.missing(actor == .curator ? "name" : "name or key") }
        let ref: CatalogRef
        if let project = args.project, !project.isEmpty {
            ref = .project(try projectKey(project))
            if let problem = ProjectBar.nameProblem(name, taxonomy: taxonomy.current) { return .refused(problem) }
        } else if let group = args.group, !group.isEmpty {
            ref = .group(group)
        } else if let entity = args.entity, !entity.isEmpty {
            ref = .entity(entity)
        } else {
            throw CuratorToolError.missing("project, group or entity")
        }
        return try write(.rename(ref, to: name))
    }

    private func createGroup(_ args: CuratorArgs, writesLeft: Int) throws -> CuratorToolResult {
        guard let name = args.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            throw CuratorToolError.missing("name")
        }
        var keys: [String] = []
        for project in args.projects ?? [] {
            let key = try projectKey(project)
            if !keys.contains(key) { keys.append(key) }
        }
        // The curator gathers a theme it saw; an agent acts for the person, who may want a group
        // of one.
        guard keys.count >= Self.minimumGroupSize(for: actor) else {
            if actor == .curator {
                return .refused("a group needs 3 or more existing projects that share a theme; \(keys.count) given")
            }
            return .refused("name at least one project to move into the group")
        }
        if actor != .curator { return try createGroupInOneLine(name: name, keys: keys) }
        // One line for the group and one per project moved into it, all inside the cap or none.
        guard keys.count + 1 <= writesLeft else {
            return .refused(
                Self.capRefusal + " for this: the group and its \(keys.count) projects need \(keys.count + 1) changes, "
                    + "\(writesLeft) left"
            )
        }
        let created = try editor.apply(
            .createGroup(ProjectGroup(key: "", name: name, enabled: true)), actor: actor, dryRun: scope.dryRun
        )
        var changes = [created]
        let groupKey = ProjectEntry.fold(name)
        for key in keys {
            if scope.dryRun {
                // The group is not saved, so the editor cannot plan these; they are counted all the same.
                let project = taxonomy.current.projectList.first { $0.key == key }?.name ?? key
                changes.append(CatalogChange(
                    id: 0, at: now(), actor: actor, action: .setGroup, summary: "Moved \(project) to \(name)",
                    before: "", after: ""
                ))
            } else {
                changes.append(try editor.apply(.setGroup(project: key, group: groupKey), actor: actor))
            }
        }
        let verb = scope.dryRun ? "dry run: " : "done: "
        return CuratorToolResult(ok: true, text: verb + created.summary + " with \(keys.count) projects", changes: changes)
    }

    /// How many projects a new group needs: 3 for the curator, 1 for anyone else (#52).
    static func minimumGroupSize(for actor: CatalogActor) -> Int { actor == .curator ? 3 : 1 }

    /// An agent's group: the group and every project moved into it as one line, so one `undo`
    /// takes it all back, and a dry run plans the moves against the group it would create.
    private func createGroupInOneLine(name: String, keys: [String]) throws -> CuratorToolResult {
        let projects = taxonomy.current.projectList
        let names = keys.map { key in projects.first { $0.key == key }?.name ?? key }
        let list = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names.last!
        let groupKey = ProjectEntry.fold(name)
        let operation = CatalogOperation.batch(
            [.createGroup(ProjectGroup(key: "", name: name, enabled: true))]
                + keys.map { .setGroup(project: $0, group: groupKey) },
            action: .create, summary: "Created group \(name) with \(list)"
        )
        return try write(operation)
    }

    /// An agent's `make_organisation` (#52): the project becomes an organisation, or joins the one
    /// that has its name, as one line (`CatalogMigration.organisationPlan(for:in:stamp:agent:)`): a
    /// new organisation keeps the project's group, and a never-again rule keeps the curator from
    /// learning it back as a project.
    private func makeOrganisation(_ args: CuratorArgs) throws -> CuratorToolResult {
        let entry = try projectEntry(args.project)
        if entry.kind == .house { return .refused("\(entry.key) is your workplace, which stays a project") }
        if !ProjectRuleKind.repo.values(on: entry).isEmpty || !ProjectRuleKind.urlPrefix.values(on: entry).isEmpty {
            return .refused(
                "\(entry.key) has repo or URL rules of its own, which an organisation cannot keep, so it stays a "
                    + "project. Ask the person to remove those rules in Daytrace first."
            )
        }
        if let refusal = try timeFiled(under: entry.key) { return refusal }
        return try write(CatalogMigration.organisationPlan(
            for: entry, in: taxonomy.current, stamp: CatalogEditor.iso(now()), agent: actor
        ))
    }

    /// An agent's `not_a_project` (#52): the project leaves the list as an app or an activity, with
    /// a rule that keeps it from being learned again, as one line
    /// (`CatalogMigration.nonProjectPlan(for:in:reason:actor:stamp:)`).
    private func notAProject(_ args: CuratorArgs) throws -> CuratorToolResult {
        let raw = args.isA?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        guard let reason = CatalogMigration.NonProject(rawValue: raw) else {
            throw CuratorToolError.invalid("is", "say whether it is an app or an activity")
        }
        let entry = try projectEntry(args.project)
        if entry.kind == .house { return .refused("\(entry.key) is your workplace, which stays a project") }
        if let refusal = try timeFiled(under: entry.key) { return refusal }
        return try write(CatalogMigration.nonProjectPlan(
            for: entry, in: taxonomy.current, reason: reason, actor: actor, stamp: CatalogEditor.iso(now())
        ))
    }

    /// The refusal for taking a project out while time is filed under it: the editor would refuse
    /// too, but this one says what to do.
    private func timeFiled(under key: String) throws -> CuratorToolResult? {
        let count = try db.writer.read { db in try ProjectAssignmentStore.rows(db, projectKey: key).count }
        guard count > 0 else { return nil }
        let stretches = count == 1 ? "1 stretch is" : "\(count) stretches are"
        return .refused(
            "\(stretches) filed under \(key), so it stays a project. Merge it into another project to keep that time "
                + "there, or ask the person to move those stretches in Daytrace first."
        )
    }

    private func addRule(_ args: CuratorArgs) throws -> CuratorToolResult {
        guard let kindName = args.ruleKind, let kind = CatalogRuleKind(rawValue: kindName.lowercased()), kind != .stretch else {
            throw CuratorToolError.invalid("rule_kind", "use title, keyword, app, url, domain or repo")
        }
        guard let match = args.match, let normalized = CatalogRuleMatcher.normalized(match, kind: kind) else {
            throw CuratorToolError.invalid("match", "it is not a usable \(kind.rawValue)")
        }
        let target: CatalogRef
        if let raw = args.target, let ref = CatalogRef(rawValue: raw) {
            target = ref.kind == .project ? .project(try projectKey(ref.key)) : ref
        } else if let project = args.project {
            target = .project(try projectKey(project))
        } else {
            throw CuratorToolError.missing("target")
        }
        let rule = CatalogRule(
            kind: kind, match: normalized, target: target, negative: args.negative ?? false, createdBy: actor,
            createdAt: CatalogEditor.iso(now())
        )
        return try write(.addRule(rule))
    }

    private func dropRule(_ args: CuratorArgs) throws -> CuratorToolResult {
        guard let handle = args.ruleId, !handle.isEmpty else { throw CuratorToolError.missing("rule_id") }
        let id = try scope.ruleID(handle)
        guard let rule = taxonomy.current.catalogRuleList.first(where: { $0.id == id }) else {
            throw CatalogEditorError.unknownRule(handle)
        }
        guard Self.mayDrop(rule) else {
            return .refused(rule.createdBy == .user ? "the person wrote that rule" : "an undo left that rule, so only the person drops it")
        }
        let result = try write(.dropRule(id: id))
        if !scope.dryRun { try RuleVoteStore(db).clear(ruleID: id) }
        return result
    }

    /// Re-sorts one stretch: only inside the days this run curates, never over time you filed
    /// yourself, and only after a dry run through the allocator shows it moves something.
    private func assign(_ args: CuratorArgs) throws -> CuratorToolResult {
        let project = try projectKey(args.project)
        let range: (from: Date, to: Date)
        if let id = args.stretch, !id.isEmpty {
            guard let known = scope.stretches[id] else { throw CuratorToolError.invalid("stretch", "there is no \(id)") }
            range = known
        } else if let from = args.from.flatMap(Self.instant), let to = args.to.flatMap(Self.instant) {
            range = (from, to)
        } else {
            throw CuratorToolError.missing("stretch, or from and to")
        }
        guard range.from < range.to else { throw CatalogEditorError.emptyRange }
        let ranges = scope.days.compactMap { DayBoundaries.range(day: $0, timeZone: timeZone) }
        guard let start = ranges.map(\.start).min(), let end = ranges.map(\.end).max(),
              range.from >= start, range.to <= min(end, now())
        else { return .refused("the stretch is outside the days being curated") }
        let store = ProjectAssignmentStore(db)
        if try store.overlapping(from: range.from, to: range.to).contains(where: { $0.createdBy == .user }) {
            return .refused("you filed part of that time yourself")
        }
        let blocked = taxonomy.current.catalogRuleList.contains { rule in
            guard rule.isNegative, rule.kind == .stretch, rule.target == .project(project),
                  let stretch = CatalogRuleMatcher.stretch(rule.match) else { return false }
            return stretch.from < range.to && range.from < stretch.to
        }
        if blocked { return .refused("that time was taken off this project before") }

        let corrector = ProjectCorrector(db: db, taxonomy: taxonomy, timeZone: timeZone, now: now)
        // Previewed as the curator's row, so it meets the same negative rules the saved one will.
        let preview = try corrector.assign(
            from: range.from, to: range.to, project: project, dryRun: true, createdBy: .curator
        ).preview
        guard preview.minutesMoved > 0 else { return .refused("that would move no time") }
        var result = try write(.assign(from: range.from, to: range.to, project: project))
        result.text += " (\(preview.minutesMoved) min)"
        return result
    }

    private func updateEntity(_ args: CuratorArgs) throws -> CuratorToolResult {
        guard let key = args.entity, !key.isEmpty else { throw CuratorToolError.missing("entity") }
        guard let entity = taxonomy.current.entity(key: key) else { throw CatalogEditorError.unknownEntity(key) }
        var patch = CatalogEntityPatch()
        if let line = args.whoToYou?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty {
            patch.whoToYou = line
        }
        // Added to what is there; the curator never takes a spelling or a link away.
        if let spellings = args.spellings, !spellings.isEmpty {
            patch.spellings = (entity.spellings ?? []) + spellings
        }
        if let domains = args.domains, !domains.isEmpty { patch.domains = (entity.domains ?? []) + domains }
        if let handles = args.handles, !handles.isEmpty { patch.handles = (entity.handles ?? []) + handles }
        if let website = args.website, !website.isEmpty, entity.website == nil { patch.website = website }
        guard patch != CatalogEntityPatch() else { throw CuratorToolError.missing("who_to_you, spellings or links") }
        return try write(.updateEntity(key: key, patch))
    }

    // MARK: Helpers

    /// The project `value` names: a key, or a spelling of one project.
    private func projectEntry(_ value: String?) throws -> ProjectEntry {
        let key = try projectKey(value)
        guard let entry = taxonomy.current.projectList.first(where: { $0.key == key }) else {
            throw CatalogEditorError.unknownProject(key)
        }
        return entry
    }

    /// The catalog key `value` names: a key, or a spelling of one project.
    private func projectKey(_ value: String?) throws -> String {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            throw CuratorToolError.missing("project")
        }
        guard let entry = ProjectEntry.lookup(key: value, in: taxonomy.current.projectList) else {
            throw CatalogEditorError.unknownProject(value)
        }
        return entry.key
    }

    static func instant(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}

public enum CuratorToolError: Error, Equatable, CustomStringConvertible {
    case missing(String)
    case invalid(String, String)

    public var description: String {
        switch self {
        case let .missing(field): "\(field) is missing"
        case let .invalid(field, why): "\(field) is not usable: \(why)"
        }
    }
}
