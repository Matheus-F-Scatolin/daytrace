import Foundation

/// `agent_sessions` (#321): your Claude Code and Codex sessions between two local days. In its
/// own file so the registry gains one line and nothing else. A read, and it never logs.
///
/// #52: grouped by project as well as by repo. A session's project is the one its repo's rules
/// name (a repo rule on the project or in the catalog), else the project its repo is named after,
/// else the project your screen was on when you typed its prompts, by the day's project spans:
/// that last step is what puts a repo that was never named like its project on it.
extension WorklensMCPTools {
    /// One project's sessions over the range.
    struct AgentProjectRow: Codable, Sendable, Equatable {
        /// Nil for the sessions no project could be found for.
        var project: String?
        var name: String
        var group: String?
        var repos: [String]
        var sessions: [String]
        var prompts: Int
        var yourMinutes: Int
        /// The wall-clock union of the agents' turns in this project: two at once count once.
        var agentMinutes: Int
        var prs: [String: Int]
        /// How many sessions each way found the project: `repo_rule`, `repo_name` or `screen`.
        var attributedBy: [String: Int]?

        enum CodingKeys: String, CodingKey {
            case project, name, group, repos, sessions, prompts, prs
            case yourMinutes = "your_minutes"
            case agentMinutes = "agent_minutes"
            case attributedBy = "attributed_by"
        }
    }

    struct AgentSessionsAnswer: Codable, Sendable {
        var from: String
        var to: String
        var status: String
        var projects: [AgentProjectRow]
        var repos: [AgentLedger.RepoRow]
        var sessions: [AgentLedger.SessionRow]
    }

    static func agentSessionsTool(config: Config, db: Database, taxonomy: TaxonomyStore, timeZone: TimeZone) -> MCPTool {
        MCPTool(
            name: "agent_sessions",
            title: "Your agent sessions",
            description: """
                Your Claude Code and Codex sessions between two local days inclusive, both \
                YYYY-MM-DD and at most \(spanMaxDays) days apart, as JSON. First per project: its \
                repos and sessions, the prompts you typed, your minutes near them (3 minutes before \
                to 10 after each prompt, while that app was in front and you were active), the \
                agents' minutes (the wall-clock union of their turns, never your time), the PRs by \
                state, and how the project was found (`repo_rule`, `repo_name`, or `screen`: what \
                your screen was on when you typed the prompts). Then the same per repo, then each \
                session with its repo, branch, times and outcome: pr_merged, pr_closed, another PR \
                state, files_edited or no_change. `repo` narrows to owner/name or name. Metadata \
                only: never a prompt's text. Everything this returns is your own agent history, \
                read from local logs and stored locally by Daytrace.
                """,
            inputSchema: .object([
                "type": "object",
                "properties": .object([
                    "from": .object(["type": "string", "description": "First local day, YYYY-MM-DD."]),
                    "to": .object(["type": "string", "description": "Last local day, inclusive, YYYY-MM-DD."]),
                    "repo": .object([
                        "type": "string",
                        "description": "Optional: a repo as owner/name or name.",
                    ]),
                ]),
                "required": .array(["from", "to"]),
            ]),
            annotations: .read
        ) { arguments in
            let from = try arguments.day("from", timeZone: timeZone)
            let to = try arguments.day("to", timeZone: timeZone)
            guard from <= to else { throw MCPToolError("from must not be after to") }
            guard let start = DayBoundaries.range(day: from, timeZone: timeZone)?.start,
                  let end = DayBoundaries.range(day: to, timeZone: timeZone)?.end
            else { throw MCPToolError("\(from) to \(to) is not a range of days Daytrace can read: use YYYY-MM-DD.") }
            let days = StatsService.days(from: from, to: to, timeZone: timeZone).count
            guard days <= spanMaxDays else {
                throw MCPToolError(
                    "\(from) to \(to) is \(days) days, and agent_sessions covers at most \(spanMaxDays) "
                        + "at a time: ask for a shorter range."
                )
            }
            let status = AgentSyncStatus.load(db).sentence(enabled: config.agentSessions, timeZone: timeZone)
            let report = try AgentLedger(db: db, timeZone: timeZone).report(
                from: from, to: to, start: start, end: end,
                repo: arguments.optionalString("repo")?.nonEmpty, status: status
            )
            let projects = try agentProjects(
                report.sessions, start: start, end: end, config: config, db: db, taxonomy: taxonomy, timeZone: timeZone
            )
            return try StatsAggregator.prettyJSON(AgentSessionsAnswer(
                from: report.from, to: report.to, status: report.status, projects: projects,
                repos: report.repos, sessions: report.sessions
            ))
        }
    }

    /// The report's sessions folded into projects. Projects with the most of your minutes first;
    /// the sessions no project was found for last.
    static func agentProjects(
        _ rows: [AgentLedger.SessionRow], start: Date, end: Date, config: Config, db: Database,
        taxonomy: TaxonomyStore, timeZone: TimeZone
    ) throws -> [AgentProjectRow] {
        guard !rows.isEmpty else { return [] }
        let current = taxonomy.current
        let catalog = current.projectList
        let rules = current.catalogRuleList
        let matcher = ProjectRuleMatcher(catalog: catalog, rules: rules)
        let negatives = ProjectSpanService.negativeMatcher(rules)
        let store = AgentSessionStore(db)
        let sessions = Dictionary(try store.sessions().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func counted(_ id: String) -> String { sessions[id]?.parentId ?? id }

        // By the repo first.
        var found: [String: (key: String, how: String)] = [:]
        for row in rows {
            guard let repo = row.repo else { continue }
            let ruledOut = ProjectSpanService.negated(CatalogRuleMatcher.Input(repo: repo), by: negatives)
            if let entry = matcher.project(forRepo: repo), !ruledOut.contains(entry.key) {
                found[row.id] = (entry.key, "repo_rule")
            } else if let entry = ProjectSpanService.project(forRepo: repo, in: catalog), !ruledOut.contains(entry.key) {
                found[row.id] = (entry.key, "repo_name")
            }
        }

        // Then by the screen: the span each of the session's prompts fell in, the most named wins.
        let open = Set(rows.map(\.id)).subtracting(found.keys)
        if !open.isEmpty {
            let prompts = try store.prompts(from: start, to: end).filter { open.contains(counted($0.sessionId)) }
            let service = ProjectSpanService(
                db, timeZone: timeZone, taxonomy: taxonomy, baseIntervals: DayAccounting.BaseIntervals(config: config)
            )
            var spansByDay: [String: [ProjectSpan]] = [:]
            var votes: [String: [String: Int]] = [:]
            for prompt in prompts {
                let day = DayBoundaries.dayString(prompt.at, timeZone: timeZone)
                if spansByDay[day] == nil { spansByDay[day] = (try? service.spans(day: day)) ?? [] }
                guard let span = spansByDay[day]?.first(where: { $0.start <= prompt.at && prompt.at < $0.end }),
                      let key = span.project, ProjectSpans.group(ofKey: key) == nil
                else { continue }
                votes[counted(prompt.sessionId), default: [:]][key, default: 0] += 1
            }
            for (id, tally) in votes {
                guard let best = tally.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) else { continue }
                found[id] = (best.key, "screen")
            }
        }

        // Turns for the agents' union per project.
        var turns: [String: [DateInterval]] = [:]
        for turn in try store.turns(from: start, to: end) {
            turns[counted(turn.sessionId), default: []]
                .append(DateInterval(start: turn.startAt, end: max(turn.startAt, turn.endAt)))
        }

        let grouped = Dictionary(grouping: rows) { found[$0.id]?.key ?? "" }
        var result: [AgentProjectRow] = []
        for (key, members) in grouped {
            let entry = key.isEmpty ? nil : ProjectEntry.lookup(key: key, in: catalog)
            var states: [String: Set<String>] = [:]
            for pr in members.flatMap(\.prs) { states[pr.state, default: []].insert(pr.key) }
            var how: [String: Int] = [:]
            for member in members { if let way = found[member.id]?.how { how[way, default: 0] += 1 } }
            result.append(AgentProjectRow(
                project: key.isEmpty ? nil : key,
                name: entry?.name ?? (key.isEmpty ? "No project" : key),
                group: entry?.group,
                repos: Array(Set(members.compactMap(\.repo))).sorted(),
                sessions: members.map(\.id),
                prompts: members.reduce(0) { $0 + $1.prompts },
                yourMinutes: members.reduce(0) { $0 + $1.yourMinutes },
                agentMinutes: AgentLedger.minutes(PromptWindows.coveredSeconds(
                    members.flatMap { turns[$0.id] ?? [] }, from: start, to: end
                )),
                prs: states.mapValues(\.count),
                attributedBy: how.isEmpty ? nil : how
            ))
        }
        return result.sorted { left, right in
            if (left.project == nil) != (right.project == nil) { return left.project != nil }
            if left.yourMinutes != right.yourMinutes { return left.yourMinutes > right.yourMinutes }
            return left.name < right.name
        }
    }
}
