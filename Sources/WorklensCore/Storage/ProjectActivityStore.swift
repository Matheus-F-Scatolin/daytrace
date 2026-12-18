import Foundation

/// The evidence heat is made of (#50), read from the store: per local day and project, the
/// screenshots and minutes the timeline would give it and the agent sessions in its repo.
/// Read-only.
public struct ProjectActivityStore: Sendable {
    private let db: Database

    public init(_ db: Database) { self.db = db }

    /// For each catalog key with any evidence on `days`, one row per such day, oldest first.
    ///
    /// - Frames: what the timeline reads per frame (`ProjectSpanService`), one count per frame and
    ///   project however many paths name it: `project_key` and folded `project_hint` (an alias
    ///   counts under its canonical key, a label the catalog does not claim counts for nothing),
    ///   a GitHub document of a repo named like a project, and the per-entry URL, repo and domain
    ///   rules over the frame's URL and its document's.
    /// - Stored assignments (a user's or the curator's `assign`): every frame inside one counts
    ///   for its project, and an assignment with no frame under it still counts as one.
    /// - Meetings: the company a meeting resolves to, and the one project a domain rule names for
    ///   its attendees, each counted as its minutes over `tick` (at least one).
    /// - Agent sessions: distinct sessions with a prompt typed on that day (a Codex consult counts
    ///   under its parent), filed under the project named like the repo, the project a repo rule
    ///   on an entry names, and every project a positive `repo` catalog rule points at.
    ///   One query for the prompts of the whole range.
    public func activity(
        days: [String], catalog: [ProjectEntry], rules: [CatalogRule] = [], ignoredDomains: [String] = [],
        tick: TimeInterval = TimeInterval(DayAccounting.BaseIntervals.shipped.capture),
        now: Date? = nil, timeZone: TimeZone = .current
    ) throws -> [String: [ProjectDayActivity]] {
        guard !catalog.isEmpty else { return [:] }
        let wanted = Set(days)
        let frames = try frameCounts(
            days: wanted, catalog: catalog, rules: rules, ignoredDomains: ignoredDomains, tick: tick, now: now,
            timeZone: timeZone
        )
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

    /// day -> key -> frames, from the per-frame evidence, assignments and meetings. A few
    /// queries per day, plus one for the assignments of the whole range.
    private func frameCounts(
        days: Set<String>, catalog: [ProjectEntry], rules: [CatalogRule], ignoredDomains: [String],
        tick: TimeInterval, now: Date?, timeZone: TimeZone
    ) throws -> [String: [String: Int]] {
        // #51: positive catalog rules count like the legacy ones, and a negative rule keeps a
        // meeting off the project it rules out, as on the timeline.
        let catalogMatcher = CatalogRuleMatcher(rules: rules.filter { !$0.isNegative && $0.target.kind == .project })
        let negativeMatcher = ProjectSpanService.negativeMatcher(rules)
        let ranges = Dictionary(
            days.compactMap { day in DayBoundaries.range(day: day, timeZone: timeZone).map { (day, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        guard let start = ranges.values.map(\.start).min(), let end = ranges.values.map(\.end).max() else { return [:] }
        let assignments = try ProjectAssignmentStore(db).overlapping(from: start, to: end)
        let matcher = ProjectRuleMatcher(catalog: catalog)
        let tick = tick > 0 ? tick : TimeInterval(DayAccounting.BaseIntervals.shipped.capture)
        func canonical(_ key: String?) -> String? {
            key.flatMap { ProjectEntry.lookup(key: $0, in: catalog)?.key }
        }

        var result: [String: [String: Int]] = [:]
        for (day, range) in ranges {
            let frames = try TimelineQueries(db).frames(day: day, timeZone: timeZone)
            let documentURLs = frames.isEmpty ? [:] : try AXSnapshotStore(db).documentURLs(day: day, timeZone: timeZone)
            let events = try ContextEventStore(db).events(day: day, timeZone: timeZone)
            var named: [String: Set<String>] = [:]   // key -> frame ids
            var minutes: [String: Int] = [:]          // key -> frames worth of meeting time

            var evidence = ProjectSpanService.frameEvidence(frames, catalog: catalog)
            evidence += ProjectSpanService.resourceEvidence(frames, documentURLs: documentURLs, claims: [:], catalog: catalog)
            evidence += ProjectSpanService.ruleEvidence(frames, documentURLs: documentURLs, matcher: matcher)
            evidence += ProjectSpanService.catalogRuleEvidence(
                frames, documentURLs: documentURLs, matcher: catalogMatcher, catalog: catalog, groups: []
            )
            // A meeting counts only up to `now`, as the timeline clips it.
            let meetingEnd = now.map { min(range.end, max(range.start, $0)) } ?? range.end
            evidence += ProjectSpanService.meetingEvidence(
                events, catalog: catalog, ignoredDomains: ignoredDomains, range: (range.start, meetingEnd), matcher: matcher,
                negativeMatcher: negativeMatcher
            )
            for row in evidence {
                guard let key = canonical(row.project) else { continue }
                switch row.scope {
                case let .frame(id):
                    named[key, default: []].insert(id)
                case let .stretch(from, to):
                    minutes[key, default: 0] += max(1, Int((to.timeIntervalSince(from) / tick).rounded()))
                }
            }
            for assignment in assignments {
                let from = max(assignment.from, range.start), to = min(assignment.to, range.end)
                guard to > from, let key = canonical(assignment.projectKey) else { continue }
                let inside = frames.filter { $0.at >= from && $0.at < to && !$0.isIdle && !$0.isRedacted }
                if inside.isEmpty {
                    minutes[key, default: 0] += 1
                } else {
                    named[key, default: []].formUnion(inside.map(\.captureId))
                }
            }
            for key in Set(named.keys).union(minutes.keys) {
                let count = (named[key]?.count ?? 0) + (minutes[key] ?? 0)
                if count > 0 { result[day, default: [:]][key] = count }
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
            // Both, as the timeline credits both (`ProjectSpanService.agentEvidence`).
            if let entry = ProjectSpanService.project(forRepo: repo, in: catalog) { keys.insert(entry.key) }
            if let entry = matcher.project(forRepo: repo) { keys.insert(entry.key) }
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
            // A consult whose parent is not stored (pruned, not synced yet) keeps its own repo.
            guard let repo = sessions[counted]?.repo ?? sessions[prompt.sessionId]?.repo, !repo.isEmpty else { continue }
            for key in projects(forRepo: repo) {
                result[day, default: [:]][key, default: []].insert(counted)
            }
        }
        return result
    }
}
