import Foundation

// MARK: - Schema

/// The user-editable list of apps, the web apps that live inside a browser, and the tasks a
/// person does in each. It exists so the describer classifies into a small stable vocabulary
/// instead of inventing a new label for every frame.
public struct Taxonomy: Codable, Sendable, Equatable {
    public var version: Int
    public var apps: [AppEntry]
    public var universalTasks: [TaskEntry]
    /// The canonical projects the describer's `project_hint` is folded onto (#90). Optional so a
    /// taxonomy.json written before #90 still decodes, and empty in the seed: the list is the
    /// user's, learned from what the days actually contained rather than shipped.
    public var projects: [ProjectEntry]?
    /// Email domains a meeting never counts toward (#318): `projects forget company:<domain>`
    /// adds one, and the hand edit is the way to take it back. Nil in every older file.
    public var ignoredDomains: [String]?
    /// The catalog schema (#50): nil in every file written before v4, which reads unchanged.
    /// `TaxonomyStore.save` stamps `Taxonomy.currentSchemaVersion`. Not `version`, which counts saves.
    public var schemaVersion: Int?
    /// Who the work is for (#50); nil until the first v4 save writes the presets.
    public var groups: [ProjectGroup]?
    /// Organisations and people (#50). Never projects.
    public var entities: [CatalogEntity]?
    /// Title, keyword, app, URL, domain and repo rules, negative ones included (#50). The older
    /// per-project `domains` and `rules` still count.
    public var catalogRules: [CatalogRule]?
    /// Pairs an undone merge said to keep apart (#50).
    public var neverMerge: [NeverMergePair]?
    /// Folded spellings of forgotten entities: never learned again (#50).
    public var forgottenEntities: [String]?

    public init(
        version: Int,
        apps: [AppEntry],
        universalTasks: [TaskEntry],
        projects: [ProjectEntry]? = nil,
        ignoredDomains: [String]? = nil,
        schemaVersion: Int? = nil,
        groups: [ProjectGroup]? = nil,
        entities: [CatalogEntity]? = nil,
        catalogRules: [CatalogRule]? = nil,
        neverMerge: [NeverMergePair]? = nil,
        forgottenEntities: [String]? = nil
    ) {
        self.version = version
        self.apps = apps
        self.universalTasks = universalTasks
        self.projects = projects
        self.ignoredDomains = ignoredDomains
        self.schemaVersion = schemaVersion
        self.groups = groups
        self.entities = entities
        self.catalogRules = catalogRules
        self.neverMerge = neverMerge
        self.forgottenEntities = forgottenEntities
    }
}

/// One project — a company, a deal, a side thing — under the one name a report should use for it.
///
/// The describer spells the same project several ways because the screen does ("Riverbend Capital
/// Group" on the deck, "Riverbend Capital" in the tab title); `ProjectNames` clusters those, and this
/// entry is where the winning spelling is pinned so tomorrow agrees with today. Aliases grow
/// automatically (`ProjectLearning`) and are edited by hand when the guess was wrong.
public struct ProjectEntry: Codable, Sendable, Equatable {
    /// Stable identifier, folded: what `DailyStats.byProject` is keyed on across days.
    public var key: String
    /// The spelling to print.
    public var name: String
    /// Other spellings that mean this project. Never shown in a report.
    public var aliases: [String]?
    /// What sort of project this is (#315): a label the describer is told, never a score. Nil on
    /// every entry written before it existed, and on any entry nobody has marked.
    public var kind: ProjectKind?
    /// Email domains that are this project's (#318): a meeting with one of them on the invite
    /// counts toward this entry by the `yours` rule. On the house entry they are your own
    /// domains and never count. `projects merge` carries them; nil on every older entry.
    public var domains: [String]?
    /// Repo and URL-prefix rules you wrote (#324); a domain rule is a row in `domains`. Nil on
    /// every older entry.
    public var rules: ProjectRules?
    /// The group this project is in (#50), by `ProjectGroup.key`. Nil: not placed yet.
    public var group: String?
    /// Recomputed in housekeeping by `ProjectLifecycle` (#50); nil until the first recompute.
    public var status: ProjectStatus?
    /// A recurring project never goes stale while its rhythm holds (#50).
    public var recurring: Bool?
    /// For events: the local day (`YYYY-MM-DD`) after which it is archived (#50).
    public var endsOn: String?
    /// `learner`, `curator`, `agent:<name>`, `user` or `migration` (#50). Nil on older entries.
    public var createdBy: CatalogActor?
    /// A one-line description, for an agent's brief (#52).
    public var about: String?
    /// The local day it was archived by hand; any later evidence revives it (#50).
    public var archivedOn: String?
    /// The local day it was last revived; counts as a full day of evidence (#50).
    public var revivedOn: String?
    /// Computed with `status`: the last local day with any evidence, and the decayed heat.
    public var lastSeen: String?
    public var heat: Double?

    public init(
        key: String, name: String, aliases: [String]? = nil, kind: ProjectKind? = nil,
        domains: [String]? = nil, rules: ProjectRules? = nil, group: String? = nil,
        status: ProjectStatus? = nil, recurring: Bool? = nil, endsOn: String? = nil,
        createdBy: CatalogActor? = nil, about: String? = nil, archivedOn: String? = nil,
        revivedOn: String? = nil, lastSeen: String? = nil, heat: Double? = nil
    ) {
        self.key = key
        self.name = name
        self.aliases = aliases
        self.kind = kind
        self.domains = domains
        self.rules = rules
        self.group = group
        self.status = status
        self.recurring = recurring
        self.endsOn = endsOn
        self.createdBy = createdBy
        self.about = about
        self.archivedOn = archivedOn
        self.revivedOn = revivedOn
        self.lastSeen = lastSeen
        self.heat = heat
    }

    /// The entry a describer's `project_key` names: the key itself, then any entry that answers
    /// to it as a spelling. A key merged into another stays resolvable that way, because
    /// `ProjectCatalog.merge` keeps the source key as an alias of the target.
    public static func lookup(key: String, in projects: [ProjectEntry]) -> ProjectEntry? {
        projects.first { $0.key == key } ?? projects.first { $0.matches(key) }
    }

    /// Every spelling this project answers to, the name first.
    public var spellings: [String] { [name] + (aliases ?? []) }

    /// The aliases with each spelling once, the first way it was written: older catalogs hold some
    /// twice, differing only in case. What a list of them shows.
    public var distinctAliases: [String] { ProjectEntry.distinct(aliases ?? []) }

    /// `spellings` with each one once, the first way it was written.
    static func distinct(_ spellings: [String]) -> [String] {
        var seen: Set<String> = []
        return spellings.filter { seen.insert(fold($0)).inserted }
    }

    /// `projects` as they are written: an entry that differs from the one in `old` drops its repeated
    /// aliases on the way. An entry nobody touched stays as it is.
    static func tidied(_ projects: [ProjectEntry], changedFrom old: [ProjectEntry]) -> [ProjectEntry] {
        projects.map { project in
            let distinct = project.distinctAliases
            guard distinct.count < (project.aliases ?? []).count, !old.contains(project) else { return project }
            var project = project
            project.aliases = distinct
            return project
        }
    }

    /// Does `candidate` name this project? Case-, diacritic- and whitespace-insensitive, because
    /// the hint is free text off a screen: "riverbend capital  group" and "Riverbénd Capital Group" are
    /// the same answer.
    public func matches(_ candidate: String) -> Bool {
        let folded = ProjectEntry.fold(candidate)
        guard !folded.isEmpty else { return false }
        return folded == ProjectEntry.fold(key) || spellings.contains { ProjectEntry.fold($0) == folded }
    }

    /// Lowercased, unaccented, with every run of whitespace collapsed to one space.
    public static func fold(_ text: String) -> String {
        text
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}

/// The three sorts of project the catalog tells apart (#315). `house` is the firm you work at,
/// and at most one entry may carry it; `company` is a deal or a portfolio company; `side` is a
/// personal project.
public enum ProjectKind: String, Codable, Sendable, Equatable, CaseIterable {
    case house
    case company
    case side
}

public struct AppEntry: Codable, Sendable, Equatable {
    public var key: String
    public var name: String
    public var category: String
    public var bundleIds: [String]
    public var tasks: [TaskEntry]
    public var webApps: [WebAppEntry]?

    public init(
        key: String,
        name: String,
        category: String,
        bundleIds: [String],
        tasks: [TaskEntry],
        webApps: [WebAppEntry]? = nil
    ) {
        self.key = key
        self.name = name
        self.category = category
        self.bundleIds = bundleIds
        self.tasks = tasks
        self.webApps = webApps
    }
}

/// A site that deserves its own key even though it runs inside a browser (Gmail, GitHub, …).
public struct WebAppEntry: Codable, Sendable, Equatable {
    public var key: String
    public var name: String
    public var category: String
    /// `host` or `host/path-prefix`, e.g. `docs.google.com/spreadsheets`.
    public var urlPatterns: [String]
    public var tasks: [TaskEntry]

    public init(key: String, name: String, category: String, urlPatterns: [String], tasks: [TaskEntry]) {
        self.key = key
        self.name = name
        self.category = category
        self.urlPatterns = urlPatterns
        self.tasks = tasks
    }
}

public struct TaskEntry: Codable, Sendable, Equatable {
    public var key: String
    public var description: String
    /// Other names that mean this task (schema v2, added by #25).
    ///
    /// An alias absorbs a synonym without inventing a new key: a frame labelled
    /// `scheduling_followups` is really `writing_email`, and the alias says so, so the frame
    /// keeps a real task instead of falling to `other`. Aliases are never shown to the model —
    /// the prompt lists keys only, and the vocabulary must stay small.
    public var aliases: [String]?

    public init(key: String, description: String, aliases: [String]? = nil) {
        self.key = key
        self.description = description
        self.aliases = aliases
    }

    /// Does `candidate` name this task, by key or by alias?
    public func matches(_ candidate: String) -> Bool {
        key == candidate || (aliases?.contains(candidate) ?? false)
    }
}

/// What the frame's metadata resolved to: one app (or web app) and the tasks it allows.
public struct ResolvedApp: Sendable, Equatable {
    public let appKey: String
    public let name: String
    public let category: String
    public let tasks: [TaskEntry]
    public let isWebApp: Bool

    public init(appKey: String, name: String, category: String, tasks: [TaskEntry], isWebApp: Bool) {
        self.appKey = appKey
        self.name = name
        self.category = category
        self.tasks = tasks
        self.isWebApp = isWebApp
    }
}

// MARK: - Coding

public extension Taxonomy {
    /// Snake_case in the file, camelCase in Swift — one decoder so every call site agrees.
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    static func decode(_ data: Data) throws -> Taxonomy {
        try decoder().decode(Taxonomy.self, from: data)
    }

    /// The compiled-in taxonomy. Force-decoded on purpose: a seed that does not parse is a build
    /// mistake, and every other code path assumes a usable fallback exists.
    static let seed: Taxonomy = {
        // swiftlint:disable:next force_try
        try! decode(Data(TaxonomySeed.json.utf8))
    }()
}

// MARK: - Lookup

public extension Taxonomy {
    var universalTaskKeys: [String] { universalTasks.map(\.key) }

    func app(key: String) -> AppEntry? { apps.first { $0.key == key } }

    func app(bundleID: String) -> AppEntry? {
        apps.first { $0.bundleIds.contains(bundleID) }
    }

    /// Every web app in the taxonomy, regardless of which browser entry declared it.
    var allWebApps: [WebAppEntry] { apps.flatMap { $0.webApps ?? [] } }

    func webApp(key: String) -> WebAppEntry? { allWebApps.first { $0.key == key } }

    /// Every app key plus every web-app key — the full classification vocabulary.
    var allAppKeys: [String] { apps.map(\.key) + allWebApps.map(\.key) }

    /// Tasks for an app key or a web-app key.
    func tasks(forAppKey key: String) -> [TaskEntry]? {
        app(key: key)?.tasks ?? webApp(key: key)?.tasks
    }

    /// The category of an app key or a web-app key (`slack` → `communication`, `gmail` →
    /// `communication`, `gsheets` → `analysis`). Nil for a key the taxonomy has never heard of,
    /// which `StatsAggregator` files under "uncategorized".
    func category(forAppKey key: String) -> String? {
        app(key: key)?.category ?? webApp(key: key)?.category
    }
}

// MARK: - Projects (#90)

public extension Taxonomy {
    /// The canonical list, with `nil` and `[]` meaning the same thing to every caller.
    var projectList: [ProjectEntry] { projects ?? [] }

    func project(key: String) -> ProjectEntry? { projectList.first { $0.key == key } }

    /// The entry a describer's `project_key` names, by key and then by spelling (#315).
    func project(forKey key: String) -> ProjectEntry? { ProjectEntry.lookup(key: key, in: projectList) }

    /// The project a free-text hint names, by name or by alias. Nil when no project claims it —
    /// the caller then falls back to `ProjectNames`' clustering.
    func project(matching hint: String) -> ProjectEntry? {
        projectList.first { $0.matches(hint) }
    }
}

// MARK: - URL matching

/// `host` or `host/path-prefix` from a `url_patterns` entry.
struct URLPattern {
    let host: String
    let pathPrefix: String?

    init(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if let slash = trimmed.firstIndex(of: "/") {
            host = String(trimmed[trimmed.startIndex..<slash])
            let path = String(trimmed[trimmed.index(after: slash)...])
            pathPrefix = path.isEmpty ? nil : path
        } else {
            host = trimmed
            pathPrefix = nil
        }
    }

    /// How specific a match is, so `docs.google.com/spreadsheets` beats a bare `docs.google.com`.
    var specificity: Int { host.count + (pathPrefix?.count ?? 0) * 100 }

    func matches(host urlHost: String, path urlPath: String) -> Bool {
        guard urlHost == host || urlHost.hasSuffix("." + host) else { return false }
        guard let pathPrefix else { return true }
        return urlPath.hasPrefix("/" + pathPrefix)
    }
}

/// Splits a URL — with or without a scheme — into a lowercase host and a path starting with `/`.
func splitURL(_ url: String) -> (host: String, path: String)? {
    let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
    guard let components = URLComponents(string: withScheme), let host = components.host, !host.isEmpty else {
        return nil
    }
    let path = components.path.isEmpty ? "/" : components.path
    return (host.lowercased(), path)
}

// MARK: - Validation

public extension Taxonomy {
    /// Problems that make a taxonomy unusable or ambiguous. Empty means the file is good.
    func validationProblems() -> [String] {
        var problems: [String] = []

        if version < 1 { problems.append("version must be >= 1, got \(version)") }
        if apps.isEmpty { problems.append("apps is empty") }
        if universalTasks.isEmpty { problems.append("universal_tasks is empty") }

        var seenAppKeys: Set<String> = []
        for app in apps {
            if app.key.isEmpty { problems.append("an app has an empty key") }
            if !seenAppKeys.insert(app.key).inserted {
                problems.append("duplicate app key \"\(app.key)\"")
            }
            if app.tasks.isEmpty { problems.append("app \"\(app.key)\" has no tasks") }
            if app.bundleIds.isEmpty && (app.webApps?.isEmpty ?? true) {
                problems.append("app \"\(app.key)\" has neither bundle_ids nor web_apps")
            }
            problems += duplicateTaskProblems(app.tasks, in: app.key)

            for web in app.webApps ?? [] {
                if !seenAppKeys.insert(web.key).inserted {
                    problems.append("duplicate app key \"\(web.key)\"")
                }
                if web.tasks.isEmpty { problems.append("web app \"\(web.key)\" has no tasks") }
                if web.urlPatterns.isEmpty { problems.append("web app \"\(web.key)\" has no url_patterns") }
                problems += duplicateTaskProblems(web.tasks, in: web.key)
            }
        }

        var seenBundleIDs: [String: String] = [:]
        for app in apps {
            for bundleID in app.bundleIds {
                if let owner = seenBundleIDs[bundleID] {
                    problems.append("bundle id \"\(bundleID)\" is claimed by both \"\(owner)\" and \"\(app.key)\"")
                }
                seenBundleIDs[bundleID] = app.key
            }
        }

        problems += duplicateTaskProblems(universalTasks, in: "universal_tasks")
        problems += projectProblems()
        problems += catalogProblems()
        return problems
    }

    /// The schema v4 catalog (#50): groups, the project fields that point at them, entities,
    /// catalog rules and never-merge pairs. A v3 file has none of these and passes untouched.
    private func catalogProblems() -> [String] {
        var problems: [String] = []

        var groupKeys: Set<String> = []
        for group in groupList {
            if group.key.isEmpty { problems.append("a group has an empty key") }
            if group.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                problems.append("group \"\(group.key)\" has an empty name")
            }
            if !groupKeys.insert(group.key).inserted { problems.append("duplicate group key \"\(group.key)\"") }
        }

        for project in projectList {
            if let group = project.group, !groupKeys.contains(group) {
                problems.append("project \"\(project.key)\" is in group \"\(group)\", which does not exist")
            }
            let days = [("ends_on", project.endsOn), ("archived_on", project.archivedOn),
                        ("revived_on", project.revivedOn), ("last_seen", project.lastSeen)]
            for (field, day) in days {
                if let day, !Self.isDay(day) {
                    problems.append("project \"\(project.key)\" has \(field) \"\(day)\", which is not YYYY-MM-DD")
                }
            }
        }

        // Entities and rules are named by their position, never by key, match or id: a key is
        // a person or an organisation and a match is a URL, a host or a title fragment, and these
        // messages reach a log line (#50).
        var entityKeys: Set<String> = []
        for (index, entity) in entityList.enumerated() {
            let label = "entity #\(index + 1)"
            if entity.key.isEmpty { problems.append("\(label) has an empty key") }
            if entity.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                problems.append("\(label) has an empty name")
            }
            if !entity.key.isEmpty, !entityKeys.insert(entity.key).inserted {
                problems.append("\(label) has the same key as an earlier entity")
            }
            for (field, day) in [("first_seen", entity.firstSeen), ("last_seen", entity.lastSeen)] {
                if let day, !Self.isDay(day) {
                    problems.append("\(label) has a \(field) that is not a YYYY-MM-DD day")
                }
            }
        }
        let organisations = Set(entityList.filter { $0.kind == .organisation }.map(\.key))
        for (index, person) in entityList.enumerated() where person.kind == .person {
            if let organisation = person.organisation, !organisations.contains(organisation) {
                problems.append("entity #\(index + 1) is with an organisation the catalog does not have")
            }
        }

        let projectKeys = Set(projectList.map(\.key))
        var ruleIDs: Set<String> = []
        for (index, rule) in catalogRuleList.enumerated() {
            let label = "rule #\(index + 1)"
            if !ruleIDs.insert(rule.id).inserted { problems.append("\(label) has the same id as an earlier rule") }
            let expected = CatalogRule.id(kind: rule.kind, match: rule.match, target: rule.target, negative: rule.isNegative)
            if rule.id != expected {
                problems.append("\(label) should have the id its kind, match, target and sign spell")
            }
            let normalized = CatalogRuleMatcher.normalized(rule.match, kind: rule.kind)
                ?? (Self.isNeverAgain(rule) ? ProjectEntry.fold(rule.match) : nil)
            if let normalized {
                // Stored normalized, so two spellings of one rule share one id and one counter.
                if normalized != rule.match {
                    problems.append("\(label) has a \(rule.kind.rawValue) match that is not stored normalized")
                }
            } else {
                problems.append("\(label) has an unusable \(rule.kind.rawValue) match")
            }
            if rule.kind == .stretch && !rule.isNegative {
                problems.append("\(label) is a stretch rule but not a negative one")
            }
            // A negative rule may name anything, a forgotten or merged key included.
            guard !rule.isNegative else { continue }
            let exists = switch rule.target.kind {
            case .project: projectKeys.contains(rule.target.key)
            case .entity: entityKeys.contains(rule.target.key)
            case .group: groupKeys.contains(rule.target.key)
            }
            if !exists { problems.append("\(label) points at a missing \(rule.target.kind.rawValue)") }
        }

        for (index, pair) in neverMergeList.enumerated() {
            let label = "never-merge pair #\(index + 1)"
            if pair.a.isEmpty || pair.b.isEmpty { problems.append("\(label) has an empty key") }
            if pair.a == pair.b { problems.append("\(label) names the same key twice") }
        }
        return problems
    }

    /// The never-again record undoing a `create` writes: a negative keyword rule on a project whose
    /// match is the folded project name. A name may fold to fewer than the 3 characters a keyword
    /// rule needs ("AI", "Q4"); the matcher skips such a rule, but `CatalogRuleMatcher.blocks`
    /// reads it, so it is valid as long as the folded name is not empty.
    private static func isNeverAgain(_ rule: CatalogRule) -> Bool {
        rule.isNegative && rule.kind == .keyword && rule.target.kind == .project
            && !ProjectEntry.fold(rule.match).isEmpty
    }

    /// `YYYY-MM-DD`, a real calendar day. Read in UTC, where every day has a midnight; a local
    /// zone that skips midnight for daylight saving would refuse a real day.
    private static func isDay(_ text: String) -> Bool {
        guard text.count == 10, let utc = TimeZone(identifier: "UTC"),
              let range = DayBoundaries.range(day: text, timeZone: utc) else { return false }
        return DayBoundaries.dayString(range.start, timeZone: utc) == text
    }

    /// A project list is unusable when two entries answer to the same spelling: resolution would
    /// then depend on the order the file happens to list them in (#90).
    private func projectProblems() -> [String] {
        var problems: [String] = []
        var seenKeys: Set<String> = []
        var owners: [String: String] = [:]
        var domainOwners: [String: String] = [:]
        var ruleOwners: [String: String] = [:]
        let houses = projectList.filter { $0.kind == .house }.map(\.key)
        if houses.count > 1 {
            problems.append(
                "more than one house project: " + houses.map { "\"\($0)\"" }.joined(separator: ", ")
            )
        }
        for project in projectList {
            if project.key.isEmpty { problems.append("a project has an empty key") }
            if project.name.isEmpty { problems.append("project \"\(project.key)\" has an empty name") }
            if !seenKeys.insert(project.key).inserted {
                problems.append("duplicate project key \"\(project.key)\"")
            }
            for spelling in project.spellings {
                if spelling.isEmpty {
                    problems.append("project \"\(project.key)\" has an empty alias")
                    continue
                }
                let folded = ProjectEntry.fold(spelling)
                if let owner = owners[folded], owner != project.key {
                    problems.append(
                        "spelling \"\(spelling)\" is claimed by both \"\(owner)\" and \"\(project.key)\""
                    )
                }
                owners[folded] = project.key
            }
            // #318: a domain names one company, or the meeting rule cannot say which.
            for domain in project.domains ?? [] {
                if MeetingAttribution.normalized(domain).isEmpty {
                    problems.append("project \"\(project.key)\" has an empty domain")
                    continue
                }
                // Folded as the rule matcher folds it (#324), so `www.acme.com` and `acme.com` clash.
                guard let folded = ProjectRuleKind.domain.normalized(domain) else {
                    problems.append("project \"\(project.key)\" has an unusable domain \"\(domain)\"")
                    continue
                }
                if let owner = domainOwners[folded], owner != project.key {
                    problems.append(
                        "domain \"\(folded)\" is claimed by both \"\(owner)\" and \"\(project.key)\""
                    )
                }
                domainOwners[folded] = project.key
            }
            // #324: a repo or URL prefix names one project, or a rule could not say which.
            for kind in [ProjectRuleKind.repo, .urlPrefix] {
                for value in kind.values(on: project) {
                    guard let folded = kind.normalized(value) else {
                        problems.append("project \"\(project.key)\" has an unusable \(kind.rawValue) \"\(value)\"")
                        continue
                    }
                    let slot = kind.rawValue + " " + folded
                    if let owner = ruleOwners[slot], owner != project.key {
                        problems.append(
                            "\(kind.rawValue) \"\(folded)\" is claimed by both \"\(owner)\" and \"\(project.key)\""
                        )
                    }
                    ruleOwners[slot] = project.key
                }
            }
        }
        return problems
    }

    private func duplicateTaskProblems(_ tasks: [TaskEntry], in owner: String) -> [String] {
        var seen: Set<String> = []
        var problems: [String] = []
        for task in tasks {
            if task.key.isEmpty { problems.append("\(owner) has a task with an empty key") }
            if !seen.insert(task.key).inserted {
                problems.append("\(owner) has duplicate task \"\(task.key)\"")
            }
        }
        // An alias that is also somebody's key would make classification ambiguous, and an alias
        // claimed by two tasks would make a merge silently pick one.
        for task in tasks {
            for alias in task.aliases ?? [] {
                if alias.isEmpty {
                    problems.append("\(owner) task \"\(task.key)\" has an empty alias")
                } else if !seen.insert(alias).inserted {
                    problems.append("\(owner) alias \"\(alias)\" collides with another task or alias")
                }
            }
        }
        return problems
    }
}
