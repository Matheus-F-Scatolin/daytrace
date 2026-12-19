import Foundation

/// The tools the curator may call (#51). Every write goes through `CatalogEditor` as `curator`.
public enum CuratorTool: String, Codable, Sendable, CaseIterable {
    case searchProjects = "search_projects"
    case revive
    case archive
    case createProject = "create_project"
    case merge
    case rename
    case setGroup = "set_group"
    case createGroup = "create_group"
    case addRule = "add_rule"
    case dropRule = "drop_rule"
    case assign
    case updateEntity = "update_entity"
    /// #52, agents only: a project becomes an organisation.
    case makeOrganisation = "make_organisation"
    /// #52, agents only: a project leaves the list as an app or an activity.
    case notAProject = "not_a_project"

    /// Whether a call changes the catalog (and counts toward the run's write cap).
    public var writes: Bool { self != .searchProjects }

    /// Tools only an agent over MCP gets. Each takes a project out of the list, which the curator,
    /// seeing no screenshot and no hand-made mark, is not trusted to judge; its schema leaves them
    /// out and `CuratorTools` refuses them as `curator`.
    public var agentOnly: Bool { self == .makeOrganisation || self == .notAProject }

    /// The tools the curator's answer schema offers.
    public static var curatorCases: [CuratorTool] { allCases.filter { !$0.agentOnly } }
}

/// A tool call's arguments: one flat object, every field optional, so the same schema works for
/// Claude's `--json-schema` and OpenAI's strict structured outputs alike.
public struct CuratorArgs: Codable, Sendable, Equatable {
    public var query: String?
    public var project: String?
    public var into: String?
    public var name: String?
    public var group: String?
    public var projects: [String]?
    public var aliases: [String]?
    public var repo: String?
    public var domain: String?
    public var entity: String?
    public var ruleKind: String?
    public var match: String?
    public var target: String?
    public var negative: Bool?
    public var ruleId: String?
    public var stretch: String?
    public var from: String?
    public var to: String?
    public var whoToYou: String?
    public var spellings: [String]?
    public var domains: [String]?
    public var website: String?
    public var handles: [String]?
    public var reason: String?
    /// `rename`, agents only (#52): the project's new key. Not in the curator's schema.
    public var key: String?
    /// `not_a_project` (#52): `app` or `activity`. Not in the curator's schema.
    public var isA: String?

    enum CodingKeys: String, CodingKey {
        case query, project, into, name, group, projects, aliases, repo, domain, entity
        case ruleKind = "rule_kind"
        case match, target, negative
        case ruleId = "rule_id"
        case stretch, from, to
        case whoToYou = "who_to_you"
        case spellings, domains, website, handles, reason, key
        case isA = "is"
    }

    public init(
        query: String? = nil, project: String? = nil, into: String? = nil, name: String? = nil, group: String? = nil,
        projects: [String]? = nil, aliases: [String]? = nil, repo: String? = nil, domain: String? = nil,
        entity: String? = nil, ruleKind: String? = nil, match: String? = nil, target: String? = nil,
        negative: Bool? = nil, ruleId: String? = nil, stretch: String? = nil, from: String? = nil, to: String? = nil,
        whoToYou: String? = nil, spellings: [String]? = nil, domains: [String]? = nil, website: String? = nil,
        handles: [String]? = nil, reason: String? = nil, key: String? = nil, isA: String? = nil
    ) {
        self.query = query
        self.project = project
        self.into = into
        self.name = name
        self.group = group
        self.projects = projects
        self.aliases = aliases
        self.repo = repo
        self.domain = domain
        self.entity = entity
        self.ruleKind = ruleKind
        self.match = match
        self.target = target
        self.negative = negative
        self.ruleId = ruleId
        self.stretch = stretch
        self.from = from
        self.to = to
        self.whoToYou = whoToYou
        self.spellings = spellings
        self.domains = domains
        self.website = website
        self.handles = handles
        self.reason = reason
        self.key = key
        self.isA = isA
    }

    /// The property names and JSON types, for the schema.
    static let schemaFields: [(String, JSONValue)] = [
        ("query", ["type": "string"]), ("project", ["type": "string"]), ("into", ["type": "string"]),
        ("name", ["type": "string"]), ("group", ["type": "string"]),
        ("projects", ["type": "array", "items": ["type": "string"]]),
        ("aliases", ["type": "array", "items": ["type": "string"]]),
        ("repo", ["type": "string"]), ("domain", ["type": "string"]), ("entity", ["type": "string"]),
        ("rule_kind", ["type": "string"]), ("match", ["type": "string"]), ("target", ["type": "string"]),
        ("negative", ["type": "boolean"]), ("rule_id", ["type": "string"]), ("stretch", ["type": "string"]),
        ("from", ["type": "string"]), ("to", ["type": "string"]), ("who_to_you", ["type": "string"]),
        ("spellings", ["type": "array", "items": ["type": "string"]]),
        ("domains", ["type": "array", "items": ["type": "string"]]),
        ("website", ["type": "string"]), ("handles", ["type": "array", "items": ["type": "string"]]),
        ("reason", ["type": "string"]),
    ]
}

public struct CuratorCall: Codable, Sendable, Equatable {
    public var tool: CuratorTool
    public var args: CuratorArgs

    public init(_ tool: CuratorTool, _ args: CuratorArgs = CuratorArgs()) {
        self.tool = tool
        self.args = args
    }
}

/// One round's answer: the calls to run, and whether the curator is finished.
public struct CuratorReply: Sendable, Equatable {
    public var calls: [CuratorCall]
    public var done: Bool
    /// Calls whose tool name was not one of `CuratorTool`; answered with an error.
    public var unknownTools: Int

    public init(calls: [CuratorCall], done: Bool, unknownTools: Int = 0) {
        self.calls = calls
        self.done = done
        self.unknownTools = unknownTools
    }

    /// Tolerant: nulls are absent, a call with an unknown tool is counted and skipped, a missing
    /// `done` is false. Text around the JSON (a fence, a sentence) is cut away first.
    public static func decode(_ text: String) throws -> CuratorReply {
        let trimmed = Self.jsonObject(in: text)
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: Data(trimmed.utf8)),
              let object = value.objectValue
        else { throw LLMError.decode("the curator's answer is not a JSON object") }
        var calls: [CuratorCall] = []
        var unknown = 0
        for item in object["calls"]?.arrayValue ?? [] {
            guard let tool = item["tool"]?.stringValue.flatMap(CuratorTool.init(rawValue:)), !tool.agentOnly else {
                unknown += 1
                continue
            }
            var args = CuratorArgs()
            if let raw = item["args"], raw.objectValue != nil,
               let data = try? JSONEncoder().encode(raw),
               let decoded = try? JSONDecoder().decode(CuratorArgs.self, from: data) {
                args = decoded
            }
            calls.append(CuratorCall(tool, args))
        }
        return CuratorReply(calls: calls, done: object["done"]?.boolValue ?? false, unknownTools: unknown)
    }

    private static func jsonObject(in text: String) -> String {
        guard let first = text.firstIndex(of: "{"), let last = text.lastIndex(of: "}"), first < last else { return text }
        return String(text[first...last])
    }
}

/// The fixed half of the curator's prompt: the instruction and the answer schema. Neither names
/// anything personal, so both may sit in argv.
public enum CuratorPrompt {
    public static let systemInstruction = """
        You are Daytrace's curator. Daytrace is a private tool that helps one person see where \
        their own working time goes, sorted as group, project and activity. You keep their \
        project list right without ever asking them anything: there is no inbox and no review \
        screen, so every change you make is final until they undo it.

        Each round you get a work list built from short text the screenshot describer wrote: \
        stretches it could not file under a project, free-text hints it left, names that look \
        like duplicates, rules the describer often disagreed with, people or organisations \
        with no line saying who they are to the person, and, once, projects that were placed \
        in a group by their old kind and wait for a check. You never see screenshots, window \
        titles or web addresses.

        Answer with JSON only: {"calls":[{"tool":"…","args":{…}}],"done":false}. The tools run in \
        order and their results come back to you in the next round. Set done to true when there \
        is nothing more worth doing; an empty calls list with done true is a fine answer.

        Tools:
        - search_projects {query}: projects (archived ones included) and people or \
        organisations by name, alias, repo, domain or text. Search before creating anything.
        - revive {project}, archive {project}.
        - create_project {name, group?, aliases?, repo?, domain?, entity?, rule_id?}: refused \
        below the bar. The bar is an anchor that ties to this project (a repo or a domain the \
        person had on screen lately, a known organisation the project is named after, or a \
        listed rule whose match is the project's name), or else about 2 hours in total over 3 \
        or more different days of evidence. The name must stand on its own: a real project, \
        company or deal name, never \
        an app, a file, a page, a generic word or a sentence.
        - merge {project, into}: folds a duplicate into the project that stays. Some pairs \
        were kept apart by the person and are never merged.
        - rename {project | group | entity, name}.
        - set_group {project, group}: group key, or "none" to take it out of its group. A \
        group not in use yet may be used when the project clearly belongs there; that puts \
        it in use.
        - create_group {name, projects}: only with 3 or more existing projects that share a \
        clear theme; they move into it.
        - add_rule {rule_kind, match, target, negative?}: rule_kind is title, keyword, app, \
        url, domain or repo; target is project:<key>, group:<key> or entity:<key>.
        - drop_rule {rule_id}: rule_id is the R number from the work list.
        - assign {stretch | from and to, project}: files a stretch from the work list under a \
        project. Only stretches from the days in the work list, and never over time the person \
        filed themselves.
        - update_entity {entity, who_to_you?, spellings?, domains?, website?, handles?}: \
        who_to_you is one short line saying who this is to the person, in the second person \
        ("a company you're evaluating", "your manager"). Never write their notes.

        Prefer fewer, surer changes over many guesses. Reuse an archived project rather than \
        creating a new one. Leave a stretch alone when nothing fits. Every call may carry a \
        short reason. Write names as the person would, and never use an em dash.
        """

    /// The answer schema: the tool names as an enum, every argument optional.
    public static let schema: JSONValue = {
        var properties: [String: JSONValue] = [:]
        for (name, type) in CuratorArgs.schemaFields { properties[name] = type }
        let call: JSONValue = [
            "type": "object",
            "properties": [
                "tool": ["type": "string", "enum": .array(CuratorTool.curatorCases.map { .string($0.rawValue) })],
                "args": ["type": "object", "properties": .object(properties)],
            ],
            "required": ["tool", "args"],
        ]
        return [
            "type": "object",
            "properties": [
                "calls": ["type": "array", "items": call],
                "done": ["type": "boolean"],
            ],
            "required": ["calls", "done"],
        ]
    }()
}
