import Foundation

// The catalog model of #50: groups, project lifecycle fields, entities, catalog rules and the
// change log's vocabulary. Types only; the behaviour lives in `CatalogEditor` (every write and its
// undo), `ProjectLifecycle` (heat and status), `CatalogRuleMatcher` (rules as hints) and
// `ActivityVocabulary`.
//
// Every field added to `taxonomy.json` here is optional, so a schema v3 file decodes unchanged.
// Dates inside `taxonomy.json` are strings: a local day as `YYYY-MM-DD`, an instant as ISO 8601.

// MARK: - Who made a change

/// Who created a project, a rule or an entity, and who wrote a change-log line: `learner`,
/// `curator`, `user`, `migration`, or `agent:<name>` for an MCP client. Stored as that string.
public struct CatalogActor: RawRepresentable, Codable, Sendable, Hashable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let learner = CatalogActor(rawValue: "learner")
    public static let curator = CatalogActor(rawValue: "curator")
    public static let user = CatalogActor(rawValue: "user")
    public static let migration = CatalogActor(rawValue: "migration")

    /// An outside agent, by the name its MCP client gave, cleaned (`cleanAgentName`). Blank names
    /// become `agent:unknown`.
    public static func agent(_ name: String) -> CatalogActor {
        CatalogActor(rawValue: "agent:" + (cleanAgentName(name) ?? "unknown"))
    }

    /// The longest agent name kept: it is shown in Settings, What changed.
    public static let agentNameLimit = 64

    /// A client's name as the change log may show it: control, format (bidi overrides,
    /// zero-width marks) and line-separator characters become spaces, runs of white space become
    /// one, the ends are trimmed and the rest is capped at `agentNameLimit` characters. Nil when
    /// nothing is left.
    public static func cleanAgentName(_ name: String) -> String? {
        let unsafe: Set<Unicode.GeneralCategory> = [.control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned]
        var cleaned = ""
        var lastWasSpace = true
        for scalar in name.unicodeScalars {
            if unsafe.contains(scalar.properties.generalCategory) || scalar.properties.isWhitespace {
                if !lastWasSpace { cleaned.unicodeScalars.append(" ") }
                lastWasSpace = true
            } else {
                cleaned.unicodeScalars.append(scalar)
                lastWasSpace = false
            }
        }
        let trimmed = String(cleaned.trimmingCharacters(in: .whitespaces).prefix(agentNameLimit))
            .trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The agent's name when this is `agent:<name>`.
    public var agentName: String? {
        rawValue.hasPrefix("agent:") ? String(rawValue.dropFirst("agent:".count)) : nil
    }

    public var description: String { rawValue }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

// MARK: - Groups

/// Who the work is for: the first of the two levels (groups, then projects). Minutes that reach a
/// group and no project are `<Group> · general`.
public struct ProjectGroup: Codable, Sendable, Equatable {
    /// Stable identifier: a preset's key, or the folded name of a group the curator added.
    public var key: String
    /// The name to print. Work is renamed to the employer once known.
    public var name: String
    /// Whether the screenshot model is offered this group. Presets that start off are turned on by
    /// evidence: the first project placed in one.
    public var enabled: Bool
    /// True for the eight presets, nil for a group somebody added.
    public var preset: Bool?
    /// Nil on presets.
    public var createdBy: CatalogActor?

    public init(key: String, name: String, enabled: Bool, preset: Bool? = nil, createdBy: CatalogActor? = nil) {
        self.key = key
        self.name = name
        self.enabled = enabled
        self.preset = preset
        self.createdBy = createdBy
    }

    public static let workKey = "work"
    public static let sideKey = "side"
    public static let studiesKey = "studies"
    public static let personalKey = "personal"
    public static let researchKey = "research"
    public static let careerKey = "career"
    public static let communityKey = "community"
    public static let openSourceKey = "open_source"

    /// The presets, in display order: four on, four off until evidence turns them on.
    public static let presets: [ProjectGroup] = [
        ProjectGroup(key: workKey, name: "Work", enabled: true, preset: true),
        ProjectGroup(key: sideKey, name: "Side projects", enabled: true, preset: true),
        ProjectGroup(key: studiesKey, name: "Studies", enabled: true, preset: true),
        ProjectGroup(key: personalKey, name: "Personal", enabled: true, preset: true),
        ProjectGroup(key: researchKey, name: "Research", enabled: false, preset: true),
        ProjectGroup(key: careerKey, name: "Career", enabled: false, preset: true),
        ProjectGroup(key: communityKey, name: "Community & mentoring", enabled: false, preset: true),
        ProjectGroup(key: openSourceKey, name: "Open source", enabled: false, preset: true),
    ]
}

// MARK: - Project lifecycle

/// Where a project is in its life. Recomputed in housekeeping by `ProjectLifecycle`, never set by
/// hand: `archive` and `revive` write `archivedOn` / `revivedOn`, which the recompute reads.
public enum ProjectStatus: String, Codable, Sendable, Equatable, CaseIterable {
    /// Heat at or above the threshold and quiet for fewer than the active days; in the model's list.
    case active
    /// Quiet for fewer than the cooling days.
    case cooling
    /// Quiet for fewer than the dormant days: out of the model's list, but hints still find it.
    case dormant
    /// Quiet for longer, or its end date has passed, or archived by hand.
    case archived

    /// Active and cooling projects are the ones the screenshot model is offered.
    public var isListed: Bool { self == .active || self == .cooling }
}

// MARK: - References

/// What a rule or an also-about link points at, stored as `project:<key>`, `entity:<key>` or
/// `group:<key>`. A project key may itself contain a colon (`company:acme.com`); only the first
/// colon separates the kind.
public struct CatalogRef: RawRepresentable, Codable, Sendable, Hashable, CustomStringConvertible {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case project
        case entity
        case group
    }

    public let kind: Kind
    public let key: String

    public init(_ kind: Kind, _ key: String) {
        self.kind = kind
        self.key = key
    }

    public static func project(_ key: String) -> CatalogRef { CatalogRef(.project, key) }
    public static func entity(_ key: String) -> CatalogRef { CatalogRef(.entity, key) }
    public static func group(_ key: String) -> CatalogRef { CatalogRef(.group, key) }

    public init?(rawValue: String) {
        guard let colon = rawValue.firstIndex(of: ":"),
              let kind = Kind(rawValue: String(rawValue[..<colon])) else { return nil }
        let key = String(rawValue[rawValue.index(after: colon)...])
        guard !key.isEmpty else { return nil }
        self.init(kind, key)
    }

    public var rawValue: String { kind.rawValue + ":" + key }
    public var description: String { rawValue }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let value = CatalogRef(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a catalog reference: \(raw)"))
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

// MARK: - Entities

public enum EntityKind: String, Codable, Sendable, Equatable, CaseIterable {
    case organisation
    case person
}

public enum EntityStatus: String, Codable, Sendable, Equatable, CaseIterable {
    case active
    case dormant
}

/// An organisation or a person. Never a project: time goes to a project or a group, and an entity
/// rides along as "also about". Stays on this Mac and is never logged above `debug`. Never holds
/// message contents, personal details beyond on-screen work, or any score or rating.
public struct CatalogEntity: Codable, Sendable, Equatable {
    /// `org:<folded name>` or `person:<folded name>`; see `CatalogEntity.key(kind:name:)`.
    public var key: String
    public var kind: EntityKind
    public var name: String
    /// Other spellings seen. Never shown in a report.
    public var spellings: [String]?
    /// Organisation: its email domains.
    public var domains: [String]?
    /// Organisation: its website.
    public var website: String?
    /// Person: email addresses seen.
    public var emails: [String]?
    /// Person: handles seen (Slack, GitHub, …).
    public var handles: [String]?
    /// Person: the key of the organisation they are with.
    public var organisation: String?
    /// Person: a role, when one was visible.
    public var role: String?
    /// "Who this is to you": one learned line, editable.
    public var whoToYou: String?
    /// Who wrote `whoToYou` last. A line the user wrote is never replaced by the curator or an agent.
    public var whoToYouBy: CatalogActor?
    /// The person's own notes. Only the user writes them; nothing else ever overwrites them.
    public var notes: String?
    /// Notes marked private never leave the app, not even over MCP.
    public var notesPrivate: Bool?
    /// Local days, `YYYY-MM-DD`.
    public var firstSeen: String?
    public var lastSeen: String?
    /// Computed from `lastSeen`, like a project's status.
    public var status: EntityStatus?
    public var createdBy: CatalogActor?
    /// Organisation: the group whose general time a screenshot or meeting about it counts as
    /// (#52); nil, or a group the catalog no longer has, is the Work group. An organisation made
    /// from a project keeps the project's group.
    public var group: String?

    public init(
        key: String, kind: EntityKind, name: String, spellings: [String]? = nil, domains: [String]? = nil,
        website: String? = nil, emails: [String]? = nil, handles: [String]? = nil, organisation: String? = nil,
        role: String? = nil, whoToYou: String? = nil, whoToYouBy: CatalogActor? = nil, notes: String? = nil,
        notesPrivate: Bool? = nil, firstSeen: String? = nil, lastSeen: String? = nil, status: EntityStatus? = nil,
        createdBy: CatalogActor? = nil, group: String? = nil
    ) {
        self.key = key
        self.kind = kind
        self.name = name
        self.spellings = spellings
        self.domains = domains
        self.website = website
        self.emails = emails
        self.handles = handles
        self.organisation = organisation
        self.role = role
        self.whoToYou = whoToYou
        self.whoToYouBy = whoToYouBy
        self.notes = notes
        self.notesPrivate = notesPrivate
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
        self.status = status
        self.createdBy = createdBy
        self.group = group
    }

    /// `org:` or `person:` followed by the folded name.
    public static func key(kind: EntityKind, name: String) -> String {
        (kind == .organisation ? "org:" : "person:") + ProjectEntry.fold(name)
    }

    /// Every spelling this entity answers to, the name first.
    public var allSpellings: [String] { [name] + (spellings ?? []) }

    /// Does `candidate` name this entity? Folded like a project name.
    public func matches(_ candidate: String) -> Bool {
        let folded = ProjectEntry.fold(candidate)
        guard !folded.isEmpty else { return false }
        return allSpellings.contains { ProjectEntry.fold($0) == folded }
    }
}

/// The fields an `entity_update` may change. Nil leaves a field alone; an empty string or empty
/// list clears it. `notes` and `notesPrivate` are honoured only when the actor is the user.
public struct CatalogEntityPatch: Codable, Sendable, Equatable {
    public var name: String?
    public var spellings: [String]?
    public var domains: [String]?
    public var website: String?
    public var emails: [String]?
    public var handles: [String]?
    public var organisation: String?
    public var role: String?
    public var whoToYou: String?
    public var notes: String?
    public var notesPrivate: Bool?

    public init(
        name: String? = nil, spellings: [String]? = nil, domains: [String]? = nil, website: String? = nil,
        emails: [String]? = nil, handles: [String]? = nil, organisation: String? = nil, role: String? = nil,
        whoToYou: String? = nil, notes: String? = nil, notesPrivate: Bool? = nil
    ) {
        self.name = name
        self.spellings = spellings
        self.domains = domains
        self.website = website
        self.emails = emails
        self.handles = handles
        self.organisation = organisation
        self.role = role
        self.whoToYou = whoToYou
        self.notes = notes
        self.notesPrivate = notesPrivate
    }
}

/// The project fields an `update` may change (one-line description, recurring, end date, the
/// other names it goes by, its kind and its rules). Nil leaves a field alone; an empty `about` or `endsOn` clears it.
public struct ProjectPatch: Codable, Sendable, Equatable {
    public var about: String?
    public var recurring: Bool?
    public var endsOn: String?
    /// #52: aliases to add. Applied to the catalog as it is when the edit runs, so an alias another
    /// writer added in between is kept. One the project already goes by is skipped; one that is
    /// another project's spelling refuses the edit.
    public var addAliases: [String]?
    /// #52: aliases to take away, matched folded. One the project does not have is skipped.
    public var removeAliases: [String]?
    /// #52: what sort of project it is (`projects kind`). Only one project may be the house.
    public var kind: ProjectKind?
    /// #52: true takes the kind off (`projects kind <key> none`); wins over `kind`.
    public var clearKind: Bool?
    /// #52: a domain, repo or URL-prefix rule to add (`projects rule add`). One another project
    /// holds refuses the edit; one this project holds already changes nothing.
    public var addRule: Rule?
    /// #52: a rule to take off (`projects rule remove`). One this project does not hold refuses.
    public var removeRule: Rule?

    /// One project rule: its sort and its value as written.
    public struct Rule: Codable, Sendable, Equatable {
        public var kind: ProjectRuleKind
        public var value: String

        public init(_ kind: ProjectRuleKind, _ value: String) {
            self.kind = kind
            self.value = value
        }
    }

    public init(
        about: String? = nil, recurring: Bool? = nil, endsOn: String? = nil,
        addAliases: [String]? = nil, removeAliases: [String]? = nil,
        kind: ProjectKind? = nil, clearKind: Bool? = nil, addRule: Rule? = nil, removeRule: Rule? = nil
    ) {
        self.about = about
        self.recurring = recurring
        self.endsOn = endsOn
        self.addAliases = addAliases
        self.removeAliases = removeAliases
        self.kind = kind
        self.clearKind = clearKind
        self.addRule = addRule
        self.removeRule = removeRule
    }
}

// MARK: - Catalog rules

/// What a catalog rule matches on. `stretch` is internal: undoing an `assign` stores a negative
/// stretch rule (`<from ISO>/<to ISO>`) so the same time is never assigned there again.
public enum CatalogRuleKind: String, Codable, Sendable, Equatable, CaseIterable {
    /// A folded substring of the window title.
    case title
    /// A folded substring of the title, URL, document name or on-screen text.
    case keyword
    /// An app key or a bundle identifier, exactly.
    case app
    /// A URL prefix, `host/path`, matched up to a boundary.
    case url
    /// A host, or any host under it.
    case domain
    /// `owner/repo`.
    case repo
    /// `<from>/<to>`, two ISO 8601 instants: only negative, written by undoing an `assign`.
    case stretch
}

/// A rule is evidence, never a verdict: it becomes a hint the screenshot model may overrule (#51).
/// It points at a project (any status, archived included) or an entity. A negative rule means
/// "never <target> for <match>"; for a project target it also stops the curator creating that
/// project again (undoing a `create` writes one with kind `keyword` and the project's name).
public struct CatalogRule: Codable, Sendable, Equatable {
    /// Deterministic: `CatalogRule.id(kind:match:target:negative:)`.
    public var id: String
    public var kind: CatalogRuleKind
    /// Normalized for its kind; see `CatalogRuleMatcher.normalized(_:kind:)`.
    public var match: String
    public var target: CatalogRef
    public var negative: Bool?
    public var createdBy: CatalogActor
    /// ISO 8601 instant.
    public var createdAt: String
    /// How often the screenshot model agreed with and overruled this rule (#51).
    public var agreed: Int?
    public var disagreed: Int?

    public init(
        kind: CatalogRuleKind, match: String, target: CatalogRef, negative: Bool = false,
        createdBy: CatalogActor, createdAt: String, agreed: Int? = nil, disagreed: Int? = nil
    ) {
        self.id = CatalogRule.id(kind: kind, match: match, target: target, negative: negative)
        self.kind = kind
        self.match = match
        self.target = target
        self.negative = negative ? true : nil
        self.createdBy = createdBy
        self.createdAt = createdAt
        self.agreed = agreed
        self.disagreed = disagreed
    }

    public var isNegative: Bool { negative ?? false }

    /// `not:` for a negative rule, then `<kind>:<match>-><target>`.
    public static func id(kind: CatalogRuleKind, match: String, target: CatalogRef, negative: Bool) -> String {
        (negative ? "not:" : "") + kind.rawValue + ":" + match + "->" + target.rawValue
    }
}

/// "Never merge A and B", written when a merge is undone. Order-free: `a < b`.
public struct NeverMergePair: Codable, Sendable, Equatable {
    public var a: String
    public var b: String
    public var createdBy: CatalogActor
    /// ISO 8601 instant.
    public var createdAt: String

    public init(_ first: String, _ second: String, createdBy: CatalogActor, createdAt: String) {
        self.a = min(first, second)
        self.b = max(first, second)
        self.createdBy = createdBy
        self.createdAt = createdAt
    }

    public func covers(_ first: String, _ second: String) -> Bool {
        (a == first && b == second) || (a == second && b == first)
    }
}

// MARK: - Change log

/// One kind of catalog write, as the change log names it.
public enum CatalogAction: String, Codable, Sendable, Equatable, CaseIterable {
    case create
    case rename
    case merge
    case setGroup = "set_group"
    case revive
    case archive
    case addRule = "add_rule"
    case dropRule = "drop_rule"
    case assign
    case entityUpdate = "entity_update"
    /// A project's one-line description, recurring flag, end date or aliases.
    case update
    /// #52: a project taken out of the catalog (`forgetProject`).
    case forget
    /// A project taken out of the catalog (#52): the migration's company and app-named entries.
    case remove
    /// The line written by undoing another; `undoes` names it.
    case undo
}

/// Every write to the catalog, by anyone, is one of these, applied by `CatalogEditor.apply`.
public enum CatalogOperation: Sendable, Equatable {
    /// `create`. Refused when the key or a spelling is taken, or a negative rule names it; as
    /// `.user`, that rule is lifted in the same change instead (#52).
    case createProject(ProjectEntry)
    /// `create`. Refused when the key is taken.
    case createGroup(ProjectGroup)
    /// `create`. Refused when the key is taken or the name is on the do-not-learn list.
    case createEntity(CatalogEntity)
    /// `rename`: a project (old name kept as an alias), a group or an entity.
    case rename(CatalogRef, to: String)
    /// `merge`: `source` folds into `into` (spellings, rules, domains, assignments). Refused for a
    /// never-merge pair.
    case merge(source: String, into: String)
    /// `rename`: gives a project a new key, and a new name when `name` is set. The old key stays an
    /// alias, so whatever stored it (a screenshot's answer, a shipped output) still finds the
    /// project; the catalog rules and never-merge pairs that named it, the stretches filed under
    /// it, its rule votes and the curator's grouping list move to the new key in the same write.
    /// Refused when the new key is not a usable key, or another project has it or answers to it.
    case rekey(project: String, key: String, name: String?)
    /// `set_group`: nil takes the project out of every group. Turns an off preset on.
    case setGroup(project: String, group: String?)
    /// `revive`: writes `revivedOn` (today) and clears `archivedOn`.
    case revive(project: String)
    /// `archive`: writes `archivedOn` (today).
    case archive(project: String)
    /// `add_rule`. Refused when the same id exists, or a positive rule's target does not.
    case addRule(CatalogRule)
    /// `drop_rule`.
    case dropRule(id: String)
    /// `assign`: files `[from, to)` under `project`; a row in `project_assignments` whose
    /// `created_by` is the actor.
    /// `ProjectAssignment.noProject` files it under none (UX 25).
    case assign(from: Date, to: Date, project: String)
    /// `entity_update`.
    case updateEntity(key: String, CatalogEntityPatch)
    /// `entity_update`: removes the entity and puts its spellings on the do-not-learn list.
    case forgetEntity(key: String)
    /// `update`.
    case updateProject(key: String, ProjectPatch)
    /// `forget` (#52): takes a project out, with the positive rules that point at it. A correction,
    /// not a block list: it can be learned again, except a `company:<domain>` entry, whose domain
    /// joins `ignored_domains` so its meetings stop counting. Refused while stretches are filed
    /// under it by hand; merging keeps those.
    case forgetProject(key: String)
    /// `remove` (#52): takes the project out of the catalog. Refused while time is filed under it
    /// (merge it instead) or a positive rule still points at it.
    case removeProject(key: String)
    /// Several operations as one line (#52), applied in order to one working copy: all of them or
    /// none. `action` and `summary` are the line's. None of them may file or move time (`assign`,
    /// `merge`), and undoing the line teaches nothing.
    indirect case batch([CatalogOperation], action: CatalogAction, summary: String)
}

/// One line of the change log.
public struct CatalogChange: Sendable, Equatable, Codable {
    /// 0 on a dry run.
    public var id: Int64
    public var at: Date
    public var actor: CatalogActor
    public var action: CatalogAction
    /// What changed, in plain English ("Merged “Daytrace launch video” into Daytrace"). Stored, so
    /// it stays readable after the names change; the app may render its own wording instead.
    public var summary: String
    /// The catalog items (and assignment rows) this change touched, as they were before and after.
    /// Opaque JSON owned by `CatalogEditor`.
    public var before: String
    public var after: String
    public var undoneAt: Date?
    /// On an `undo` line: the id of the line it undid.
    public var undoes: Int64?

    public init(
        id: Int64, at: Date, actor: CatalogActor, action: CatalogAction, summary: String,
        before: String, after: String, undoneAt: Date? = nil, undoes: Int64? = nil
    ) {
        self.id = id
        self.at = at
        self.actor = actor
        self.action = action
        self.summary = summary
        self.before = before
        self.after = after
        self.undoneAt = undoneAt
        self.undoes = undoes
    }

    /// An `undo` line can itself not be undone; anything already undone can not be undone twice.
    public var canUndo: Bool { action != .undo && undoneAt == nil && id != 0 }
}

/// Why `CatalogEditor` refused. `description` is CLI and MCP wording.
public enum CatalogEditorError: Error, Equatable, CustomStringConvertible {
    case unknownProject(String)
    case unknownGroup(String)
    case unknownEntity(String)
    case unknownRule(String)
    case unknownChange(Int64)
    case keyTaken(String)
    case spellingTaken(String, owner: String)
    case emptyName
    case cannotMergeIntoItself(String)
    case mergeWouldDropHouse(String)
    case neverMerge(String, String)
    case negativeRuleBlocks(String)
    case forgottenEntity(String)
    case invalidRule(String)
    case ruleTaken(String)
    case emptyRange
    case alreadyUndone(Int64)
    case cannotUndoUndo(Int64)
    /// Something touched by that line has changed since, so undoing it would lose the later change.
    case changedSince(Int64)
    case invalidTaxonomy([String])
    /// #52: `forgetProject` while stretches are filed under the project by hand (key, how many).
    case stretchesFiled(String, Int)
    /// Time is filed under the project, so it is not removed (#52).
    case projectHasTime(String)
    /// A batch line may not file or move time (#52).
    case batchMovesTime
    /// A project key that is empty, not folded, or holds `:`, `/` or `|`: the reason why.
    case invalidKey(String, String)

    public var description: String {
        switch self {
        case let .unknownProject(key): "There is no project \"\(key)\"."
        case let .unknownGroup(key): "There is no group \"\(key)\"."
        case let .unknownEntity(key): "There is no organisation or person \"\(key)\"."
        case let .unknownRule(id): "There is no rule \"\(id)\"."
        case let .unknownChange(id): "There is no change \(id) in the log."
        case let .keyTaken(key): "\"\(key)\" already exists."
        case let .spellingTaken(spelling, owner): "\"\(spelling)\" already names \"\(owner)\"."
        case .emptyName: "A name cannot be empty."
        case let .cannotMergeIntoItself(key): "\"\(key)\" cannot be merged into itself."
        case let .mergeWouldDropHouse(key): "\"\(key)\" is your workplace; merge the other project into it instead."
        case let .neverMerge(a, b): "\"\(a)\" and \"\(b)\" were kept apart before; they are never merged."
        case let .negativeRuleBlocks(key): "A rule says never \"\(key)\" for this."
        case let .forgottenEntity(name): "\"\(name)\" was forgotten and is not learned again."
        case let .invalidRule(why): "That rule cannot be used: \(why)."
        case let .ruleTaken(id): "That rule already exists (\(id))."
        case .emptyRange: "The stretch is empty."
        case let .alreadyUndone(id): "Change \(id) was already undone."
        case let .cannotUndoUndo(id): "Change \(id) is itself an undo."
        case let .changedSince(id): "Something change \(id) touched has changed since, so it is not undone."
        case let .invalidTaxonomy(problems): "The catalog would not be valid: " + problems.joined(separator: "; ")
        case let .stretchesFiled(key, count):
            "\(count) stretch\(count == 1 ? " is" : "es are") filed under \"\(key)\" by hand; merge it into another project to keep them."
        case let .projectHasTime(key): "Time is filed under \"\(key)\"; merge it into another project instead."
        case .batchMovesTime: "Several changes as one line cannot file or move time."
        case let .invalidKey(key, why): "\"\(key)\" cannot be a project's key: \(why)."
        }
    }
}

// MARK: - Heat inputs

/// One local day of evidence for one project: screenshots the describer filed under it, and agent
/// sessions in its repo (a Codex consult counts under its parent).
public struct ProjectDayActivity: Sendable, Equatable, Codable {
    public var day: String
    public var frames: Int
    public var agentSessions: Int

    public init(day: String, frames: Int, agentSessions: Int) {
        self.day = day
        self.frames = frames
        self.agentSessions = agentSessions
    }
}

/// The thresholds `ProjectLifecycle` uses, from `ConfigKeys` (PROJECT_* keys).
public struct LifecycleSettings: Sendable, Equatable {
    /// Heat halves every this many days.
    public var halfLifeDays: Double
    /// Heat at or above this, and quiet for fewer than `activeQuietDays`, is active.
    public var activeHeat: Double
    public var activeQuietDays: Int
    /// Quiet for fewer than this is cooling.
    public var coolingQuietDays: Int
    /// Quiet for fewer than this is dormant; this many or more is archived.
    public var dormantQuietDays: Int
    /// A recurring project's rhythm holds while its current gap is at most this times its usual interval.
    public var recurringGapFactor: Double

    public init(
        halfLifeDays: Double = 14, activeHeat: Double = 0.6, activeQuietDays: Int = 14,
        coolingQuietDays: Int = 21, dormantQuietDays: Int = 60, recurringGapFactor: Double = 1.5
    ) {
        self.halfLifeDays = halfLifeDays
        self.activeHeat = activeHeat
        self.activeQuietDays = activeQuietDays
        self.coolingQuietDays = coolingQuietDays
        self.dormantQuietDays = dormantQuietDays
        self.recurringGapFactor = recurringGapFactor
    }

    public static let `default` = LifecycleSettings()
}

// MARK: - Schema version

public extension Taxonomy {
    /// The catalog schema this build writes. A file with no `schema_version` is v3 (or older) and
    /// reads unchanged; `TaxonomyStore.save` stamps 4 and fills in the preset groups.
    static let currentSchemaVersion = 4

    /// Groups, with `nil` and `[]` meaning the presets have not been written yet.
    var groupList: [ProjectGroup] { (groups?.isEmpty ?? true) ? ProjectGroup.presets : groups! }
    var entityList: [CatalogEntity] { entities ?? [] }
    var catalogRuleList: [CatalogRule] { catalogRules ?? [] }
    var neverMergeList: [NeverMergePair] { neverMerge ?? [] }
    /// #52: the organisations, whose domains put a meeting on the Work group's general time.
    var organisationList: [CatalogEntity] { entityList.filter { $0.kind == .organisation } }

    func group(key: String) -> ProjectGroup? { groupList.first { $0.key == key } }
    func entity(key: String) -> CatalogEntity? { entityList.first { $0.key == key } }
}
