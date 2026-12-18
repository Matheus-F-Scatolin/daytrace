import Foundation

/// The evidence heat is made of (#50), read from the store: per local day and project, the
/// screenshots the describer filed under it and the agent sessions in its repo. Read-only.
public struct ProjectActivityStore: Sendable {
    private let db: Database

    public init(_ db: Database) { self.db = db }

    /// For each catalog key with any evidence on `days`, one row per such day, oldest first.
    ///
    /// - Screenshots: a day's `project_hint` / `project_key` observations, resolved onto the
    ///   catalog as `DescribeWorker.listedProjects` does; an alias counts under its canonical key
    ///   and a label the catalog does not claim counts for nothing. One query per day.
    /// - Agent sessions: distinct sessions with a prompt typed on that day (a Codex consult counts
    ///   under its parent), filed under the project its repo maps to (a repo rule, else a project
    ///   named like the repo), and under every project a positive `repo` catalog rule points at.
    ///   One query for the prompts of the whole range.
    public func activity(
        days: [String], catalog: [ProjectEntry], rules: [CatalogRule] = [], timeZone: TimeZone = .current
    ) throws -> [String: [ProjectDayActivity]] {
        guard !catalog.isEmpty else { return [:] }
        let wanted = Set(days)
        var frames: [String: [String: Int]] = [:]   // day -> key -> frames
        let descriptions = DescriptionStore(db)
        for day in wanted {
            let observations = try descriptions.projectObservations(day: day, timeZone: timeZone)
            guard !observations.isEmpty else { continue }
            for project in ProjectNames.resolve(observations, projects: catalog).values {
                guard let key = ProjectEntry.lookup(key: project.key, in: catalog)?.key else { continue }
                frames[day, default: [:]][key, default: 0] += 1
            }
        }
        let sessions = try agentSessions(days: wanted, catalog: catalog, rules: rules, timeZone: timeZone)

        var result: [String: [ProjectDayActivity]] = [:]
        for day in wanted.sorted() {
            let keys = Set((frames[day] ?? [:]).keys).union((sessions[day] ?? [:]).keys)
            for key in keys.sorted() {
                result[key, default: []].append(ProjectDayActivity(
                    day: day, frames: frames[day]?[key] ?? 0, agentSessions: sessions[day]?[key]?.count ?? 0
                ))
            }
        }
        return result
    }

    /// day -> key -> distinct counted session ids.
    private func agentSessions(
        days: Set<String>, catalog: [ProjectEntry], rules: [CatalogRule], timeZone: TimeZone
    ) throws -> [String: [String: Set<String>]] {
        let ranges = days.compactMap { DayBoundaries.range(day: $0, timeZone: timeZone) }
        guard let start = ranges.map(\.start).min(), let end = ranges.map(\.end).max() else { return [:] }
        let store = AgentSessionStore(db)
        let prompts = try store.prompts(from: start, to: end)
        guard !prompts.isEmpty else { return [:] }
        let sessions = Dictionary(try store.sessions().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let matcher = ProjectRuleMatcher(catalog: catalog)
        var ruleTargets: [String: Set<String>] = [:]   // normalized repo -> keys
        for rule in rules where rule.kind == .repo && !rule.isNegative && rule.target.kind == .project {
            guard let repo = ProjectRuleMatcher.normalizedRepo(rule.match),
                  let key = ProjectEntry.lookup(key: rule.target.key, in: catalog)?.key else { continue }
            ruleTargets[repo, default: []].insert(key)
        }
        var projectsByRepo: [String: Set<String>] = [:]
        func projects(forRepo repo: String) -> Set<String> {
            if let cached = projectsByRepo[repo] { return cached }
            var keys: Set<String> = []
            if let entry = matcher.project(forRepo: repo) ?? ProjectSpanService.project(forRepo: repo, in: catalog) {
                keys.insert(entry.key)
            }
            if let normalized = ProjectRuleMatcher.normalizedRepo(repo) {
                keys.formUnion(ruleTargets[normalized] ?? [])
            }
            projectsByRepo[repo] = keys
            return keys
        }

        var result: [String: [String: Set<String>]] = [:]
        for prompt in prompts {
            let day = DayBoundaries.dayString(prompt.at, timeZone: timeZone)
            guard days.contains(day) else { continue }
            let counted = sessions[prompt.sessionId]?.parentId ?? prompt.sessionId
            guard let repo = sessions[counted]?.repo, !repo.isEmpty else { continue }
            for key in projects(forRepo: repo) {
                result[day, default: [:]][key, default: []].insert(counted)
            }
        }
        return result
    }
}
