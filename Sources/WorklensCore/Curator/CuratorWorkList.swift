import Foundation

/// What one curator run looks at (#51), built from the describer's text and the catalog:
/// stretches the describer filed under no project, free-text hints the catalog does not know,
/// project names that look like duplicates, rules the describer often overruled, and people and
/// organisations with no line saying who they are to you. Pure apart from its inputs, so a test
/// can build one from frames alone.
public struct CuratorWorkList: Sendable, Equatable {
    /// A run of consecutive screenshots with no project.
    public struct Stretch: Sendable, Equatable {
        public var id: String
        public var from: Date
        public var to: Date
        public var minutes: Int
        public var hints: [String]
        public var summaries: [String]
        public var groups: [String]
        public var activities: [String]
        public var apps: [String]
    }

    /// A hint seen on the curated days that names nothing in the catalog, with its evidence over
    /// the last `hintWindowDays` days.
    public struct Hint: Sendable, Equatable {
        public var spelling: String
        public var minutesToday: Int
        public var minutes: Int
        public var days: Int
    }

    public struct Pair: Sendable, Equatable {
        public var a: String
        public var b: String
    }

    public struct WeakRule: Sendable, Equatable {
        /// The rule's id. Never shown to the model: it holds the match, which can be a URL.
        public var id: String
        public var agreed: Int
        public var disagreed: Int
        /// What the prompt calls it (`R1`, `R2`…); the tools map it back to `id`.
        public var handle: String = ""
    }

    public var days: [String]
    public var stretches: [Stretch] = []
    public var hints: [Hint] = []
    public var nearDuplicates: [Pair] = []
    public var weakRules: [WeakRule] = []
    /// Entity keys with no `whoToYou` line.
    public var entitiesWithoutLine: [String] = []
    /// #52: projects the migration left without a group, for a first grouping pass;
    /// `CuratorRunner` fills it from `CuratorRunner.groupingDueKey`.
    public var groupingReview: [String] = []

    /// The items that do not belong to the curated days (look-alike pairs, entities with no
    /// line), as stable ids, so a run can remember it offered them and leave them out for a while.
    public var offeredItems: [String] {
        nearDuplicates.map { Self.itemID($0) } + entitiesWithoutLine.map { "entity:" + $0 }
    }

    static func itemID(_ pair: Pair) -> String { "pair:" + [pair.a, pair.b].sorted().joined(separator: "|") }

    /// This list without the items in `offered`.
    public func excluding(_ offered: Set<String>) -> CuratorWorkList {
        guard !offered.isEmpty else { return self }
        var list = self
        list.nearDuplicates.removeAll { offered.contains(Self.itemID($0)) }
        list.entitiesWithoutLine.removeAll { offered.contains("entity:" + $0) }
        return list
    }

    /// Nothing worth a model call.
    public var isEmpty: Bool {
        stretches.isEmpty && hints.isEmpty && nearDuplicates.isEmpty && weakRules.isEmpty && entitiesWithoutLine.isEmpty
            && groupingReview.isEmpty
    }

    // MARK: Limits

    /// How far back a hint's evidence is counted (the project bar's window).
    public static let hintWindowDays = 30
    /// A gap longer than this between two screenshots ends a stretch.
    public static let stretchGap: TimeInterval = 5 * 60
    /// Stretches shorter than this are left out.
    public static let minimumStretchMinutes = 2
    static let maxStretches = 30
    static let maxHints = 20
    static let maxPairs = 10
    static let maxWeakRules = 10
    static let maxEntities = 15
    /// Projects offered to one run's grouping pass (#52); the rest wait for the next run.
    static let maxGroupingReview = 40
    static let maxSummaries = 3
    static let summaryLength = 140

    // MARK: Building

    /// - Parameters:
    ///   - frames: the described screenshots of the curated days, oldest first.
    ///   - tallies: hint evidence over the bar's window, from `CuratorEvidence.hintTallies`.
    ///   - assignments: stretches already filed by anyone, whose time is not unknown.
    ///   - votes: rule id → agreement totals.
    public static func build(
        days: [String], frames: [CuratorEvidence.Frame], tallies: [String: CuratorEvidence.Tally],
        taxonomy: Taxonomy, assignments: [ProjectAssignment], votes: [String: RuleVoteStore.Totals],
        now: Date, timeZone: TimeZone
    ) -> CuratorWorkList {
        var list = CuratorWorkList(days: days)
        let projects = taxonomy.projectList
        list.stretches = stretches(frames, now: now, timeZone: timeZone) {
            isUnknown($0, projects: projects, assignments: assignments)
        }
        list.hints = hints(frames, tallies: tallies, taxonomy: taxonomy)
        list.nearDuplicates = nearDuplicates(projects, neverMerge: taxonomy.neverMergeList)
        list.weakRules = weakRules(taxonomy.catalogRuleList, votes: votes)
        // Only those met on these days: seen on one of them, or named in what a frame was also about.
        // `also_about` holds refs (`entity:<key>`), as `DescribeWorker.clamped` stores them.
        let mentioned = Set(
            frames.flatMap(\.details.alsoAbout).compactMap(CatalogRef.init(rawValue:)).filter { $0.kind == .entity }.map(\.key)
        )
        let daySet = Set(days)
        list.entitiesWithoutLine = Array(
            taxonomy.entityList
                .filter { entity in
                    entity.whoToYou == nil
                        && (entity.lastSeen.map(daySet.contains) == true || mentioned.contains(entity.key))
                }
                .sorted { ($0.lastSeen ?? "", $0.key) > ($1.lastSeen ?? "", $1.key) }
                .prefix(maxEntities)
                .map(\.key)
        )
        return list
    }

    /// The describer said no listed project fits, or named none the catalog knows, and nobody has
    /// filed the time since.
    static func isUnknown(
        _ frame: CuratorEvidence.Frame, projects: [ProjectEntry], assignments: [ProjectAssignment]
    ) -> Bool {
        if assignments.contains(where: { $0.from <= frame.at && frame.at < $0.to }) { return false }
        if frame.details.projectNone { return true }
        if let key = frame.details.projectKey, ProjectEntry.lookup(key: key, in: projects) != nil { return false }
        if let hint = frame.details.projectHint, projects.contains(where: { $0.matches(hint) }) { return false }
        return true
    }

    /// Runs of unknown screenshots, walking every frame of the days in order: a frame filed under
    /// a project, a gap longer than `stretchGap` or local midnight ends a run, so a stretch never
    /// covers time the describer or anyone else filed, and never leaves its day.
    static func stretches(
        _ frames: [CuratorEvidence.Frame], now: Date, timeZone: TimeZone,
        isUnknown: (CuratorEvidence.Frame) -> Bool
    ) -> [Stretch] {
        var runs: [[CuratorEvidence.Frame]] = []
        var open = false
        for frame in frames {
            guard isUnknown(frame) else {
                open = false
                continue
            }
            if open, let last = runs.last?.last, frame.at.timeIntervalSince(last.end) <= stretchGap,
               DayBoundaries.dayString(frame.at, timeZone: timeZone) == DayBoundaries.dayString(last.at, timeZone: timeZone) {
                runs[runs.count - 1].append(frame)
            } else {
                runs.append([frame])
                open = true
            }
        }
        var stretches: [Stretch] = runs.compactMap { run in
            guard let first = run.first, let last = run.last else { return nil }
            let day = DayBoundaries.dayString(first.at, timeZone: timeZone)
            let dayEnd = DayBoundaries.range(day: day, timeZone: timeZone)?.end ?? last.end
            let seconds = run.reduce(0) { $0 + $1.seconds }
            let minutes = Int((seconds / 60).rounded())
            guard minutes >= minimumStretchMinutes else { return nil }
            var summaries: [String] = []
            for frame in run where !frame.isSensitive {
                guard let text = frame.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                      !summaries.contains(where: { $0.hasPrefix(String(text.prefix(summaryLength))) })
                else { continue }
                summaries.append(text.count > summaryLength ? String(text.prefix(summaryLength)) + "…" : text)
                if summaries.count == maxSummaries { break }
            }
            return Stretch(
                id: "", from: first.at, to: min(last.end, dayEnd, now), minutes: minutes,
                // A sensitive frame's hint can name what was on screen, so it stays out like its summary.
                hints: distinct(run.filter { !$0.isSensitive }.compactMap(\.details.projectHint)),
                summaries: summaries,
                groups: distinct(run.compactMap(\.details.groupKey)),
                activities: distinct(run.compactMap(\.details.activity)),
                apps: distinct(run.compactMap(\.appKey))
            )
        }
        if stretches.count > maxStretches {
            stretches = Array(stretches.sorted { $0.minutes > $1.minutes }.prefix(maxStretches)).sorted { $0.from < $1.from }
        }
        for index in stretches.indices { stretches[index].id = "S\(index + 1)" }
        return stretches
    }

    static func hints(
        _ frames: [CuratorEvidence.Frame], tallies: [String: CuratorEvidence.Tally], taxonomy: Taxonomy
    ) -> [Hint] {
        let projects = taxonomy.projectList
        let entities = taxonomy.entityList
        var today: [String: (spellings: [String: Int], minutes: Double)] = [:]
        for frame in frames where !frame.isSensitive {
            guard let hint = frame.details.projectHint?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !hint.isEmpty else { continue }
            let folded = ProjectEntry.fold(hint)
            guard !projects.contains(where: { $0.matches(hint) }), !entities.contains(where: { $0.matches(hint) })
            else { continue }
            today[folded, default: ([:], 0)].spellings[hint, default: 0] += 1
            today[folded, default: ([:], 0)].minutes += frame.seconds / 60
        }
        let hints = today.map { folded, value -> Hint in
            let spelling = value.spellings.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? folded
            let tally = tallies[folded] ?? CuratorEvidence.Tally()
            return Hint(
                spelling: spelling, minutesToday: Int(value.minutes.rounded()),
                minutes: Int(max(tally.minutes, value.minutes).rounded()), days: max(tally.days.count, 1)
            )
        }
        return Array(hints.sorted { ($0.minutesToday, $1.spelling) > ($1.minutesToday, $0.spelling) }.prefix(maxHints))
    }

    /// Pairs of projects whose names differ only in spacing and punctuation, where one name
    /// contains the other, or that are one or two letters apart. Pairs kept apart are left out.
    static func nearDuplicates(_ projects: [ProjectEntry], neverMerge: [NeverMergePair]) -> [Pair] {
        var pairs: [Pair] = []
        for (index, first) in projects.enumerated() {
            for second in projects[(index + 1)...] {
                guard !neverMerge.contains(where: { $0.covers(first.key, second.key) }),
                      looksAlike(first.name, second.name) else { continue }
                pairs.append(Pair(a: first.key, b: second.key))
                if pairs.count == maxPairs { return pairs }
            }
        }
        return pairs
    }

    static func looksAlike(_ first: String, _ second: String) -> Bool {
        let a = compact(first), b = compact(second)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        let shorter = a.count <= b.count ? a : b
        let longer = a.count <= b.count ? b : a
        if shorter.count >= 4, longer.hasPrefix(shorter) || longer.hasSuffix(shorter) { return true }
        guard shorter.count >= 5, longer.count - shorter.count <= 2 else { return false }
        return distance(a, b) <= (shorter.count >= 10 ? 2 : 1)
    }

    /// Folded, with everything but letters and digits taken out.
    static func compact(_ name: String) -> String {
        String(ProjectEntry.fold(name).filter { $0.isLetter || $0.isNumber })
    }

    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }

    /// Rules the describer disagreed with at least as often as it agreed, over at least four
    /// answers, that are not yet overruled (those the runner drops on its own). Only rules the
    /// curator may drop: one you wrote is never offered.
    static func weakRules(_ rules: [CatalogRule], votes: [String: RuleVoteStore.Totals]) -> [WeakRule] {
        let weak = rules.compactMap { rule -> WeakRule? in
            guard !rule.isNegative, rule.kind != .stretch, CuratorTools.mayDrop(rule),
                  let totals = votes[rule.id], totals.total >= 4,
                  totals.disagreed >= totals.agreed, !totals.isOverruled() else { return nil }
            return WeakRule(id: rule.id, agreed: totals.agreed, disagreed: totals.disagreed)
        }
        var listed = Array(weak.sorted { ($0.disagreed, $1.id) > ($1.disagreed, $0.id) }.prefix(maxWeakRules))
        for index in listed.indices { listed[index].handle = "R\(index + 1)" }
        return listed
    }

    private static func distinct(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { !$0.isEmpty && seen.insert(ProjectEntry.fold($0)).inserted }
    }

    // MARK: Rendering

    /// Projects shown by name in the prompt; the rest are counted and left to `search_projects`.
    static let maxListedProjects = 80

    /// The work list as the prompt's text: the catalog first (groups, listed projects), then each
    /// section. Describer text, names, minutes and days only. A project's status is
    /// `ProjectLifecycle.effectiveStatus` on `today` (now, in `timeZone`, when nil), so an archive
    /// or a revival counts at once rather than at the next refresh.
    public func render(
        taxonomy: Taxonomy, timeZone: TimeZone, today: String? = nil, settings: LifecycleSettings = .default
    ) -> String {
        let day = today ?? DayBoundaries.dayString(Date(), timeZone: timeZone)
        var lines: [String] = []
        lines.append("Days being curated: " + days.joined(separator: ", "))
        lines.append("")
        lines.append("Groups (key: name):")
        for group in taxonomy.groupList where group.enabled {
            lines.append("- \(group.key): \(group.name)")
        }
        // #52: a preset that is off is still there to use; set_group into one puts it in use
        // (`CatalogDraft.place`). A group of the person's own that is off stays out of reach.
        let unused = taxonomy.groupList.filter { !$0.enabled && $0.preset == true }.map { "\($0.key): \($0.name)" }
        if !unused.isEmpty {
            lines.append(
                "Groups not in use yet (set_group into one puts it in use, so use one only when a project clearly "
                    + "belongs there): " + unused.joined(separator: ", ")
            )
        }
        let off = taxonomy.groupList.filter { !$0.enabled && $0.preset != true }.map(\.key)
        if !off.isEmpty { lines.append("Groups the person turned off (never use): " + off.joined(separator: ", ")) }

        let projects = taxonomy.projectList
        var statuses: [String: ProjectStatus] = [:]
        for project in projects {
            statuses[project.key] = ProjectLifecycle.effectiveStatus(project, today: day, settings: settings)
        }
        let listed = projects
            .filter { statuses[$0.key] != .archived && statuses[$0.key] != .dormant }
            .sorted { ($0.heat ?? 0, $1.key) > ($1.heat ?? 0, $0.key) }
        lines.append("")
        lines.append("Projects (key: name [group, status]):")
        for project in listed.prefix(Self.maxListedProjects) {
            var tags = [project.group ?? "no group"]
            if let status = statuses[project.key] { tags.append(status.rawValue) }
            var line = "- \(project.key): \(project.name) [\(tags.joined(separator: ", "))]"
            let aliases = (project.aliases ?? []).prefix(4)
            if !aliases.isEmpty { line += " also called " + aliases.joined(separator: ", ") }
            lines.append(line)
        }
        let unlisted = projects.count - min(listed.count, Self.maxListedProjects)
        if unlisted > 0 { lines.append("\(unlisted) more projects (dormant or archived): use search_projects.") }

        if !stretches.isEmpty {
            lines.append("")
            lines.append("Stretches filed under no project:")
            let clock = DateFormatter()
            clock.locale = Locale(identifier: "en_US_POSIX")
            clock.timeZone = timeZone
            clock.dateFormat = "yyyy-MM-dd HH:mm"
            for stretch in stretches {
                var line = "- \(stretch.id): \(clock.string(from: stretch.from)) to \(clock.string(from: stretch.to)), "
                    + "\(stretch.minutes) min"
                if !stretch.groups.isEmpty { line += "; group " + stretch.groups.joined(separator: ", ") }
                if !stretch.activities.isEmpty { line += "; activity " + stretch.activities.joined(separator: ", ") }
                if !stretch.apps.isEmpty { line += "; apps " + stretch.apps.prefix(3).joined(separator: ", ") }
                if !stretch.hints.isEmpty { line += "; hints " + stretch.hints.prefix(4).map { "\"\($0)\"" }.joined(separator: ", ") }
                lines.append(line)
                for summary in stretch.summaries { lines.append("    \(summary)") }
            }
        }
        if !hints.isEmpty {
            lines.append("")
            lines.append("Hints that name nothing in the catalog (minutes on these days; over the last \(Self.hintWindowDays) days):")
            for hint in hints {
                lines.append("- \"\(hint.spelling)\": \(hint.minutesToday) min; \(hint.minutes) min over \(hint.days) days")
            }
        }
        if !nearDuplicates.isEmpty {
            lines.append("")
            lines.append("Names that look like duplicates:")
            for pair in nearDuplicates {
                let a = projects.first { $0.key == pair.a }?.name ?? pair.a
                let b = projects.first { $0.key == pair.b }?.name ?? pair.b
                lines.append("- \(pair.a) (\(a)) and \(pair.b) (\(b))")
            }
        }
        if !weakRules.isEmpty {
            lines.append("")
            lines.append("Rules the describer often disagreed with (agreed / overruled):")
            for weak in weakRules {
                var line = "- \(weak.handle): \(weak.agreed) / \(weak.disagreed)"
                if let rule = taxonomy.catalogRuleList.first(where: { $0.id == weak.id }) {
                    line += "; \(rule.kind.rawValue) rule"
                    // A URL or a domain stays out of the prompt.
                    if [.title, .keyword, .app, .repo].contains(rule.kind) { line += " \"\(rule.match)\"" }
                    line += " to \(rule.target.rawValue)"
                    if rule.target.kind == .project, let project = projects.first(where: { $0.key == rule.target.key }) {
                        line += " (\(project.name))"
                    } else if rule.target.kind == .group,
                              let group = taxonomy.groupList.first(where: { $0.key == rule.target.key }) {
                        line += " (\(group.name))"
                    }
                    line += ", made by \(rule.createdBy.rawValue)"
                }
                lines.append(line)
            }
        }
        if !groupingReview.isEmpty {
            lines.append("")
            lines.append(
                "Projects not checked for a group yet (key: name [group]). Put each one with no group where it "
                    + "belongs with set_group, a group not in use yet included when the project clearly belongs "
                    + "there; move one already in a group only when another fits it better; or gather 3 or more "
                    + "that share a clear theme with create_group. Leave a project where it is when nothing fits:"
            )
            for key in groupingReview {
                guard let project = projects.first(where: { $0.key == key }) else { continue }
                lines.append("- \(key): \(project.name) [\(project.group ?? "no group")]")
            }
        }
        if !entitiesWithoutLine.isEmpty {
            lines.append("")
            lines.append("People and organisations with no line saying who they are to the person:")
            for key in entitiesWithoutLine {
                guard let entity = taxonomy.entity(key: key) else { continue }
                var line = "- \(key): \(entity.name) (\(entity.kind.rawValue)"
                if let org = entity.organisation.flatMap({ taxonomy.entity(key: $0) }) { line += ", at \(org.name)" }
                if let role = entity.role { line += ", \(role)" }
                line += ")"
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }
}
