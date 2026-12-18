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
/// `curator`; nothing asks the person. In a dry run each write is checked and planned with
/// `apply(dryRun:)` and nothing is saved.
public struct CuratorTools: Sendable {
    /// The run this toolbox serves: the days it curates and the stretches it showed.
    public struct Scope: Sendable, Equatable {
        public var days: [String]
        public var stretches: [String: (from: Date, to: Date)]
        public var dryRun: Bool

        public init(days: [String], stretches: [String: (from: Date, to: Date)] = [:], dryRun: Bool = false) {
            self.days = days
            self.stretches = stretches
            self.dryRun = dryRun
        }

        public static func == (lhs: Scope, rhs: Scope) -> Bool {
            lhs.days == rhs.days && lhs.dryRun == rhs.dryRun && lhs.stretches.keys.sorted() == rhs.stretches.keys.sorted()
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

    public init(
        db: Database, taxonomy: TaxonomyStore, scope: Scope, timeZone: TimeZone = .current,
        tick: TimeInterval = TimeInterval(DayAccounting.BaseIntervals.shipped.capture),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.db = db
        self.taxonomy = taxonomy
        self.scope = scope
        self.timeZone = timeZone
        self.tick = tick
        self.now = now
        self.editor = CatalogEditor(db: db, taxonomy: taxonomy, timeZone: timeZone, now: now)
        self.evidence = CuratorEvidence(db: db, timeZone: timeZone, tick: tick)
    }

    /// Runs one call. Catalog refusals come back as results, never as throws, so the model can
    /// read why; only a storage failure throws.
    public func run(_ call: CuratorCall) throws -> CuratorToolResult {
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
            case .createGroup: return try createGroup(args)
            case .addRule: return try addRule(args)
            case .dropRule: return try dropRule(args)
            case .assign: return try assign(args)
            case .updateEntity: return try updateEntity(args)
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
        let people = current.entityList.filter {
            hit($0.allSpellings + [$0.role, $0.whoToYou] + ($0.domains ?? []) + ($0.handles ?? []))
        }
        let projects = current.projectList.filter { project in
            hit(project.spellings + [project.key, project.about] + (project.domains ?? [])
                + (project.rules?.repos ?? []) + (project.rules?.urlPrefixes ?? []))
                // A person's organisation: projects named after it.
                || people.contains { $0.kind == .organisation && project.matches($0.name) }
        }
        var lines: [String] = []
        for project in projects.prefix(Self.maxSearchResults) {
            var parts = ["project \(project.key): \(project.name)"]
            parts.append("group \(project.group ?? "none")")
            parts.append("status \(project.archivedOn != nil ? "archived" : (project.status?.rawValue ?? "unknown"))")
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
        let change = try editor.apply(operation, actor: .curator, dryRun: scope.dryRun)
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

        var anchored = false
        if let repo = args.repo, !repo.isEmpty {
            guard let normalized = CatalogRuleMatcher.normalized(repo, kind: .repo) else {
                throw CuratorToolError.invalid("repo", "it is not owner/name")
            }
            if let owner = current.projectList.first(where: { ($0.rules?.repos ?? []).contains(normalized) }) {
                return .refused("that repo already belongs to \(owner.key)")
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
            entry.domains = [normalized]
            anchored = true
        }
        if let key = args.entity, !key.isEmpty {
            guard current.entity(key: key) != nil else { throw CatalogEditorError.unknownEntity(key) }
            anchored = true
        }
        if let id = args.ruleId, !id.isEmpty {
            guard current.catalogRuleList.contains(where: { $0.id == id }) else { throw CatalogEditorError.unknownRule(id) }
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

    /// Evidence over the bar's window, ending with the last day this run curates.
    func barTally(for spellings: [String]) throws -> CuratorEvidence.Tally {
        guard let last = scope.days.max(), let end = DayBoundaries.range(day: last, timeZone: timeZone)?.end,
              let firstDay = DayBoundaries.shift(day: last, by: -(CuratorWorkList.hintWindowDays - 1), timeZone: timeZone),
              let start = DayBoundaries.range(day: firstDay, timeZone: timeZone)?.start
        else { return CuratorEvidence.Tally() }
        return CuratorEvidence.tally(for: spellings, in: try evidence.hintTallies(from: start, to: end))
    }

    private func rename(_ args: CuratorArgs) throws -> CuratorToolResult {
        guard let name = args.name, !name.isEmpty else { throw CuratorToolError.missing("name") }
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

    private func createGroup(_ args: CuratorArgs) throws -> CuratorToolResult {
        guard let name = args.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            throw CuratorToolError.missing("name")
        }
        var keys: [String] = []
        for project in args.projects ?? [] {
            let key = try projectKey(project)
            if !keys.contains(key) { keys.append(key) }
        }
        guard keys.count >= 3 else {
            return .refused("a group needs 3 or more existing projects that share a theme; \(keys.count) given")
        }
        let created = try editor.apply(
            .createGroup(ProjectGroup(key: "", name: name, enabled: true)), actor: .curator, dryRun: scope.dryRun
        )
        var changes = [created]
        if !scope.dryRun {
            let groupKey = ProjectEntry.fold(name)
            for key in keys {
                changes.append(try editor.apply(.setGroup(project: key, group: groupKey), actor: .curator))
            }
        }
        let verb = scope.dryRun ? "dry run: " : "done: "
        return CuratorToolResult(ok: true, text: verb + created.summary + " with \(keys.count) projects", changes: changes)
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
            kind: kind, match: normalized, target: target, negative: args.negative ?? false, createdBy: .curator,
            createdAt: CatalogEditor.iso(now())
        )
        return try write(.addRule(rule))
    }

    private func dropRule(_ args: CuratorArgs) throws -> CuratorToolResult {
        guard let id = args.ruleId, !id.isEmpty else { throw CuratorToolError.missing("rule_id") }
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
        let preview = try corrector.assign(from: range.from, to: range.to, project: project, dryRun: true).preview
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
