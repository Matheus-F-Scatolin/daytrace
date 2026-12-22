import Foundation

/// One stretch of the day on one project, or on none, and the rule that decided it (#322).
///
/// Spans never overlap and cover exactly the day accounting's screen and meeting seconds. A span
/// names its rule, never the URL, document, repo path or title behind it.
public struct ProjectSpan: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case screen
        case meeting
    }

    /// What decided a stretch, strongest first. `assignment` and `curatorAssignment` are
    /// stretches claimed for a project, applied after smoothing, yours first; the next twelve are
    /// evidence tiers; `detour` and `gapFill` are the smoothing that joined a stretch to its
    /// neighbours. Declaration order is rank order.
    public enum Rule: String, Codable, Sendable, CaseIterable {
        /// A stretch you assigned with `worklens projects assign` (#324). Wins over everything.
        case assignment
        /// A stretch the curator or an agent assigned (#51). Below yours, whatever its age.
        case curatorAssignment = "curator_assignment"
        /// The catalog key the screenshot model picked (#315 d5, #51 d7). A d7 model saw your
        /// rules as hints and may overrule them, so its answer outranks every rule tier (#51); a
        /// d5 or d6 answer keeps its old rank, below a resource claim (`tiersBeforeD7`).
        case projectKey = "project_key"
        /// A URL prefix you wrote on a project, the longest that matched (#324), or a catalog URL
        /// rule (#50).
        case ruleUrlPrefix = "rule_url_prefix"
        /// A repo you wrote on a project (#324) or a catalog repo rule (#50): a GitHub page on
        /// screen or an agent session.
        case ruleRepo = "rule_repo"
        /// A domain on a project (#318, #324) or a catalog domain rule (#50): a URL host on screen
        /// or a meeting's attendee domain, the most specific that matched.
        case ruleDomain = "rule_domain"
        /// A catalog title rule (#50) on the window title.
        case ruleTitle = "rule_title"
        /// A catalog keyword rule (#50) on the title, URL or document name.
        case ruleKeyword = "rule_keyword"
        /// A catalog app rule (#50) on the app key or bundle identifier.
        case ruleApp = "rule_app"
        /// The company a meeting's attendee domains named (#318).
        case meetingCompany = "meeting_company"
        /// A prompt you typed to a coding agent in a repo the catalog claims (#321).
        case agentRepo = "agent_repo"
        /// A document or PR on screen that a catalog entry claims (#319).
        case resourceKey = "resource_key"
        /// The describer's free-text hint, folded onto the catalog (#70, #90).
        case projectHint = "project_hint"
        /// A group and no project (#51): the span is keyed `group:<key>`, named
        /// "<Group> · general".
        case group
        /// One frame between two frames of one project took that project.
        case detour
        /// A short stretch with no frame between two stretches of one project took that project.
        case gapFill = "gap_fill"

        /// The evidence tiers, strongest first.
        public static let tiers: [Rule] = [
            .projectKey, .ruleUrlPrefix, .ruleRepo, .ruleDomain, .ruleTitle, .ruleKeyword, .ruleApp,
            .meetingCompany, .agentRepo, .resourceKey, .projectHint, .group,
        ]

        /// The evidence tiers on a frame whose model never saw your rules (d5, d6): its key sits
        /// where it sat before #51, below every rule, a meeting, an agent and a resource claim.
        public static let tiersBeforeD7: [Rule] = [
            .ruleUrlPrefix, .ruleRepo, .ruleDomain, .ruleTitle, .ruleKeyword, .ruleApp,
            .meetingCompany, .agentRepo, .resourceKey, .projectKey, .projectHint, .group,
        ]

        /// The tiers a d7 `project: "none"` blocks on its own frame (#51): every frame-level rule,
        /// the resource claim and the hint. A meeting's company and an agent's repo still decide.
        public static let blockedByNone: Set<Rule> = [
            .ruleUrlPrefix, .ruleRepo, .ruleDomain, .ruleTitle, .ruleKeyword, .ruleApp, .resourceKey, .projectHint,
        ]
    }

    /// Why a stretch has no project.
    public enum Reason: String, Codable, Sendable, CaseIterable {
        /// Nothing on record named a project.
        case noEvidence = "no_evidence"
        /// The frame has no description yet.
        case undescribed
        /// The frame was redacted, so its words name nothing.
        case redacted
        /// A meeting no company was named for.
        case meetingWithoutCompany = "meeting_without_company"
        /// Two pieces of evidence of the same strength named different projects.
        case conflict
    }

    public var start: Date
    public var end: Date
    public var kind: Kind
    /// The project key, or nil when the stretch is unattributed.
    public var project: String?
    public var name: String?
    /// The rule behind most of the span's seconds. Nil on an unattributed span.
    public var rule: Rule?
    /// Seconds per `Rule` raw value; empty on an unattributed span.
    public var secondsByRule: [String: Double]
    /// How many one-frame detours the span absorbed.
    public var absorbed: Int
    /// Why the span has no project. Nil when it has one.
    public var unattributed: Reason?
    /// Keys weaker evidence named inside the span. Counted nowhere.
    public var overridden: [String]?
    /// The span's group key (#51): the project's group in the catalog, else the group its frames
    /// were put in. Nil when neither names one.
    public var group: String?
    /// The activity (`ActivityVocabulary` key) behind most of the span's frames (#51): the frame's
    /// own, else its task key's mapping. Nil when no frame has one.
    public var activity: String?
    /// The other refs (`project:<key>`, `entity:<key>`) the span's frames touched (#51), sorted,
    /// without minutes. Nil when none did.
    public var alsoAbout: [String]?

    public init(
        start: Date, end: Date, kind: Kind, project: String? = nil, name: String? = nil, rule: Rule? = nil,
        secondsByRule: [String: Double] = [:], absorbed: Int = 0, unattributed: Reason? = nil,
        overridden: [String]? = nil, group: String? = nil, activity: String? = nil, alsoAbout: [String]? = nil
    ) {
        self.start = start
        self.end = end
        self.kind = kind
        self.project = project
        self.name = name
        self.rule = rule
        self.secondsByRule = secondsByRule
        self.absorbed = absorbed
        self.unattributed = unattributed
        self.overridden = overridden
        self.group = group
        self.activity = activity
        self.alsoAbout = alsoAbout
    }

    public var seconds: Double { max(0, end.timeIntervalSince(start)) }

    // A busy day has a couple of hundred spans, so the JSON leaves out what it can: no `name`
    // (`byProject` maps each key to its name), no `secondsByRule` when one rule, the span's
    // `rule`, decided all of it or none did, no `absorbed` when nothing was.
    enum CodingKeys: String, CodingKey {
        case start, end, kind, project, name, rule, secondsByRule, absorbed, unattributed, overridden
        case group, activity, alsoAbout
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let start = try container.decode(Date.self, forKey: .start)
        let end = try container.decode(Date.self, forKey: .end)
        let rule = try container.decodeIfPresent(Rule.self, forKey: .rule)
        let project = try container.decodeIfPresent(String.self, forKey: .project)
        let whole = project != nil ? rule.map { [$0.rawValue: max(0, end.timeIntervalSince(start))] } : nil
        self.init(
            start: start,
            end: end,
            kind: try container.decode(Kind.self, forKey: .kind),
            project: project,
            name: try container.decodeIfPresent(String.self, forKey: .name),
            rule: rule,
            secondsByRule: try container.decodeIfPresent([String: Double].self, forKey: .secondsByRule) ?? whole ?? [:],
            absorbed: try container.decodeIfPresent(Int.self, forKey: .absorbed) ?? 0,
            unattributed: try container.decodeIfPresent(Reason.self, forKey: .unattributed),
            overridden: try container.decodeIfPresent([String].self, forKey: .overridden),
            group: try container.decodeIfPresent(String.self, forKey: .group),
            activity: try container.decodeIfPresent(String.self, forKey: .activity),
            alsoAbout: try container.decodeIfPresent([String].self, forKey: .alsoAbout)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(start, forKey: .start)
        try container.encode(end, forKey: .end)
        try container.encode(kind, forKey: .kind)
        try container.encodeIfPresent(project, forKey: .project)
        try container.encodeIfPresent(rule, forKey: .rule)
        let oneRule = project != nil && secondsByRule.count == 1
            && rule.flatMap { secondsByRule[$0.rawValue] }.map { abs($0 - seconds) < 0.001 } == true
        if !secondsByRule.isEmpty, !oneRule { try container.encode(secondsByRule, forKey: .secondsByRule) }
        if absorbed > 0 { try container.encode(absorbed, forKey: .absorbed) }
        try container.encodeIfPresent(unattributed, forKey: .unattributed)
        try container.encodeIfPresent(overridden, forKey: .overridden)
        try container.encodeIfPresent(group, forKey: .group)
        try container.encodeIfPresent(activity, forKey: .activity)
        try container.encodeIfPresent(alsoAbout, forKey: .alsoAbout)
    }
}

/// Counts over a set of spans: what `worklens projects coverage` prints. Seconds and counts only,
/// never a project key or a name.
public struct SpanCoverage: Codable, Sendable, Equatable {
    public var screenSeconds: Double = 0
    public var screenAttributedSeconds: Double = 0
    /// Unattributed screen seconds by `ProjectSpan.Reason` raw value.
    public var screenUnattributed: [String: Double] = [:]
    public var meetingSeconds: Double = 0
    public var meetingAttributedSeconds: Double = 0
    public var meetingUnattributed: [String: Double] = [:]
    /// Attributed seconds, screen and meeting, by `ProjectSpan.Rule` raw value.
    public var byRule: [String: Double] = [:]
    public var spans = 0
    public var absorbed = 0

    public init() {}

    public static func + (lhs: SpanCoverage, rhs: SpanCoverage) -> SpanCoverage {
        var sum = lhs
        sum.screenSeconds += rhs.screenSeconds
        sum.screenAttributedSeconds += rhs.screenAttributedSeconds
        sum.screenUnattributed.merge(rhs.screenUnattributed, uniquingKeysWith: +)
        sum.meetingSeconds += rhs.meetingSeconds
        sum.meetingAttributedSeconds += rhs.meetingAttributedSeconds
        sum.meetingUnattributed.merge(rhs.meetingUnattributed, uniquingKeysWith: +)
        sum.byRule.merge(rhs.byRule, uniquingKeysWith: +)
        sum.spans += rhs.spans
        sum.absorbed += rhs.absorbed
        return sum
    }
}

/// Turns a day's evidence into project spans (#322). Pure and deterministic: no clock, no
/// database, ties broken by key, and the same input in any order gives the same spans.
///
/// 1. The day accounting's meeting, screen and battery-sparse stretches are the only time spans
///    cover; every other bucket (idle, locked, away, asleep, not running, paused, unexplained) is a
///    hard break nothing joins across.
/// 2. A frame stands for its tick, cut at the next frame. Frame evidence covers that piece;
///    stretch evidence covers its own start and end.
/// 3. Each moment takes its strongest tier. Two projects at that tier are a `conflict`; weaker
///    projects that disagree go to `overridden`. A d7 model's answer is the strongest tier and
///    your rules come next (#51): a rule is evidence a model that saw it may overrule. A d5 or d6
///    answer keeps its old rank, below a resource claim. A frame the
///    model answered `none` for takes no frame-level rule, resource claim or hint. In a meeting
///    only a domain rule on its attendees and the meeting's company count, so screen under a
///    meeting counts once, as the meeting. A frame with a group and nothing stronger lands on
///    `group:<key>`. A negative rule's target is dropped wherever the rule suppresses it.
/// 4. Smoothing: one frame decided by `project_key`, a hint, a group or nothing between two
///    stretches of one project takes it (`detour`); a stretch with no frame of up to `maximumGap`
///    between two stretches of one project takes it (`gap_fill`). A redacted or idle frame is
///    never absorbed, and nothing takes a project suppressed there.
/// 5. Assignments (#324) claim the screen and meeting seconds under them after smoothing: yours
///    over the curator's or an agent's whatever their age (#51), then the newest. A curator's or
///    agent's never claims time a negative rule suppresses its project on. Idle and redacted
///    frames keep their reason.
public enum ProjectSpans {
    /// The longest stretch with no frame that smoothing fills: `TimelineWriter.minimumGapTolerance`.
    public static let maximumGap: TimeInterval = TimelineWriter.minimumGapTolerance

    /// The prefix of a group-only span's key (#51): `group:<key>`.
    public static let groupPrefix = "group:"

    /// The span key for time with a group and no project.
    public static func groupKey(_ group: String) -> String { groupPrefix + group }

    /// The group a `group:<key>` span key names, or nil for a project key.
    public static func group(ofKey key: String) -> String? {
        key.hasPrefix(groupPrefix) ? String(key.dropFirst(groupPrefix.count)).nonEmpty : nil
    }

    /// What a group-only span is called: "<Group name> · general". English, like every value
    /// written about the day.
    public static func groupName(_ groupName: String) -> String { groupName + " · general" }

    public struct Frame: Sendable, Equatable {
        public var id: String
        public var at: Date
        /// The frame's own interval; nil falls back to `Input.tick`.
        public var interval: TimeInterval?
        public var isDescribed: Bool
        public var isIdle: Bool
        public var isRedacted: Bool
        /// d7 (#51): the model looked and said no listed project fits. Blocks the frame-level
        /// rule, resource and hint tiers on this frame.
        public var projectNone: Bool
        /// The group the model put the frame in (#51).
        public var group: String?
        /// The frame's activity: the model's, else its task key's mapping (#51).
        public var activity: String?
        /// The other refs the frame touched (#51).
        public var alsoAbout: [String]
        /// d7 or later (#51): the model saw your rules, so its key outranks them. False puts the
        /// key back below them (`ProjectSpan.Rule.tiersBeforeD7`).
        public var modelSawHints: Bool

        public init(
            id: String, at: Date, interval: TimeInterval? = nil, isDescribed: Bool = true,
            isIdle: Bool = false, isRedacted: Bool = false, projectNone: Bool = false, group: String? = nil,
            activity: String? = nil, alsoAbout: [String] = [], modelSawHints: Bool = true
        ) {
            self.id = id
            self.at = at
            self.interval = interval
            self.isDescribed = isDescribed
            self.isIdle = isIdle
            self.isRedacted = isRedacted
            self.projectNone = projectNone
            self.group = group
            self.activity = activity
            self.alsoAbout = alsoAbout
            self.modelSawHints = modelSawHints
        }
    }

    /// One piece of evidence: a project (or, for a meeting, possibly none) over a frame's piece or
    /// over a stretch. New sources append rows; nothing here knows where a row came from.
    public struct Evidence: Sendable, Equatable {
        public enum Scope: Sendable, Equatable {
            case frame(String)
            case stretch(start: Date, end: Date)
        }

        public var scope: Scope
        public var project: String?
        public var name: String?
        public var rule: ProjectSpan.Rule
        /// Refs the time is also about when this row decides it (#52): a meeting with an
        /// organisation's domain names `entity:<key>`.
        public var alsoAbout: [String]

        public init(
            scope: Scope, project: String?, name: String? = nil, rule: ProjectSpan.Rule, alsoAbout: [String] = []
        ) {
            self.scope = scope
            self.project = project
            self.name = name
            self.rule = rule
            self.alsoAbout = alsoAbout
        }
    }

    /// A negative rule's verdict (#50, #51): `project` (a key, or `group:<key>`) is not what this
    /// frame or this stretch is. Evidence naming it there is dropped, smoothing never gives it
    /// there, and only your own assignment can still claim it.
    public struct Suppression: Sendable, Equatable {
        public var scope: Evidence.Scope
        public var project: String

        public init(scope: Evidence.Scope, project: String) {
            self.scope = scope
            self.project = project
        }
    }

    /// A stretch claimed for one project (#324, #51). It overrides whatever decided the screen
    /// and meeting seconds under it, after smoothing; idle and redacted frames keep their reason.
    public struct Assignment: Sendable, Equatable {
        public var start: Date
        public var end: Date
        /// `ProjectAssignment.noProject` for a stretch you took out of every project.
        public var project: String
        public var name: String?
        /// Higher wins an overlap between two of the same hand: the newest assignment.
        public var order: Int
        /// Yours (`created_by = user`). Yours wins over the curator's or an agent's whatever
        /// their order.
        public var byUser: Bool

        public init(
            start: Date, end: Date, project: String, name: String? = nil, order: Int = 0, byUser: Bool = true
        ) {
            self.start = start
            self.end = end
            self.project = project
            self.name = name
            self.order = order
            self.byUser = byUser
        }
    }

    public struct Input: Sendable, Equatable {
        /// The day accounting's spans: covered and hard-break stretches alike.
        public var accounting: [DayAccounting.Span]
        public var frames: [Frame]
        public var evidence: [Evidence]
        /// A frame's tick when it recorded none: `BlockBuilder.tick`'s fallback.
        public var tick: TimeInterval
        public var assignments: [Assignment]
        /// Negative rules' verdicts (#51).
        public var suppressions: [Suppression]
        /// Project key → its group key in the catalog (#51).
        public var projectGroups: [String: String]

        public init(
            accounting: [DayAccounting.Span], frames: [Frame], evidence: [Evidence], tick: TimeInterval = 60,
            assignments: [Assignment] = [], suppressions: [Suppression] = [], projectGroups: [String: String] = [:]
        ) {
            self.accounting = accounting
            self.frames = frames
            self.evidence = evidence
            self.tick = tick
            self.assignments = assignments
            self.suppressions = suppressions
            self.projectGroups = projectGroups
        }
    }

    public struct Policy: Sendable, Equatable {
        public var absorbsDetours: Bool
        public var maximumGap: TimeInterval

        public init(absorbsDetours: Bool, maximumGap: TimeInterval) {
            self.absorbsDetours = absorbsDetours
            self.maximumGap = maximumGap
        }

        public static let `default` = Policy(absorbsDetours: true, maximumGap: ProjectSpans.maximumGap)
        /// Each frame alone, no smoothing: what `byProject` did before #322.
        public static let perFrame = Policy(absorbsDetours: false, maximumGap: 0)
    }

    // MARK: Build

    /// What one elementary stretch was decided as, before smoothing.
    private struct Decision: Equatable {
        var project: String?
        var name: String?
        var rule: ProjectSpan.Rule?
        var reason: ProjectSpan.Reason?
        /// Weaker keys that disagreed.
        var overridden: Set<String> = []
        /// A stretch no frame stands for.
        var frameless = false
        /// Idle or redacted: never absorbed, never walked through.
        var barrier = false
        /// Keys a negative rule rules out here (#51).
        var suppressed: Set<String> = []
    }

    /// What the frames under a stretch said besides its project (#51), weighed by seconds.
    private struct Facets {
        var activity: [String: Double] = [:]
        var group: [String: Double] = [:]
        var alsoAbout: Set<String> = []

        mutating func add(_ frame: Frame, seconds: Double) {
            if let activity = frame.activity { self.activity[activity, default: 0] += seconds }
            if let group = frame.group { self.group[group, default: 0] += seconds }
            alsoAbout.formUnion(frame.alsoAbout)
        }

        mutating func add(_ other: Facets) {
            activity.merge(other.activity, uniquingKeysWith: +)
            group.merge(other.group, uniquingKeysWith: +)
            alsoAbout.formUnion(other.alsoAbout)
        }

        func scaled(_ share: Double) -> Facets {
            Facets(activity: activity.mapValues { $0 * share }, group: group.mapValues { $0 * share }, alsoAbout: alsoAbout)
        }

        /// The key with the most seconds, the lower key on a tie.
        static func dominant(_ seconds: [String: Double]) -> String? {
            seconds.filter { $0.value > 0 }
                .max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key
        }
    }

    /// Adjacent stretches with one decision.
    private struct Segment {
        var start: Date
        var end: Date
        var kind: ProjectSpan.Kind
        var decision: Decision
        var secondsByRule: [String: Double]
        var frames: Set<String>
        var facets = Facets()
        /// A one-frame detour smoothing gave its neighbours' project.
        var isDetour = false
        var seconds: Double { end.timeIntervalSince(start) }

        var isGap: Bool {
            kind == .screen && decision.project == nil && decision.reason == .noEvidence
                && decision.frameless && !decision.barrier
        }

        /// One frame decided by `project_key`, a hint, a group or nothing.
        var isWeakSingleFrame: Bool {
            guard kind == .screen, frames.count == 1, !decision.barrier, !decision.frameless else { return false }
            if decision.project == nil {
                return decision.reason == .noEvidence || decision.reason == .undescribed
            }
            let weak: Set<String> = [
                ProjectSpan.Rule.projectKey.rawValue, ProjectSpan.Rule.projectHint.rawValue,
                ProjectSpan.Rule.group.rawValue,
            ]
            return secondsByRule.keys.allSatisfy(weak.contains)
        }
    }

    public static func build(_ input: Input, policy: Policy = .default) -> [ProjectSpan] {
        let covered = coveredStretches(input.accounting)
        guard !covered.isEmpty else { return [] }

        let frames = input.frames.sorted { $0.at == $1.at ? $0.id < $1.id : $0.at < $1.at }
        var pieces: [(start: Date, end: Date, frame: Frame)] = []
        for (index, frame) in frames.enumerated() {
            var end = frame.at.addingTimeInterval(frame.interval ?? input.tick)
            if index + 1 < frames.count { end = min(end, frames[index + 1].at) }
            if end > frame.at { pieces.append((frame.at, end, frame)) }
        }

        var frameEvidence: [String: [Evidence]] = [:]
        var stretchEvidence: [(start: Date, end: Date, evidence: Evidence)] = []
        for row in input.evidence {
            switch row.scope {
            case let .frame(id): frameEvidence[id, default: []].append(row)
            case let .stretch(start, end) where end > start: stretchEvidence.append((start, end, row))
            case .stretch: continue
            }
        }
        let suppressions = SuppressionIndex(input.suppressions)

        var points = Set<Date>()
        for stretch in covered { points.insert(stretch.start); points.insert(stretch.end) }
        for piece in pieces { points.insert(piece.start); points.insert(piece.end) }
        for row in stretchEvidence { points.insert(row.start); points.insert(row.end) }
        for row in suppressions.stretches { points.insert(row.start); points.insert(row.end) }
        let cuts = points.sorted()

        var segments: [Segment] = []
        var coveredIndex = 0
        var pieceIndex = 0
        for index in 0..<max(0, cuts.count - 1) {
            let start = cuts[index], end = cuts[index + 1]
            let middle = start.addingTimeInterval(end.timeIntervalSince(start) / 2)
            while coveredIndex < covered.count, covered[coveredIndex].end <= middle { coveredIndex += 1 }
            guard coveredIndex < covered.count, covered[coveredIndex].start <= middle else { continue }
            let kind = covered[coveredIndex].kind
            while pieceIndex < pieces.count, pieces[pieceIndex].end <= middle { pieceIndex += 1 }
            let frame = pieceIndex < pieces.count && pieces[pieceIndex].start <= middle ? pieces[pieceIndex].frame : nil
            var rows = frame.map { frameEvidence[$0.id] ?? [] } ?? []
            rows += stretchEvidence.filter { $0.start <= middle && middle < $0.end }.map(\.evidence)
            let suppressed = suppressions.at(middle, frame: frame)
            let decision = decide(kind: kind, frame: frame, evidence: rows, suppressed: suppressed)
            let seconds = end.timeIntervalSince(start)
            var facets = Facets()
            if let frame, !decision.barrier { facets.add(frame, seconds: seconds) }
            if let project = decision.project {
                for row in rows where row.project == project { facets.alsoAbout.formUnion(row.alsoAbout) }
            }
            if var last = segments.last, last.end == start, last.kind == kind, sameRun(last.decision, decision) {
                last.end = end
                last.decision.overridden.formUnion(decision.overridden)
                if let rule = decision.rule { last.secondsByRule[rule.rawValue, default: 0] += seconds }
                if let frame { last.frames.insert(frame.id) }
                last.facets.add(facets)
                segments[segments.count - 1] = last
            } else {
                segments.append(Segment(
                    start: start, end: end, kind: kind, decision: decision,
                    secondsByRule: decision.rule.map { [$0.rawValue: seconds] } ?? [:],
                    frames: frame.map { [$0.id] } ?? [], facets: facets
                ))
            }
        }

        return merged(
            assigned(smoothed(segments, policy: policy), input.assignments),
            projectGroups: input.projectGroups
        )
    }

    /// Assignments cut the smoothed segments at their edges and claim the pieces under them:
    /// yours first, then the highest `order`. Idle and redacted pieces are never claimed, and a
    /// curator's or agent's never claims a piece its project is suppressed on.
    private static func assigned(_ segments: [Segment], _ assignments: [Assignment]) -> [Segment] {
        let usable = assignments.filter { $0.end > $0.start }
        guard !usable.isEmpty else { return segments }
        var out: [Segment] = []
        for segment in segments {
            let touching = usable.filter { $0.start < segment.end && $0.end > segment.start }
                .filter { $0.byUser || !segment.decision.suppressed.contains($0.project) }
            guard !segment.decision.barrier, !touching.isEmpty, segment.seconds > 0 else {
                out.append(segment)
                continue
            }
            var cuts: Set<Date> = [segment.start, segment.end]
            for assignment in touching {
                if assignment.start > segment.start { cuts.insert(assignment.start) }
                if assignment.end < segment.end { cuts.insert(assignment.end) }
            }
            let edges = cuts.sorted()
            var detourKept = !segment.isDetour
            for index in 0..<(edges.count - 1) {
                var piece = segment
                piece.start = edges[index]
                piece.end = edges[index + 1]
                let share = piece.seconds / segment.seconds
                piece.facets = segment.facets.scaled(share)
                let middle = piece.start.addingTimeInterval(piece.seconds / 2)
                let winner = touching
                    .filter { $0.start <= middle && middle < $0.end }
                    .max { ($0.byUser ? 1 : 0, $0.order) < ($1.byUser ? 1 : 0, $1.order) }
                if let winner {
                    if let project = piece.decision.project, project != winner.project {
                        piece.decision.overridden.insert(project)
                    }
                    if winner.project == ProjectAssignment.noProject {
                        piece.decision.project = nil
                        piece.decision.name = nil
                        piece.decision.rule = nil
                        piece.decision.reason = .noEvidence
                        piece.secondsByRule = [:]
                    } else {
                        let rule: ProjectSpan.Rule = winner.byUser ? .assignment : .curatorAssignment
                        piece.decision.project = winner.project
                        piece.decision.name = winner.name ?? winner.project
                        piece.decision.rule = rule
                        piece.decision.reason = nil
                        piece.secondsByRule = [rule.rawValue: piece.seconds]
                    }
                    piece.isDetour = false
                } else {
                    piece.secondsByRule = segment.secondsByRule.mapValues { $0 * share }
                    piece.isDetour = !detourKept
                    detourKept = true
                }
                out.append(piece)
            }
        }
        return out
    }

    /// The accounting's meeting and screen stretches, sorted, equal neighbours joined.
    private static func coveredStretches(
        _ accounting: [DayAccounting.Span]
    ) -> [(start: Date, end: Date, kind: ProjectSpan.Kind)] {
        var out: [(start: Date, end: Date, kind: ProjectSpan.Kind)] = []
        let sorted = accounting.sorted {
            ($0.start, $0.end, $0.bucket.rawValue) < ($1.start, $1.end, $1.bucket.rawValue)
        }
        for span in sorted where span.end > span.start {
            let kind: ProjectSpan.Kind
            switch span.bucket {
            case .meeting: kind = .meeting
            case .screen, .batterySparse: kind = .screen
            default: continue
            }
            if let last = out.last, last.kind == kind, last.end == span.start {
                out[out.count - 1].end = span.end
            } else if let last = out.last, span.start < last.end {
                // Overlapping input is clipped, so spans never overlap.
                guard span.end > last.end else { continue }
                out.append((last.end, span.end, kind))
            } else {
                out.append((span.start, span.end, kind))
            }
        }
        return out
    }

    /// Two elementary decisions that belong to one segment.
    private static func sameRun(_ a: Decision, _ b: Decision) -> Bool {
        a.project == b.project && a.reason == b.reason && a.frameless == b.frameless && a.barrier == b.barrier
            && a.suppressed == b.suppressed
    }

    /// One moment's decision: the strongest tier present wins.
    private static func decide(
        kind: ProjectSpan.Kind, frame: Frame?, evidence: [Evidence], suppressed: Set<String> = []
    ) -> Decision {
        if kind == .screen, let frame, frame.isRedacted {
            return Decision(reason: .redacted, barrier: true, suppressed: suppressed)
        }
        if kind == .screen, let frame, frame.isIdle {
            return Decision(reason: .noEvidence, barrier: true, suppressed: suppressed)
        }
        let saidNone = frame?.projectNone ?? false
        // In a meeting, only a domain rule on the meeting itself and the meeting's company
        // decide. On screen, a domain rule counts only from the frame's own URL.
        let usable = evidence.filter { isUsable($0, kind: kind, saidNone: saidNone, suppressed: suppressed) }
        func decides(_ row: Evidence) -> Bool {
            let onStretch: Bool
            if case .stretch = row.scope { onStretch = true } else { onStretch = false }
            switch (kind, row.rule) {
            case (.meeting, .meetingCompany): return true
            case (.meeting, .ruleDomain): return onStretch
            case (.meeting, _): return false
            case (.screen, .ruleDomain): return !onStretch
            case (.screen, _): return true
            }
        }

        func keys(_ rows: [Evidence]) -> Set<String> { Set(rows.compactMap(\.project)) }
        // A d5 or d6 key was picked blind to your rules, so it keeps its old rank (#51).
        let tiers = (frame?.modelSawHints ?? true) ? ProjectSpan.Rule.tiers : ProjectSpan.Rule.tiersBeforeD7
        func rank(_ rule: ProjectSpan.Rule) -> Int { tiers.firstIndex(of: rule) ?? tiers.count }
        // A frame's group is a fallback, not a competing project: never listed as overridden.
        func weaker(than rule: ProjectSpan.Rule) -> Set<String> {
            keys(usable.filter { rank($0.rule) > rank(rule) && $0.rule != .group })
        }

        for tier in tiers {
            let rows = usable.filter { $0.rule == tier && decides($0) }
            let named = keys(rows)
            if named.count > 1 {
                return Decision(reason: .conflict, overridden: weaker(than: tier), suppressed: suppressed)
            }
            if let key = named.first {
                let name = rows.filter { $0.project == key }.compactMap(\.name).min() ?? key
                var overridden = weaker(than: tier)
                overridden.remove(key)
                return Decision(project: key, name: name, rule: tier, overridden: overridden, suppressed: suppressed)
            }
        }
        if kind == .meeting {
            return Decision(
                reason: .meetingWithoutCompany, overridden: keys(usable.filter { $0.rule != .group }),
                suppressed: suppressed
            )
        }
        guard let frame else { return Decision(reason: .noEvidence, frameless: true, suppressed: suppressed) }
        return Decision(reason: frame.isDescribed ? .noEvidence : .undescribed, suppressed: suppressed)
    }

    /// Whether `row` may decide a moment of `kind`: a meeting's company never decides on screen,
    /// a negative rule takes its target out everywhere (#51), and a model's "none" takes out its
    /// frame's rules, resource claims and hint. What `decide` and `surviving` both filter with.
    static func isUsable(
        _ row: Evidence, kind: ProjectSpan.Kind, saidNone: Bool, suppressed: Set<String>
    ) -> Bool {
        if kind == .screen, row.rule == .meetingCompany { return false }
        if let project = row.project, suppressed.contains(project) { return false }
        if saidNone, case .frame = row.scope, ProjectSpan.Rule.blockedByNone.contains(row.rule) { return false }
        return true
    }

    /// The negative rules' verdicts by frame and by stretch.
    struct SuppressionIndex {
        var frames: [String: Set<String>] = [:]
        var stretches: [(start: Date, end: Date, project: String)] = []

        init(_ rows: [Suppression]) {
            for row in rows {
                switch row.scope {
                case let .frame(id): frames[id, default: []].insert(row.project)
                case let .stretch(start, end) where end > start: stretches.append((start, end, row.project))
                case .stretch: continue
                }
            }
        }

        /// The keys ruled out at `moment`, on `frame` when one stands there.
        func at(_ moment: Date, frame: Frame?) -> Set<String> {
            var keys = frame.map { frames[$0.id] ?? [] } ?? []
            for row in stretches where row.start <= moment && moment < row.end { keys.insert(row.project) }
            return keys
        }
    }

    /// The evidence that survives the negative rules and a d7 `none` (#51), with no contest
    /// between tiers: a frame's rows on a frame that is neither idle nor redacted, filtered as
    /// `decide` filters them on screen, and each stretch row less the time a negative stretch
    /// rule takes its project off. What heat counts, so it never counts a row the spans throw
    /// away. A row on a frame `input` does not hold is dropped.
    public static func surviving(_ input: Input) -> [Evidence] {
        let suppressions = SuppressionIndex(input.suppressions)
        let frames = Dictionary(input.frames.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var out: [Evidence] = []
        for row in input.evidence {
            switch row.scope {
            case let .frame(id):
                guard let frame = frames[id], !frame.isIdle, !frame.isRedacted,
                      isUsable(row, kind: .screen, saidNone: frame.projectNone,
                               suppressed: suppressions.at(frame.at, frame: frame))
                else { continue }
                out.append(row)
            case let .stretch(start, end):
                guard end > start else { continue }
                var pieces = [(start: start, end: end)]
                for cut in suppressions.stretches where cut.project == row.project {
                    pieces = pieces.flatMap { piece -> [(start: Date, end: Date)] in
                        guard cut.start < piece.end, cut.end > piece.start else { return [piece] }
                        return [(piece.start, cut.start), (cut.end, piece.end)].filter { $0.end > $0.start }
                    }
                }
                out += pieces.map { piece in
                    var kept = row
                    kept.scope = .stretch(start: piece.start, end: piece.end)
                    return kept
                }
            }
        }
        return out
    }

    /// Detours and short gaps between two stretches of one project take that project. Segments
    /// are visited in time order and the left neighbour is read as already smoothed, so in
    /// `a b a b a` both `b`s are detours and the middle `a` never becomes one. A segment never
    /// takes a project a negative rule suppresses on it.
    private static func smoothed(_ segments: [Segment], policy: Policy) -> [Segment] {
        var result = segments

        func absorb(_ index: Int, into neighbour: Segment, rule: ProjectSpan.Rule) {
            var segment = result[index]
            if let project = segment.decision.project { segment.decision.overridden.insert(project) }
            segment.decision.project = neighbour.decision.project
            segment.decision.name = neighbour.decision.name
            segment.decision.rule = rule
            segment.decision.reason = nil
            segment.secondsByRule = [rule.rawValue: segment.seconds]
            result[index] = segment
        }

        func allowed(_ index: Int, _ project: String) -> Bool {
            !segments[index].decision.suppressed.contains(project)
        }

        /// The first segment past a chain of short gaps, walking from `index` by `step`, with the
        /// gaps walked through. Nil when the chain breaks or the gaps run past `maximumGap`.
        func neighbour(of index: Int, step: Int) -> (index: Int, gaps: [Int])? {
            var edge = step > 0 ? segments[index].end : segments[index].start
            var gaps: [Int] = []
            var gapSeconds = 0.0
            var cursor = index + step
            while cursor >= 0, cursor < segments.count {
                let segment = segments[cursor]
                let touches = step > 0 ? segment.start == edge : segment.end == edge
                guard touches, segment.kind == .screen else { return nil }
                guard segment.isGap else { return (cursor, gaps) }
                gapSeconds += segment.seconds
                guard gapSeconds <= policy.maximumGap else { return nil }
                gaps.append(cursor)
                edge = step > 0 ? segment.end : segment.start
                cursor += step
            }
            return nil
        }

        if policy.absorbsDetours {
            for index in segments.indices where segments[index].isWeakSingleFrame {
                guard let left = neighbour(of: index, step: -1), let right = neighbour(of: index, step: 1)
                else { continue }
                let before = result[left.index], after = segments[right.index]
                guard let project = before.decision.project, after.decision.project == project,
                      result[index].decision.project != project, allowed(index, project)
                else { continue }
                absorb(index, into: before, rule: .detour)
                result[index].isDetour = true
                for gap in left.gaps + right.gaps where result[gap].decision.project == nil && allowed(gap, project) {
                    absorb(gap, into: before, rule: .gapFill)
                }
            }
        }
        for index in result.indices where segments[index].isGap && result[index].decision.project == nil {
            guard result[index].seconds <= policy.maximumGap, index > 0, index + 1 < result.count else { continue }
            let before = result[index - 1], after = result[index + 1]
            guard before.end == result[index].start, after.start == result[index].end,
                  let project = before.decision.project, after.decision.project == project, allowed(index, project)
            else { continue }
            absorb(index, into: before, rule: .gapFill)
        }
        return result
    }

    /// Adjacent segments of one kind and one project (or one reason) joined into spans, each
    /// carrying its group, dominant activity and also-about refs (#51).
    private static func merged(_ segments: [Segment], projectGroups: [String: String]) -> [ProjectSpan] {
        var spans: [ProjectSpan] = []
        var overridden: [Set<String>] = []
        var facets: [Facets] = []
        for segment in segments {
            let detours = segment.isDetour ? 1 : 0
            if var last = spans.last, last.end == segment.start, last.kind == segment.kind,
               last.project == segment.decision.project,
               segment.decision.project != nil || last.unattributed == segment.decision.reason {
                last.end = segment.end
                last.secondsByRule.merge(segment.secondsByRule, uniquingKeysWith: +)
                last.absorbed += detours
                spans[spans.count - 1] = last
                overridden[overridden.count - 1].formUnion(segment.decision.overridden)
                facets[facets.count - 1].add(segment.facets)
            } else {
                spans.append(ProjectSpan(
                    start: segment.start, end: segment.end, kind: segment.kind,
                    project: segment.decision.project, name: segment.decision.name,
                    secondsByRule: segment.decision.project == nil ? [:] : segment.secondsByRule,
                    absorbed: detours,
                    unattributed: segment.decision.project == nil ? (segment.decision.reason ?? .noEvidence) : nil
                ))
                overridden.append(segment.decision.overridden)
                facets.append(segment.facets)
            }
        }
        for index in spans.indices {
            var others = overridden[index]
            if let project = spans[index].project { others.remove(project) }
            spans[index].overridden = others.isEmpty ? nil : others.sorted()
            spans[index].rule = dominantRule(spans[index].secondsByRule)
            let project = spans[index].project
            spans[index].group = project.flatMap { projectGroups[$0] ?? group(ofKey: $0) }
                ?? Facets.dominant(facets[index].group)
            spans[index].activity = Facets.dominant(facets[index].activity)
            var about = facets[index].alsoAbout
            if let project, group(ofKey: project) == nil { about.remove(CatalogRef.project(project).rawValue) }
            spans[index].alsoAbout = about.isEmpty ? nil : about.sorted()
        }
        return spans
    }

    /// The rule behind the most seconds, the stronger one on a tie.
    private static func dominantRule(_ secondsByRule: [String: Double]) -> ProjectSpan.Rule? {
        var best: (rule: ProjectSpan.Rule, seconds: Double)?
        for rule in ProjectSpan.Rule.allCases {
            guard let seconds = secondsByRule[rule.rawValue] else { continue }
            if seconds > (best?.seconds ?? -1) { best = (rule, seconds) }
        }
        return best?.rule
    }

    // MARK: Reading

    /// The project covering most of `[start, end)`, ties broken by key. Nil when unattributed
    /// time covers most of it, or no span touches it. Stats threads and timeline headings both
    /// read a block's project through this, so the two always agree.
    public static func project(
        from start: Date, to end: Date, in spans: [ProjectSpan]
    ) -> (key: String, name: String)? {
        var seconds: [String: Double] = [:]
        var names: [String: String] = [:]
        var unattributed = 0.0
        for span in spans where span.end > start && span.start < end {
            let overlap = min(span.end, end).timeIntervalSince(max(span.start, start))
            guard overlap > 0 else { continue }
            if let key = span.project {
                seconds[key, default: 0] += overlap
                names[key] = min(names[key] ?? span.name ?? key, span.name ?? key)
            } else {
                unattributed += overlap
            }
        }
        guard let best = seconds.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }),
              best.value > unattributed
        else { return nil }
        return (best.key, names[best.key] ?? best.key)
    }

    /// Seconds by kind, by rule and by reason. Counts only.
    public static func coverage(_ spans: [ProjectSpan]) -> SpanCoverage {
        var coverage = SpanCoverage()
        for span in spans {
            coverage.spans += 1
            coverage.absorbed += span.absorbed
            let attributed = span.project != nil
            switch span.kind {
            case .screen:
                coverage.screenSeconds += span.seconds
                if attributed {
                    coverage.screenAttributedSeconds += span.seconds
                } else {
                    coverage.screenUnattributed[(span.unattributed ?? .noEvidence).rawValue, default: 0] += span.seconds
                }
            case .meeting:
                coverage.meetingSeconds += span.seconds
                if attributed {
                    coverage.meetingAttributedSeconds += span.seconds
                } else {
                    coverage.meetingUnattributed[(span.unattributed ?? .noEvidence).rawValue, default: 0] += span.seconds
                }
            }
            if attributed { coverage.byRule.merge(span.secondsByRule, uniquingKeysWith: +) }
        }
        return coverage
    }
}
