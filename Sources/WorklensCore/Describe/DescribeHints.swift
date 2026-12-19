import Foundation

/// The local hints one screenshot carries into the d7 prompt (#51), worked out on this machine with
/// no model: the catalog rules (`CatalogRuleMatcher`, positive and negative), the older per-project
/// rules (`ProjectRuleMatcher`: a project's own URL prefixes, repos and domains) and the entities'
/// spellings and domains, run over what was captured.
///
/// A hint is evidence, never a verdict: the screenshot model is told so, and may overrule it. Hints
/// reach every project whatever its status, so a dormant or archived project a rule still names can
/// come back. Nothing here logs: a hint line holds project and entity names, and its evidence is a
/// title, a URL, a host or a repo.
public struct DescribeHints: Sendable, Equatable {
    /// One catalog rule that matched, kept so the answer can be scored against it.
    public struct RuleHit: Sendable, Equatable {
        public var ruleID: String
        public var target: CatalogRef
        /// A negative rule: it says the frame is *not* about `target`.
        public var negative: Bool
        /// Whether the model could answer with `target`: a project the prompt lists or a hint
        /// names (so it is in the `project` enum), or an enabled group. A rule on a target the
        /// model was never offered casts no vote, since the answer cannot pick it either way.
        public var offered: Bool

        public init(ruleID: String, target: CatalogRef, negative: Bool = false, offered: Bool = true) {
            self.ruleID = ruleID
            self.target = target
            self.negative = negative
            self.offered = offered
        }
    }

    /// The lines the prompt prints, most specific first, e.g. `likely Habit Tracker (key "habit
    /// tracker", archived, title rule)` or `organisation Acme (entity:org:acme): "a company you're
    /// evaluating"`.
    public var lines: [String]
    /// Every catalog rule that matched, positive hits first. A positive hit whose target a
    /// matching negative rule names is not here, exactly as `CatalogRuleMatcher.hits` drops it.
    public var ruleHits: [RuleHit]
    /// The project keys the hints name, in line order. The schema adds them to the `project` enum,
    /// so a hinted project that is not listed (dormant, archived, or past the cap) can be picked.
    public var projectKeys: [String]
    /// The entity keys the hints name, in line order.
    public var entityKeys: [String]

    public init(lines: [String] = [], ruleHits: [RuleHit] = [], projectKeys: [String] = [], entityKeys: [String] = []) {
        self.lines = lines
        self.ruleHits = ruleHits
        self.projectKeys = projectKeys
        self.entityKeys = entityKeys
    }

    public static let empty = DescribeHints()

    public var isEmpty: Bool { lines.isEmpty }

    /// The votes one answer casts (#51): nothing unless the model answered the project question (a
    /// key or `none`). A positive rule agrees when the model picked its target: the project for a
    /// project rule; the group, or the picked project's group, for a group rule. A negative rule
    /// agrees when the model did not pick its target. Rules on an entity cast no vote: `also_about`
    /// is optional, so silence there is no overruling. Nor does a rule whose target the model was
    /// not offered (`RuleHit.offered`): a project past the hint cap, or a disabled group.
    ///
    /// `projectGroup` is the group of the project the model picked, if any.
    public func votes(for frame: FrameDescription, projectGroup: String? = nil) -> [(ruleID: String, agreed: Bool)] {
        guard frame.projectKey != nil || frame.projectNone else { return [] }
        var seen: Set<String> = []
        var votes: [(ruleID: String, agreed: Bool)] = []
        for hit in ruleHits where hit.offered && seen.insert(hit.ruleID).inserted {
            let picked: Bool
            switch hit.target.kind {
            case .project:
                picked = frame.projectKey == hit.target.key
            case .group:
                picked = frame.groupKey == hit.target.key || projectGroup == hit.target.key
            case .entity:
                continue
            }
            votes.append((hit.ruleID, hit.negative ? !picked : picked))
        }
        return votes
    }
}

/// Builds `DescribeHints` for one frame from a taxonomy, which it reads once.
public struct DescribeHinter: Sendable {
    /// What one captured frame carries. Every field is optional.
    public struct Evidence: Sendable, Equatable {
        public var title: String?
        public var url: String?
        /// The URL's host as the capture stored it; read beside the URL's own.
        public var host: String?
        public var appKey: String?
        public var bundleID: String?
        /// `owner/repo`. When nil, a GitHub URL's first two path parts stand in.
        public var repo: String?
        public var documentName: String?
        /// The window's text as the capture stored it (already redacted), for keyword rules. It
        /// only decides which catalog names a hint prints; none of it is copied into a line.
        public var text: [String]
        public var at: Date?

        public init(
            title: String? = nil, url: String? = nil, host: String? = nil, appKey: String? = nil,
            bundleID: String? = nil, repo: String? = nil, documentName: String? = nil, text: [String] = [],
            at: Date? = nil
        ) {
            self.title = title
            self.url = url
            self.host = host
            self.appKey = appKey
            self.bundleID = bundleID
            self.repo = repo
            self.documentName = documentName
            self.text = text
            self.at = at
        }
    }

    /// The most hint lines one frame prints. A frame that hits more is unusual, and the rest are
    /// the least specific; their rules vote only when the prompt lists their target anyway.
    public static let lineLimit = 6

    private let projects: [String: ProjectEntry]
    /// The enabled groups: the only ones the schema's `group` enum carries.
    private let groups: [String: ProjectGroup]
    /// The project keys the prompt lists (`DescribePrompt.promptProjects`), in the `project` enum
    /// whether or not a hint names them.
    private let listed: Set<String>
    private let entities: [CatalogEntity]
    private let positives: CatalogRuleMatcher
    /// The negative rules turned positive, so the ones that match can be listed (and voted on).
    private let negatives: CatalogRuleMatcher
    private let legacy: ProjectRuleMatcher

    /// `today` and `settings` decide which projects the prompt lists, as `promptProjects` reads them.
    public init(
        taxonomy: Taxonomy, today: String = ProjectLifecycle.currentDay(), settings: LifecycleSettings = .default
    ) {
        let catalog = taxonomy.projectList
        projects = Dictionary(catalog.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        groups = Dictionary(
            DescribePrompt.promptGroups(taxonomy).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first }
        )
        listed = Set(DescribePrompt.promptProjects(taxonomy, today: today, settings: settings).map(\.key))
        entities = taxonomy.entityList
        let rules = taxonomy.catalogRuleList
        positives = CatalogRuleMatcher(rules: rules)
        negatives = CatalogRuleMatcher(rules: rules.filter(\.isNegative).map { rule in
            var flipped = rule
            flipped.negative = false
            return flipped
        })
        // The project's own rules only: the catalog's url/domain/repo rules are `positives`', and
        // reading them twice would print the same hint twice.
        legacy = ProjectRuleMatcher(catalog: catalog)
    }

    public var isEmpty: Bool { positives.isEmpty && negatives.isEmpty && legacy.isEmpty && entities.isEmpty }

    public func hints(_ evidence: Evidence) -> DescribeHints {
        guard !isEmpty else { return .empty }
        let repo = evidence.repo ?? Self.githubRepo(evidence.url)
        let input = CatalogRuleMatcher.Input(
            title: evidence.title, url: evidence.url, appKey: evidence.appKey, bundleID: evidence.bundleID,
            documentName: evidence.documentName, repo: repo,
            hosts: [evidence.host].compactMap { $0 }, text: evidence.text, at: evidence.at
        )
        let negativeHits = negatives.hits(input)
        let suppressed = Set(negativeHits.map(\.target))
        let positiveHits = positives.hits(input)

        var result = DescribeHints()
        var named: Set<CatalogRef> = []
        func add(_ target: CatalogRef, because: String) {
            guard result.lines.count < Self.lineLimit, !suppressed.contains(target),
                  named.insert(target).inserted else { return }
            guard let line = line(for: target, because: because) else { return }
            result.lines.append(line)
            switch target.kind {
            case .project: result.projectKeys.append(target.key)
            case .entity: result.entityKeys.append(target.key)
            case .group: break
            }
        }

        for hit in positiveHits {
            result.ruleHits.append(.init(ruleID: hit.rule.id, target: hit.target))
            add(hit.target, because: Self.label(hit.rule.kind))
        }
        for hit in negativeHits {
            result.ruleHits.append(.init(ruleID: hit.rule.id, target: hit.target, negative: true))
        }

        if !legacy.isEmpty {
            let urls = [evidence.url]
            let hosts = [evidence.host, ProjectRuleMatcher.host(of: evidence.url)].compactMap { $0 }
            if let entry = legacy.project(forRepo: repo) { add(.project(entry.key), because: "repo rule") }
            if let entry = legacy.project(forURLs: urls) { add(.project(entry.key), because: "URL rule") }
            if let entry = legacy.project(forHosts: hosts) { add(.project(entry.key), because: "domain rule") }
        }

        for (entity, because) in entityMatches(evidence) {
            add(.entity(entity.key), because: because)
        }

        let hinted = Set(result.projectKeys)
        for index in result.ruleHits.indices {
            let target = result.ruleHits[index].target
            switch target.kind {
            case .project: result.ruleHits[index].offered = listed.contains(target.key) || hinted.contains(target.key)
            case .group: result.ruleHits[index].offered = groups[target.key] != nil
            case .entity: break
            }
        }
        return result
    }

    // MARK: Lines

    private func line(for target: CatalogRef, because: String) -> String? {
        switch target.kind {
        case .project:
            guard let entry = projects[target.key] else { return nil }
            var notes = ["key \"\(entry.key)\""]
            if let status = entry.status, !status.isListed, entry.kind != .house { notes.append(status.rawValue) }
            notes.append(because)
            return "likely \(entry.name) (\(notes.joined(separator: ", ")))"
        case .group:
            guard let group = groups[target.key] else { return nil }
            return "likely group \(group.name) (group \"\(group.key)\", \(because))"
        case .entity:
            guard let entity = entities.first(where: { $0.key == target.key }) else { return nil }
            let head = "\(entity.kind.rawValue) \(entity.name) (\(target.rawValue), \(because))"
            guard let who = entity.whoToYou?.nonEmpty else { return head }
            return "\(head): \"\(who)\""
        }
    }

    static func label(_ kind: CatalogRuleKind) -> String {
        switch kind {
        case .title: "title rule"
        case .keyword: "keyword rule"
        case .app: "app rule"
        case .url: "URL rule"
        case .domain: "domain rule"
        case .repo: "repo rule"
        case .stretch: "time rule"
        }
    }

    // MARK: Entities

    /// Entities a domain or a spelling names: a host under one of the entity's domains, or one of
    /// its spellings as whole words in the title or the document name.
    private func entityMatches(_ evidence: Evidence) -> [(CatalogEntity, String)] {
        guard !entities.isEmpty else { return [] }
        let hosts = [evidence.host, ProjectRuleMatcher.host(of: evidence.url)]
            .compactMap { $0.flatMap(ProjectRuleMatcher.normalizedDomain) }
        let texts = [evidence.title, evidence.documentName].compactMap { $0.map(Self.words) }.filter { !$0.isEmpty }
        var matches: [(CatalogEntity, String)] = []
        for entity in entities.sorted(by: { $0.key < $1.key }) {
            let domains = (entity.domains ?? []).compactMap(ProjectRuleMatcher.normalizedDomain)
            if domains.contains(where: { domain in hosts.contains { ProjectRuleMatcher.host($0, isUnder: domain) } }) {
                matches.append((entity, "domain"))
                continue
            }
            let spellings = entity.allSpellings.map(Self.words).filter { $0.count >= 3 }
            if spellings.contains(where: { spelling in texts.contains { Self.contains($0, phrase: spelling) } }) {
                matches.append((entity, "name on screen"))
            }
        }
        return matches
    }

    /// Folded like a project name, with every run of non-alphanumerics read as one space.
    static func words(_ text: String) -> String {
        let folded = ProjectEntry.fold(text)
        let mapped = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(mapped).split(separator: " ").joined(separator: " ")
    }

    /// `phrase` as whole words of `text`: "Al" never matches "Already".
    static func contains(_ text: String, phrase: String) -> Bool {
        (" " + text + " ").contains(" " + phrase + " ")
    }

    // MARK: Repos

    /// GitHub paths that are not `owner/repo`.
    private static let githubReserved: Set<String> = [
        "orgs", "settings", "notifications", "marketplace", "explore", "topics", "pulls", "issues",
        "search", "new", "login", "sponsors", "features", "codespaces", "users", "apps", "about",
    ]

    /// `owner/repo` from a github.com URL, or nil.
    static func githubRepo(_ url: String?) -> String? {
        guard let stripped = url.flatMap(ProjectRuleMatcher.strippedURL) else { return nil }
        let parts = stripped.split(separator: "/").map(String.init)
        guard parts.count >= 3, parts[0] == "github.com", !githubReserved.contains(parts[1]) else { return nil }
        return ProjectRuleMatcher.normalizedRepo(parts[1] + "/" + parts[2])
    }
}
