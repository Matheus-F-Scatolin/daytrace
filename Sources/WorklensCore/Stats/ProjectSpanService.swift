import Foundation
import GRDB

/// The storage side of `ProjectSpans` (#322): reads a day's frames and the evidence the other
/// sources left, and hands them to the pure allocator. Computed on read, never stored: a late
/// description, a rebuilt block or a catalog merge changes past days, and a table would need
/// invalidating on each.
///
/// Nothing here logs. A span names its rule, never the URL, document, repo or title behind it.
public struct ProjectSpanService: Sendable {
    private let db: Database
    private let timeZone: TimeZone
    private let projects: @Sendable () -> [ProjectEntry]
    private let ignoredDomains: @Sendable () -> [String]
    private let now: @Sendable () -> Date
    private let baseIntervals: DayAccounting.BaseIntervals
    /// #51: the taxonomy's groups, for a group-only span's name. Read afresh like `projects`.
    private let groups: @Sendable () -> [ProjectGroup]
    /// #50, #51: the catalog's rules, positive and negative.
    private let catalogRules: @Sendable () -> [CatalogRule]
    /// #52: the catalog's organisations, whose domains put a meeting on the Work group.
    private let organisations: @Sendable () -> [CatalogEntity]

    public init(
        _ db: Database,
        timeZone: TimeZone = .current,
        projects: @escaping @Sendable () -> [ProjectEntry] = { [] },
        ignoredDomains: @escaping @Sendable () -> [String] = { [] },
        now: @escaping @Sendable () -> Date = { Date() },
        baseIntervals: DayAccounting.BaseIntervals = .shipped,
        groups: @escaping @Sendable () -> [ProjectGroup] = { ProjectGroup.presets },
        catalogRules: @escaping @Sendable () -> [CatalogRule] = { [] },
        organisations: @escaping @Sendable () -> [CatalogEntity] = { [] }
    ) {
        self.db = db
        self.timeZone = timeZone
        self.projects = projects
        self.ignoredDomains = ignoredDomains
        self.now = now
        self.baseIntervals = baseIntervals
        self.groups = groups
        self.catalogRules = catalogRules
        self.organisations = organisations
    }

    /// The same service reading every closure from one taxonomy store: what the app, the MCP
    /// tools and the CLI hand in.
    public init(
        _ db: Database, timeZone: TimeZone = .current, taxonomy: TaxonomyStore?,
        now: @escaping @Sendable () -> Date = { Date() }, baseIntervals: DayAccounting.BaseIntervals = .shipped
    ) {
        self.init(
            db, timeZone: timeZone,
            projects: { taxonomy?.projects ?? [] },
            ignoredDomains: { taxonomy?.current.ignoredDomains ?? [] },
            now: now, baseIntervals: baseIntervals,
            groups: { taxonomy?.current.groupList ?? ProjectGroup.presets },
            catalogRules: { taxonomy?.current.catalogRuleList ?? [] },
            organisations: { taxonomy?.current.organisationList ?? [] }
        )
    }

    /// The day's spans, read from scratch. Nil where the day has no accounting, the way
    /// `StatsService.daily` then reads `byProject` per frame.
    public func spans(day: String) throws -> [ProjectSpan]? {
        let blocks = try ActivityBlockStore(db).fetch(day: day)
        guard let accounting = try StatsService.accounting(
            db: db, day: day, timeZone: timeZone, now: now(), blocks: blocks,
            captures: try CaptureStore(db).fetch(day: day, timeZone: timeZone),
            sessions: try ForegroundSessionStore(db).fetch(day: day, timeZone: timeZone),
            baseIntervals: baseIntervals
        ) else { return nil }
        return try spans(
            day: day, accounting: accounting, blocks: blocks,
            events: try ContextEventStore(db).events(day: day, timeZone: timeZone)
        )
    }

    /// Each of `days` that has accounting, its spans as they are and as they would be under
    /// `catalog` and `assignments` (#324): what `ProjectCorrections.preview` diffs.
    public func comparisons(
        days: [String], catalog: [ProjectEntry], assignments: [ProjectAssignment]
    ) throws -> [ProjectCorrections.DayComparison] {
        try days.compactMap { day in
            let blocks = try ActivityBlockStore(db).fetch(day: day)
            guard let accounting = try StatsService.accounting(
                db: db, day: day, timeZone: timeZone, now: now(), blocks: blocks,
                captures: try CaptureStore(db).fetch(day: day, timeZone: timeZone),
                sessions: try ForegroundSessionStore(db).fetch(day: day, timeZone: timeZone),
                baseIntervals: baseIntervals
            ) else { return nil }
            let events = try ContextEventStore(db).events(day: day, timeZone: timeZone)
            let before = try spans(day: day, accounting: accounting, blocks: blocks, events: events)
            let after = ProjectSpans.build(try input(
                day: day, accounting: accounting, blocks: blocks, events: events,
                catalog: catalog, assignments: assignments
            ))
            return ProjectCorrections.DayComparison(day: day, before: before, after: after)
        }
    }

    /// Every local day from the oldest capture kept to today: the days a rule reaches.
    public func keptDays() throws -> [String] {
        let oldest = try db.writer.read { db in
            try Date.fetchOne(db, sql: "SELECT MIN(captured_at) FROM captures")
        }
        guard let oldest else { return [] }
        return StatsService.days(
            from: DayBoundaries.dayString(oldest, timeZone: timeZone),
            to: DayBoundaries.dayString(now(), timeZone: timeZone),
            timeZone: timeZone
        )
    }

    /// The local days `[from, to)` touches.
    public func days(from: Date, to: Date) -> [String] {
        guard to > from else { return [] }
        return StatsService.days(
            from: DayBoundaries.dayString(from, timeZone: timeZone),
            to: DayBoundaries.dayString(to.addingTimeInterval(-0.001), timeZone: timeZone),
            timeZone: timeZone
        )
    }

    /// The day's spans from the accounting, blocks and meetings a caller already read.
    func spans(
        day: String, accounting: DayAccounting, blocks: [ActivityBlock], events: [ContextEvent],
        policy: ProjectSpans.Policy = .default
    ) throws -> [ProjectSpan] {
        ProjectSpans.build(try input(day: day, accounting: accounting, blocks: blocks, events: events), policy: policy)
    }

    /// `catalog` and `assignments` stand in for the taxonomy's projects and the stored
    /// assignments when given: what `ProjectCorrections` previews a change with (#324).
    func input(
        day: String, accounting: DayAccounting, blocks: [ActivityBlock], events: [ContextEvent],
        catalog: [ProjectEntry]? = nil, assignments: [ProjectAssignment]? = nil
    ) throws -> ProjectSpans.Input {
        guard let range = DayBoundaries.range(day: day, timeZone: timeZone) else {
            return ProjectSpans.Input(accounting: [], frames: [], evidence: [])
        }
        let catalog = catalog ?? projects()
        let frames = try TimelineQueries(db).frames(day: day, timeZone: timeZone)
        let documentURLs = try AXSnapshotStore(db).documentURLs(day: day, timeZone: timeZone)
        let rules = catalogRules()
        let matchers = Matchers(catalog: catalog, rules: rules)
        let groupList = groups()
        let read = Self.dayEvidence(
            frames: frames, documentURLs: documentURLs, events: events, catalog: catalog, rules: rules,
            matchers: matchers, groups: groupList, claims: try Self.resourceClaims(db, catalog: catalog),
            ignoredDomains: ignoredDomains(), range: range, meetingsUntil: now(), organisations: organisations()
        )
        let evidence = read.evidence + (try agentEvidence(range: range, blocks: blocks, catalog: catalog, matchers: matchers))
        let claimed = try assignments ?? ProjectAssignmentStore(db).overlapping(from: range.start, to: range.end)
        // #52: whatever names the house entry names its group's general time.
        let houses = Self.houseGroups(catalog: catalog, groups: groupList)
        return ProjectSpans.Input(
            accounting: accounting.spans ?? [],
            frames: frames.map(Self.spanFrame),
            evidence: evidence.map { row in
                guard let project = row.project, let house = houses[project] else { return row }
                var row = row
                row.project = house.key
                row.name = house.name
                return row
            },
            tick: TimeInterval(baseIntervals.capture),
            assignments: Self.assignments(claimed, catalog: catalog, range: range).map { row in
                guard let house = houses[row.project] else { return row }
                var row = row
                row.project = house.key
                row.name = house.name
                return row
            },
            suppressions: read.suppressions.map { row in
                guard let house = houses[row.project] else { return row }
                var row = row
                row.project = house.key
                return row
            },
            projectGroups: Dictionary(
                catalog.compactMap { entry in entry.group.map { (entry.key, $0) } },
                uniquingKeysWith: { first, _ in first }
            )
        )
    }

    /// The legacy per-entry rules, the catalog's rules (negatives inside, so they drop the
    /// positives they name) and the negatives flipped positive, built once per read.
    struct Matchers {
        let legacy: ProjectRuleMatcher
        let catalog: CatalogRuleMatcher
        let negative: CatalogRuleMatcher

        init(catalog entries: [ProjectEntry], rules: [CatalogRule]) {
            legacy = ProjectRuleMatcher(catalog: entries)
            catalog = CatalogRuleMatcher(rules: rules)
            negative = ProjectSpanService.negativeMatcher(rules)
        }
    }

    /// What a day's frames and meetings name, and what the negative rules rule out there (#51):
    /// every row the spans decide from except the agent's, which needs the day's blocks. Heat
    /// (`ProjectActivityStore`) reads the same rows through `ProjectSpans.surviving`, so the two
    /// never count different evidence. A meeting counts up to `meetingsUntil`, as the timeline
    /// clips it.
    static func dayEvidence(
        frames: [TimelineFrame], documentURLs: [String: String], events: [ContextEvent],
        catalog: [ProjectEntry], rules: [CatalogRule], matchers: Matchers, groups: [ProjectGroup],
        claims: [String: String], ignoredDomains: [String], range: (start: Date, end: Date), meetingsUntil: Date,
        organisations: [CatalogEntity] = []
    ) -> (evidence: [ProjectSpans.Evidence], suppressions: [ProjectSpans.Suppression]) {
        var evidence = frameEvidence(frames, catalog: catalog, organisations: organisations, rules: rules, groups: groups)
        evidence += catalogRuleEvidence(
            frames, documentURLs: documentURLs, matcher: matchers.catalog, catalog: catalog, groups: groups
        )
        evidence += groupEvidence(frames, groups: groups)
        evidence += resourceEvidence(frames, documentURLs: documentURLs, claims: claims, catalog: catalog)
        evidence += ruleEvidence(frames, documentURLs: documentURLs, matcher: matchers.legacy)
        evidence += meetingEvidence(
            events, catalog: catalog, ignoredDomains: ignoredDomains,
            range: (range.start, min(range.end, max(range.start, meetingsUntil))), matcher: matchers.legacy,
            catalogMatcher: matchers.catalog, negativeMatcher: matchers.negative, organisations: organisations,
            groups: groups
        )
        return (evidence, suppressions(frames, documentURLs: documentURLs, rules: rules, range: range))
    }

    /// A timeline frame as the allocator reads it: its flags and what d7 said besides the
    /// project (#51). The activity is the model's, else the old task key's mapping.
    static func spanFrame(_ frame: TimelineFrame) -> ProjectSpans.Frame {
        let activity = frame.activity
            ?? frame.taskKey.flatMap { ActivityVocabulary.activity(forTaskKey: $0, appKey: frame.appKey) }
        return ProjectSpans.Frame(
            id: frame.captureId, at: frame.at, interval: frame.intervalSeconds,
            isDescribed: frame.appKey != nil, isIdle: frame.isIdle, isRedacted: frame.isRedacted,
            projectNone: frame.projectNone, group: frame.groupKey, activity: activity, alsoAbout: frame.alsoAbout,
            modelSawHints: frame.modelSawHints
        )
    }

    /// Stored assignments as the allocator reads them, clipped to the day, newest highest. A key
    /// the catalog no longer has (a hand edit) is kept under its own spelling.
    static func assignments(
        _ rows: [ProjectAssignment], catalog: [ProjectEntry], range: (start: Date, end: Date)
    ) -> [ProjectSpans.Assignment] {
        let ordered = rows.sorted { $1.isNewer(than: $0) }
        return ordered.enumerated().compactMap { order, row in
            let start = max(row.from, range.start), end = min(row.to, range.end)
            guard end > start else { return nil }
            let entry = ProjectEntry.lookup(key: row.projectKey, in: catalog)
            return ProjectSpans.Assignment(
                start: start, end: end, project: entry?.key ?? row.projectKey, name: entry?.name, order: order,
                byUser: row.createdBy == .user
            )
        }
    }

    /// #52: the house entry in a group stands for that group's general bucket: its key maps to
    /// `group:<key>` and "<Group> · general". It keeps its domains and still leaves your own
    /// domains out of every meeting.
    static func houseGroups(
        catalog: [ProjectEntry], groups: [ProjectGroup]
    ) -> [String: (key: String, name: String)] {
        var result: [String: (key: String, name: String)] = [:]
        for entry in catalog where spanKey(for: entry) != entry.key {
            guard let group = entry.group else { continue }
            let name = groups.first { $0.key == group }?.name ?? group
            result[entry.key] = (spanKey(for: entry), ProjectSpans.groupName(name))
        }
        return result
    }

    /// #52: the key `entry`'s time is under in the spans. The house entry in a group stands for
    /// that group's general time, `group:<key>`; every other project is under its own key. Every
    /// reader that picks a project's spans out, or puts an agent's repo on a project row, goes
    /// through this, so the house's screen and agent minutes land on one row.
    public static func spanKey(for entry: ProjectEntry) -> String {
        guard entry.kind == .house, let group = entry.group else { return entry.key }
        return ProjectSpans.groupKey(group)
    }

    /// #52: the organisation a meeting's `company:<domain>` answer belongs to, when no catalog
    /// entry has that key and an organisation lists the domain.
    static func organisation(
        for company: MeetingCompany?, catalog: [ProjectEntry], organisations: [CatalogEntity]
    ) -> CatalogEntity? {
        guard let key = company?.key, let domain = MeetingAttribution.companyDomain(ofKey: key),
              ProjectEntry.lookup(key: key, in: catalog) == nil else { return nil }
        return organisation(owning: domain, in: organisations)
    }

    // MARK: Evidence

    /// `project_key` (#315) and folded `project_hint` (#70, #90), the way `ProjectNames` reads
    /// them. Redacted and idle frames name nothing.
    /// A d7 frame answered `none` names nothing here: its hint is the curator's, not a project's.
    ///
    /// #52: a frame the catalog no longer has a project for, whose `company:<domain>` key or hint
    /// names an organisation, is the Work group's general time, also about the organisation, the
    /// way a meeting with it is. A hint the catalog took out of the project list with a
    /// never-again rule (a negative keyword rule on a project it no longer has, what the
    /// migration writes for an app or an activity) names nothing, rather than coming back as a
    /// project of the day under its own spelling.
    static func frameEvidence(
        _ frames: [TimelineFrame], catalog: [ProjectEntry], organisations: [CatalogEntity] = [],
        rules: [CatalogRule] = [], groups: [ProjectGroup] = ProjectGroup.presets
    ) -> [ProjectSpans.Evidence] {
        var usable = frames.filter { !$0.isRedacted && !$0.isIdle && !$0.projectNone }
        guard usable.contains(where: { $0.projectHint?.nonEmpty != nil || $0.projectKey != nil }) else { return [] }
        var evidence: [ProjectSpans.Evidence] = []
        let retired = retiredLabels(rules, catalog: catalog)
        if !organisations.isEmpty || !retired.isEmpty {
            usable = usable.filter { frame in
                if frame.projectKey.flatMap({ ProjectEntry.lookup(key: $0, in: catalog) }) != nil { return true }
                let hint = frame.projectHint?.nonEmpty
                if let entity = organisation(forKey: frame.projectKey, hint: hint, organisations: organisations),
                   hint.map({ hint in !catalog.contains { $0.matches(hint) } }) ?? true {
                    var row = workGeneral(
                        scope: .frame(frame.captureId), rule: frame.projectKey == nil ? .projectHint : .projectKey,
                        groups: groups, group: entity.group
                    )
                    row.alsoAbout = [CatalogRef.entity(entity.key).rawValue]
                    evidence.append(row)
                    return false
                }
                if let hint, retired.contains(ProjectEntry.fold(hint)), !catalog.contains(where: { $0.matches(hint) }) {
                    return false
                }
                return true
            }
        }
        let named = ProjectNames.resolve(
            Dictionary(
                usable.map { frame in
                    (frame.captureId, ProjectNames.Observation(
                        hint: frame.projectHint, appName: frame.appName, windowTitle: frame.title,
                        projectKey: frame.projectKey
                    ))
                },
                uniquingKeysWith: { first, _ in first }
            ),
            projects: catalog
        )
        return evidence + usable.compactMap { frame in
            guard let project = named[frame.captureId] else { return nil }
            let keyed = frame.projectKey.flatMap { ProjectEntry.lookup(key: $0, in: catalog) } != nil
            return ProjectSpans.Evidence(
                scope: .frame(frame.captureId), project: project.key, name: project.name,
                rule: keyed ? .projectKey : .projectHint
            )
        }
    }

    /// #52: the folded names of negative keyword rules on projects the catalog no longer has:
    /// names taken out of the project list for good.
    static func retiredLabels(_ rules: [CatalogRule], catalog: [ProjectEntry]) -> Set<String> {
        Set(rules.compactMap { rule -> String? in
            guard rule.isNegative, rule.kind == .keyword, rule.target.kind == .project,
                  ProjectEntry.lookup(key: rule.target.key, in: catalog) == nil else { return nil }
            let folded = ProjectEntry.fold(rule.match)
            return folded.isEmpty ? nil : folded
        })
    }

    /// #52: the organisation a frame names: its `company:<domain>` key through the domain, else
    /// its hint through the organisation's spellings.
    static func organisation(
        forKey key: String?, hint: String?, organisations: [CatalogEntity]
    ) -> CatalogEntity? {
        guard !organisations.isEmpty else { return nil }
        if let key, let domain = MeetingAttribution.companyDomain(ofKey: key),
           let entity = organisation(owning: domain, in: organisations) {
            return entity
        }
        guard let hint else { return nil }
        return organisations.first { $0.kind == .organisation && $0.matches(hint) }
    }

    /// #52: the organisation that lists `domain`, compared by registrable domain.
    static func organisation(owning domain: String, in organisations: [CatalogEntity]) -> CatalogEntity? {
        let registrable = MeetingAttribution.registrableDomain(MeetingAttribution.normalized(domain))
        return organisations.first { entity in
            entity.kind == .organisation && (entity.domains ?? []).contains {
                MeetingAttribution.registrableDomain(MeetingAttribution.normalized($0)) == registrable
            }
        }
    }

    /// #52: a row giving `scope` to the Work group's general time, under the group's own name; or,
    /// for an organisation that keeps a group of its own (`CatalogEntity.group`), that group's,
    /// while the catalog still has it.
    static func workGeneral(
        scope: ProjectSpans.Evidence.Scope, rule: ProjectSpan.Rule, groups: [ProjectGroup], group: String? = nil
    ) -> ProjectSpans.Evidence {
        let own = group.flatMap { key in groups.first { $0.key == key } }
        let key = own?.key ?? ProjectGroup.workKey
        let name = own?.name ?? groups.first { $0.key == ProjectGroup.workKey }?.name ?? "Work"
        return ProjectSpans.Evidence(
            scope: scope, project: ProjectSpans.groupKey(key), name: ProjectSpans.groupName(name), rule: rule
        )
    }

    /// A document or PR on screen (#319) that the catalog claims: through a shipped row that
    /// carries both its resource key and a project, else, for GitHub, through its repo.
    static func resourceEvidence(
        _ frames: [TimelineFrame], documentURLs: [String: String], claims: [String: String],
        catalog: [ProjectEntry]
    ) -> [ProjectSpans.Evidence] {
        guard !catalog.isEmpty else { return [] }
        return frames.compactMap { frame in
            guard !frame.isRedacted, !frame.isIdle,
                  let key = ArtifactKey.resolve(url: frame.url, documentURL: documentURLs[frame.captureId])
            else { return nil }
            var entry = claims[key.canonical.lowercased()].flatMap { ProjectEntry.lookup(key: $0, in: catalog) }
            if entry == nil, let reference = key.githubReference {
                entry = project(forRepo: reference.repo, in: catalog)
            }
            guard let entry else { return nil }
            return ProjectSpans.Evidence(
                scope: .frame(frame.captureId), project: entry.key, name: entry.name, rule: .resourceKey
            )
        }
    }

    /// Lowercased resource key → the project key a shipped row put it under. A resource two rows
    /// put under different projects is claimed by neither.
    static func resourceClaims(_ db: Database, catalog: [ProjectEntry]) throws -> [String: String] {
        guard !catalog.isEmpty else { return [:] }
        return try db.writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT resource_key, project_key FROM outputs
                WHERE resource_key IS NOT NULL AND project_key IS NOT NULL
                ORDER BY resource_key, project_key
                """)
            var claims: [String: String] = [:]
            var disputed: Set<String> = []
            for row in rows {
                let key = (row["resource_key"] as String).lowercased()
                let project = row["project_key"] as String
                if let claimed = claims[key], claimed != project { disputed.insert(key) }
                claims[key] = claims[key] ?? project
            }
            return claims.filter { !disputed.contains($0.key) }
        }
    }

    /// Each meeting (#318), joined the way the timeline joins them, with its company or none,
    /// and, above it, the one project a domain rule names for its attendees (#324).
    static func meetingEvidence(
        _ events: [ContextEvent], catalog: [ProjectEntry], ignoredDomains: [String],
        range: (start: Date, end: Date), matcher: ProjectRuleMatcher? = nil,
        catalogMatcher: CatalogRuleMatcher? = nil, negativeMatcher: CatalogRuleMatcher? = nil,
        organisations: [CatalogEntity] = [], groups: [ProjectGroup] = ProjectGroup.presets
    ) -> [ProjectSpans.Evidence] {
        let meetings = ContextBlocks.deduplicate(events.filter(\.isMeeting))
        guard !meetings.isEmpty else { return [] }
        let answers = MeetingAttribution.resolve(events, catalog: catalog, ignoredDomains: ignoredDomains)
        // An ignored domain still answers to a domain rule written on it or under it, so a rule
        // added after `forget company:<domain>` moves that company's meetings.
        let ruled = catalog.filter { $0.kind != .house }.flatMap { $0.domains ?? [] }
            .compactMap(ProjectRuleMatcher.normalizedDomain)
        var excluded = Set(ignoredDomains.map(MeetingAttribution.normalized).filter { ignored in
            !ruled.contains { ProjectRuleMatcher.host($0, isUnder: ignored) }
        })
        for project in catalog where project.kind == .house {
            excluded.formUnion((project.domains ?? []).map(MeetingAttribution.normalized))
        }
        return meetings.flatMap { meeting -> [ProjectSpans.Evidence] in
            let start = max(meeting.startAt, range.start)
            let end = min(meeting.effectiveEndAt, range.end)
            guard end > start else { return [] }
            let company = answers[meeting.id]
            var rows = [ProjectSpans.Evidence(
                scope: .stretch(start: start, end: end), project: company?.key, name: company?.name,
                rule: .meetingCompany
            )]
            // #52: a meeting with an organisation is the Work group's general time, about it.
            if let entity = organisation(for: company, catalog: catalog, organisations: organisations) {
                rows[0] = workGeneral(scope: rows[0].scope, rule: .meetingCompany, groups: groups, group: entity.group)
                rows[0].alsoAbout = [CatalogRef.entity(entity.key).rawValue]
            }
            let domains = attendeeDomains(meeting, excluded: excluded)
            var named = matcher.map { $0.projects(forDomains: domains) } ?? []
            // #50: a catalog domain rule on the attendees counts the same as one on a project:
            // per attendee domain, only the most specific rule, as on a frame.
            if let catalogMatcher {
                for domain in domains {
                    let hits = catalogMatcher.hits(CatalogRuleMatcher.Input(hosts: [domain]))
                        .filter { $0.rule.kind == .domain && $0.target.kind == .project }
                    let longest = hits.map(\.rule.match.count).max()
                    for hit in hits where hit.rule.match.count == longest {
                        guard let entry = ProjectEntry.lookup(key: hit.target.key, in: catalog),
                              !named.contains(where: { $0.key == entry.key })
                        else { continue }
                        named.append(entry)
                    }
                }
            }
            if named.count == 1 {
                rows.append(ProjectSpans.Evidence(
                    scope: .stretch(start: start, end: end), project: named[0].key, name: named[0].name,
                    rule: .ruleDomain
                ))
            }
            // #51: a negative domain rule on the attendees keeps its target off the meeting, its
            // company and the domain rules alike.
            let ruledOut = negated(CatalogRuleMatcher.Input(hosts: domains), by: negativeMatcher)
            return rows.filter { $0.project.map { !ruledOut.contains($0) } ?? true }
        }
    }

    /// The attendees' domains a domain rule may read: as written (so `eu.acme.com` can be its
    /// own rule), less your own, the house's, the ignored ones, personal mailboxes and rooms.
    static func attendeeDomains(_ event: ContextEvent, excluded: Set<String>) -> [String] {
        let own = MeetingAttribution.ownerEmail(event).flatMap(MeetingAttribution.domain(of:))
            .map(MeetingAttribution.registrableDomain)
        let registrableExcluded = Set(excluded.map(MeetingAttribution.registrableDomain))
        return Array(Set(event.participantEmails.compactMap(MeetingAttribution.domain(of:)).filter { domain in
            let registrable = MeetingAttribution.registrableDomain(domain)
            return !MeetingAttribution.isCalendarResource(domain) && registrable != own
                && !registrableExcluded.contains(registrable)
                && !MeetingAttribution.personalMailDomains.contains(registrable)
        })).sorted()
    }

    /// Your rules on what a frame shows (#324): the longest URL prefix, the GitHub repo, then
    /// the most specific domain, each over the frame's URL and its document's. Redacted and idle
    /// frames name nothing.
    static func ruleEvidence(
        _ frames: [TimelineFrame], documentURLs: [String: String], matcher: ProjectRuleMatcher
    ) -> [ProjectSpans.Evidence] {
        guard !matcher.isEmpty else { return [] }
        return frames.flatMap { frame -> [ProjectSpans.Evidence] in
            guard !frame.isRedacted, !frame.isIdle else { return [] }
            let urls = [frame.url, documentURLs[frame.captureId]]
            var rows: [ProjectSpans.Evidence] = []
            func add(_ entry: ProjectEntry?, _ rule: ProjectSpan.Rule) {
                guard let entry else { return }
                rows.append(ProjectSpans.Evidence(
                    scope: .frame(frame.captureId), project: entry.key, name: entry.name, rule: rule
                ))
            }
            add(matcher.project(forURLs: urls), .ruleUrlPrefix)
            let repo = ArtifactKey.resolve(url: frame.url, documentURL: documentURLs[frame.captureId])?
                .githubReference?.repo
            add(matcher.project(forRepo: repo), .ruleRepo)
            add(matcher.project(forHosts: urls.compactMap(ProjectRuleMatcher.host(of:))), .ruleDomain)
            return rows
        }
    }

    /// Your prompt windows (#321) in repos the catalog claims, and in repos a rule names (#324).
    private func agentEvidence(
        range: (start: Date, end: Date), blocks: [ActivityBlock], catalog: [ProjectEntry], matchers: Matchers
    ) throws -> [ProjectSpans.Evidence] {
        guard !catalog.isEmpty else { return [] }
        let store = AgentSessionStore(db)
        let prompts = try store.prompts(from: range.start.addingTimeInterval(-PromptWindows.after), to: range.end)
        guard !prompts.isEmpty else { return [] }
        let sessions = Dictionary(uniqueKeysWithValues: try store.sessions().map { ($0.id, $0) })
        let windows = prompts.map { prompt in
            let counted = sessions[prompt.sessionId]?.parentId ?? prompt.sessionId
            return PromptWindows.Prompt(
                at: prompt.at, sessionId: counted, repo: sessions[counted]?.repo,
                host: sessions[prompt.sessionId]?.host
            )
        }
        let lookFrom = range.start.addingTimeInterval(-PromptWindows.after - PromptWindows.before)
        let foreground = try ForegroundSessionStore(db).fetch(overlapping: lookFrom, to: range.end)
        let active = blocks
            .filter { !StatsAggregator.isInactive($0) }
            .map { DateInterval(start: $0.startAt, end: max($0.startAt, $0.endAt)) }
        return PromptWindows.attribute(prompts: windows, foreground: foreground, active: active, timeZone: timeZone)
            .flatMap { piece -> [ProjectSpans.Evidence] in
                guard piece.end > range.start, piece.start < range.end, let repo = piece.repo else { return [] }
                let scope = ProjectSpans.Evidence.Scope.stretch(
                    start: max(piece.start, range.start), end: min(piece.end, range.end)
                )
                return Self.repoEvidence(repo, scope: scope, catalog: catalog, matchers: matchers)
            }
    }

    /// What an agent session's repo names: the project named like it, at `agent_repo`; the
    /// project a repo rule on an entry names (#324) and every project a catalog repo rule names
    /// (#50), at `rule_repo`; less every project a negative repo rule rules out (#51). What the
    /// spans, heat and the timesheet's agent column all read.
    static func repoEvidence(
        _ repo: String, scope: ProjectSpans.Evidence.Scope, catalog: [ProjectEntry], matchers: Matchers
    ) -> [ProjectSpans.Evidence] {
        var rows: [ProjectSpans.Evidence] = []
        if let entry = project(forRepo: repo, in: catalog) {
            rows.append(ProjectSpans.Evidence(scope: scope, project: entry.key, name: entry.name, rule: .agentRepo))
        }
        if let entry = matchers.legacy.project(forRepo: repo) {
            rows.append(ProjectSpans.Evidence(scope: scope, project: entry.key, name: entry.name, rule: .ruleRepo))
        }
        for hit in matchers.catalog.hits(CatalogRuleMatcher.Input(repo: repo)) where hit.rule.kind == .repo {
            guard hit.target.kind == .project,
                  let entry = ProjectEntry.lookup(key: hit.target.key, in: catalog) else { continue }
            rows.append(ProjectSpans.Evidence(scope: scope, project: entry.key, name: entry.name, rule: .ruleRepo))
        }
        let ruledOut = negated(CatalogRuleMatcher.Input(repo: repo), by: matchers.negative)
        return rows.filter { $0.project.map { !ruledOut.contains($0) } ?? true }
    }

    /// The one project an agent session's repo goes to, as the spans decide it: a repo rule over
    /// the name match, and two rules that disagree give none.
    static func project(forAgentRepo repo: String, catalog: [ProjectEntry], matchers: Matchers) -> String? {
        let rows = repoEvidence(
            repo, scope: .stretch(start: .distantPast, end: .distantFuture), catalog: catalog, matchers: matchers
        )
        for tier in [ProjectSpan.Rule.ruleRepo, .agentRepo] {
            let keys = Set(rows.filter { $0.rule == tier }.compactMap(\.project))
            if keys.count > 1 { return nil }
            if let key = keys.first { return key }
        }
        return nil
    }

    /// The catalog's rules (#50) on what a frame shows: title, keyword, app, URL, domain and repo,
    /// over the frame's URL and its document's. A hit on a project is evidence at its kind's tier;
    /// a hit on a group is that group's general time, at the lowest tier, unless the model put the
    /// frame in a group the taxonomy holds (the model's answer beats a rule, #51); a hit on an
    /// entity decides nothing. Of several URL or domain hits that can decide, only the longest
    /// match counts, like `ProjectRuleMatcher`. Redacted and idle frames name nothing.
    static func catalogRuleEvidence(
        _ frames: [TimelineFrame], documentURLs: [String: String], matcher: CatalogRuleMatcher,
        catalog: [ProjectEntry], groups: [ProjectGroup]
    ) -> [ProjectSpans.Evidence] {
        guard !matcher.isEmpty else { return [] }
        let groupNames = Dictionary(groups.map { ($0.key, $0.name) }, uniquingKeysWith: { first, _ in first })
        return frames.flatMap { frame -> [ProjectSpans.Evidence] in
            guard !frame.isRedacted, !frame.isIdle else { return [] }
            let modelGroup = frame.groupKey.flatMap { groupNames[$0] } != nil
            var hits: [(hit: CatalogRuleMatcher.Hit, evidence: ProjectSpans.Evidence)] = []
            for input in catalogInputs(frame, documentURL: documentURLs[frame.captureId]) {
                for hit in matcher.hits(input) where !hits.contains(where: { $0.hit.rule.id == hit.rule.id }) {
                    let evidence: ProjectSpans.Evidence?
                    switch hit.target.kind {
                    case .project:
                        evidence = ProjectEntry.lookup(key: hit.target.key, in: catalog).flatMap { entry in
                            tier(of: hit.rule.kind).map { rule in
                                ProjectSpans.Evidence(
                                    scope: .frame(frame.captureId), project: entry.key, name: entry.name, rule: rule
                                )
                            }
                        }
                    case .group:
                        evidence = modelGroup ? nil : groupNames[hit.target.key].map { name in
                            ProjectSpans.Evidence(
                                scope: .frame(frame.captureId), project: ProjectSpans.groupKey(hit.target.key),
                                name: ProjectSpans.groupName(name), rule: .group
                            )
                        }
                    case .entity:
                        evidence = nil
                    }
                    if let evidence { hits.append((hit, evidence)) }
                }
            }
            // Pruned only among hits that decide, so a longer entity rule never hides a project's.
            for kind in [CatalogRuleKind.url, .domain] {
                let longest = hits.filter { $0.hit.rule.kind == kind }.map(\.hit.rule.match.count).max()
                hits.removeAll { $0.hit.rule.kind == kind && $0.hit.rule.match.count < (longest ?? 0) }
            }
            return hits.map(\.evidence)
        }
    }

    /// What a frame carries, as the catalog's rules read it: once per address it shows (its
    /// URL, its document's), or once with none.
    static func catalogInputs(_ frame: TimelineFrame, documentURL: String?) -> [CatalogRuleMatcher.Input] {
        let repo = ArtifactKey.resolve(url: frame.url, documentURL: documentURL)?.githubReference?.repo
        var urls: [String?] = []
        for url in [frame.url, documentURL] where url != nil && !urls.contains(url) { urls.append(url) }
        return (urls.isEmpty ? [nil] : urls).map { url in
            CatalogRuleMatcher.Input(
                title: frame.title, url: url, appKey: frame.appKey, bundleID: frame.bundleID,
                documentName: frame.document, repo: repo, at: frame.at
            )
        }
    }

    /// The span tier a catalog rule's hit decides at. A stretch rule is only ever negative.
    static func tier(of kind: CatalogRuleKind) -> ProjectSpan.Rule? {
        switch kind {
        case .url: .ruleUrlPrefix
        case .repo: .ruleRepo
        case .domain: .ruleDomain
        case .title: .ruleTitle
        case .keyword: .ruleKeyword
        case .app: .ruleApp
        case .stretch: nil
        }
    }

    /// The describer's group on a frame (#51), as `group:<key>` at the lowest tier: what a frame
    /// with a group and no project lands on. A group the taxonomy does not hold names nothing.
    static func groupEvidence(_ frames: [TimelineFrame], groups: [ProjectGroup]) -> [ProjectSpans.Evidence] {
        let names = Dictionary(groups.map { ($0.key, $0.name) }, uniquingKeysWith: { first, _ in first })
        return frames.compactMap { frame in
            guard !frame.isRedacted, !frame.isIdle, let group = frame.groupKey, let name = names[group] else { return nil }
            return ProjectSpans.Evidence(
                scope: .frame(frame.captureId), project: ProjectSpans.groupKey(group),
                name: ProjectSpans.groupName(name), rule: .group
            )
        }
    }

    /// Negative catalog rules (#50) as the allocator reads them (#51): a stretch rule rules its
    /// project out over its own time, clipped to the day; any other rules its target out on each
    /// frame it matches. An entity target rules nothing out.
    static func suppressions(
        _ frames: [TimelineFrame], documentURLs: [String: String], rules: [CatalogRule],
        range: (start: Date, end: Date)
    ) -> [ProjectSpans.Suppression] {
        let negatives = rules.filter(\.isNegative)
        guard !negatives.isEmpty else { return [] }
        var out: [ProjectSpans.Suppression] = []
        for rule in negatives where rule.kind == .stretch {
            guard let project = suppressedKey(rule.target), let stretch = CatalogRuleMatcher.stretch(rule.match)
            else { continue }
            let start = max(stretch.from, range.start), end = min(stretch.to, range.end)
            if end > start { out.append(ProjectSpans.Suppression(scope: .stretch(start: start, end: end), project: project)) }
        }
        let matcher = negativeMatcher(negatives)
        guard !matcher.isEmpty else { return out }
        for frame in frames where !frame.isRedacted && !frame.isIdle {
            var keys = Set<String>()
            for input in catalogInputs(frame, documentURL: documentURLs[frame.captureId]) {
                keys.formUnion(negated(input, by: matcher))
            }
            out += keys.sorted().map { ProjectSpans.Suppression(scope: .frame(frame.captureId), project: $0) }
        }
        return out
    }

    /// The negative rules other than stretch rules, turned positive: the matcher drops a negative
    /// rule's target from its positives, so flipped, they report which of them match.
    static func negativeMatcher(_ rules: [CatalogRule]) -> CatalogRuleMatcher {
        CatalogRuleMatcher(rules: rules.filter { $0.isNegative && $0.kind != .stretch }.map { rule in
            var rule = rule
            rule.negative = nil
            return rule
        })
    }

    /// The span keys the negative rules in `matcher` (from `negativeMatcher`) rule out for `input`.
    static func negated(_ input: CatalogRuleMatcher.Input, by matcher: CatalogRuleMatcher?) -> Set<String> {
        guard let matcher, !matcher.isEmpty else { return [] }
        return Set(matcher.hits(input).compactMap { suppressedKey($0.target) })
    }

    /// The span key a negative rule's target rules out: a project's key, a group's `group:<key>`;
    /// an entity rules nothing out.
    static func suppressedKey(_ target: CatalogRef) -> String? {
        switch target.kind {
        case .project: target.key
        case .group: ProjectSpans.groupKey(target.key)
        case .entity: nil
        }
    }

    /// The entry whose name or alias is the repo: `owner/name`, `name`, or `name` with `-`, `_`
    /// and `.` read as spaces, as `ShippedSection` groups a PR. The lowest key wins a tie.
    static func project(forRepo repo: String, in catalog: [ProjectEntry]) -> ProjectEntry? {
        let short = repo.split(separator: "/").last.map(String.init) ?? repo
        let spaced = String(short.map { "-_.".contains($0) ? " " : $0 })
        return catalog
            .filter { $0.matches(short) || $0.matches(repo) || $0.matches(spaced) }
            .min { $0.key < $1.key }
    }

    // MARK: Coverage

    /// What `worklens projects coverage` prints: counts over a range, under the span rules and
    /// under each frame alone with the meeting's company (what `byProject` did before #322).
    public struct Coverage: Sendable, Equatable {
        public var from: String
        public var to: String
        public var days: Int
        public var spans: SpanCoverage
        public var perFrame: SpanCoverage
    }

    /// One way of attributing, in minutes: what `coverage --json` prints for each.
    public struct CoverageMinutes: Encodable, Sendable, Equatable {
        public let screenMinutes: Int
        public let screenAttributedMinutes: Int
        /// Unattributed screen minutes by `ProjectSpan.Reason`.
        public let screenUnattributed: [String: Int]
        public let meetingMinutes: Int
        public let meetingAttributedMinutes: Int
        public let meetingUnattributed: [String: Int]
        /// Attributed minutes by the `ProjectSpan.Rule` that decided them.
        public let byRule: [String: Int]
        public let spans: Int
        public let absorbed: Int

        enum CodingKeys: String, CodingKey {
            case screenMinutes = "screen_minutes"
            case screenAttributedMinutes = "screen_attributed_minutes"
            case screenUnattributed = "screen_unattributed"
            case meetingMinutes = "meeting_minutes"
            case meetingAttributedMinutes = "meeting_attributed_minutes"
            case meetingUnattributed = "meeting_unattributed"
            case byRule = "by_rule"
            case spans, absorbed
        }

        public init(_ coverage: SpanCoverage) {
            func minutes(_ seconds: Double) -> Int { Int((seconds / 60).rounded()) }
            screenMinutes = minutes(coverage.screenSeconds)
            screenAttributedMinutes = minutes(coverage.screenAttributedSeconds)
            screenUnattributed = coverage.screenUnattributed.mapValues(minutes)
            meetingMinutes = minutes(coverage.meetingSeconds)
            meetingAttributedMinutes = minutes(coverage.meetingAttributedSeconds)
            meetingUnattributed = coverage.meetingUnattributed.mapValues(minutes)
            byRule = coverage.byRule.mapValues(minutes)
            spans = coverage.spans
            absorbed = coverage.absorbed
        }
    }

    /// `{from, to, days, spans, per_frame}`, the last two `CoverageMinutes`. Reasons and rules
    /// are fixed vocabularies: nothing here is ever a project key, a name or a title.
    public struct CoverageReport: Encodable, Sendable, Equatable {
        public let from: String
        public let to: String
        public let days: Int
        public let spans: CoverageMinutes
        public let perFrame: CoverageMinutes

        enum CodingKeys: String, CodingKey {
            case from, to, days, spans
            case perFrame = "per_frame"
        }

        public init(_ coverage: Coverage) {
            from = coverage.from
            to = coverage.to
            days = coverage.days
            spans = CoverageMinutes(coverage.spans)
            perFrame = CoverageMinutes(coverage.perFrame)
        }
    }

    /// The evidence `byProject` read before #322: each frame's key or hint, and the meeting's
    /// company (#318).
    static func perFrame(_ input: ProjectSpans.Input) -> ProjectSpans.Input {
        var input = input
        let before: Set<ProjectSpan.Rule> = [.meetingCompany, .projectKey, .projectHint]
        input.evidence = input.evidence.filter { before.contains($0.rule) }
        input.assignments = []
        return input
    }

    public func coverage(from: String, to: String) throws -> Coverage {
        let days = StatsService.days(from: from, to: to, timeZone: timeZone)
        var spans = SpanCoverage()
        var perFrame = SpanCoverage()
        for day in days {
            let blocks = try ActivityBlockStore(db).fetch(day: day)
            guard let accounting = try StatsService.accounting(
                db: db, day: day, timeZone: timeZone, now: now(), blocks: blocks,
                captures: try CaptureStore(db).fetch(day: day, timeZone: timeZone),
                sessions: try ForegroundSessionStore(db).fetch(day: day, timeZone: timeZone),
                baseIntervals: baseIntervals
            ) else { continue }
            let events = try ContextEventStore(db).events(day: day, timeZone: timeZone)
            let input = try input(day: day, accounting: accounting, blocks: blocks, events: events)
            spans = spans + ProjectSpans.coverage(ProjectSpans.build(input))
            perFrame = perFrame + ProjectSpans.coverage(ProjectSpans.build(Self.perFrame(input), policy: .perFrame))
        }
        return Coverage(from: from, to: to, days: days.count, spans: spans, perFrame: perFrame)
    }
}
