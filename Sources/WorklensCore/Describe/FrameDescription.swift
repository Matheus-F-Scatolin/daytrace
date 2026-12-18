import Foundation

/// The JSON the vision model must return for one frame. Decoded with
/// `JSONDecoder.keyDecodingStrategy = .convertFromSnakeCase`, so `app_key` → `appKey`.
///
/// d5 (#315) dropped `people` and `confidence` from the schema: nothing read either one. An older
/// answer that still carries them decodes fine, because unknown keys are ignored.
public struct FrameDescription: Codable, Sendable, Equatable {
    /// A key from the taxonomy, or `other`.
    public var appKey: String
    /// A task key legal for `appKey`, or a universal task.
    public var taskKey: String
    /// One or two factual sentences, present tense.
    public var summary: String
    /// The document, page, file or thread on screen, if its name is visible.
    public var document: String?
    /// The company, deal or project the content is about, when it is evident.
    public var projectHint: String?
    /// The catalog entry the frame is about, picked from the keys the prompt listed (#315). Nil
    /// when none fits, when the catalog is empty, and on every answer older than d5.
    public var projectKey: String?
    public var isMeeting: Bool
    /// Passwords, banking, personal chats, medical, HR, private browsing.
    public var isSensitive: Bool
    /// d7 (#51): the group key the frame belongs to (`work`, `side`, …), from the groups the
    /// prompt listed. Nil on older answers and when the model could not tell.
    public var groupKey: String?
    /// d7: true when the model answered `project: "none"`, i.e. it looked and no listed project
    /// fits (then `projectHint` carries its short free-text hint for the curator). False when the
    /// answer predates d7 or picked a project.
    public var projectNone: Bool
    /// d7: one key of `ActivityVocabulary`, what the person was doing (reading, writing code, …).
    public var activity: String?
    /// d7: other catalog refs the frame touches (`project:<key>`, `entity:<key>`), stored on the
    /// span without minutes.
    public var alsoAbout: [String]

    public init(
        appKey: String,
        taskKey: String,
        summary: String,
        document: String? = nil,
        projectHint: String? = nil,
        projectKey: String? = nil,
        isMeeting: Bool = false,
        isSensitive: Bool = false,
        groupKey: String? = nil,
        projectNone: Bool = false,
        activity: String? = nil,
        alsoAbout: [String] = []
    ) {
        self.appKey = appKey
        self.taskKey = taskKey
        self.summary = summary
        self.document = document
        self.projectHint = projectHint
        self.projectKey = projectKey
        self.isMeeting = isMeeting
        self.isSensitive = isSensitive
        self.groupKey = groupKey
        self.projectNone = projectNone
        self.activity = activity
        self.alsoAbout = alsoAbout
    }

    /// The wire names. d7 answers carry `project` (a listed key or `"none"`) and `hint`; d6 and
    /// older carry `project_key` and `project_hint`. Both decode; `project` wins when both appear.
    /// Spelled camelCase because `decoder()` converts from snake_case first.
    enum CodingKeys: String, CodingKey {
        case appKey, taskKey, summary, document, projectHint, projectKey, isMeeting, isSensitive
        case group, project, activity, alsoAbout, hint
    }

    /// The literal a d7 answer uses for "no listed project fits".
    public static let noProject = "none"

    /// Tolerates every optional field being absent, which some models do even when the schema
    /// marks it required. A `null` `project_key` is how the model says no listed project fits.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appKey = try container.decode(String.self, forKey: .appKey)
        taskKey = try container.decode(String.self, forKey: .taskKey)
        summary = NoEmDash.replaced(try container.decode(String.self, forKey: .summary))
        document = try container.decodeIfPresent(String.self, forKey: .document)
        projectHint = try container.decodeIfPresent(String.self, forKey: .hint)?.nonEmpty
            ?? container.decodeIfPresent(String.self, forKey: .projectHint)
        let project = try container.decodeIfPresent(String.self, forKey: .project)?.nonEmpty
        projectNone = project?.lowercased() == Self.noProject
        projectKey = projectNone ? nil
            : try project ?? container.decodeIfPresent(String.self, forKey: .projectKey)?.nonEmpty
        isMeeting = try container.decodeIfPresent(Bool.self, forKey: .isMeeting) ?? false
        isSensitive = try container.decodeIfPresent(Bool.self, forKey: .isSensitive) ?? false
        groupKey = try container.decodeIfPresent(String.self, forKey: .group)?.nonEmpty
        activity = try container.decodeIfPresent(String.self, forKey: .activity)?.nonEmpty
        let about = (try? container.decodeIfPresent([String].self, forKey: .alsoAbout)) ?? nil
        alsoAbout = (about ?? []).compactMap(\.nonEmpty)
    }

    /// Encodes the d6 shape plus the d7 fields under their stored names (`project_key`,
    /// `project_hint`), so a re-decode gives back the same value.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(appKey, forKey: .appKey)
        try container.encode(taskKey, forKey: .taskKey)
        try container.encode(summary, forKey: .summary)
        try container.encodeIfPresent(document, forKey: .document)
        try container.encodeIfPresent(projectHint, forKey: .projectHint)
        if projectNone {
            try container.encode(Self.noProject, forKey: .project)
        } else {
            try container.encodeIfPresent(projectKey, forKey: .projectKey)
        }
        try container.encode(isMeeting, forKey: .isMeeting)
        try container.encode(isSensitive, forKey: .isSensitive)
        try container.encodeIfPresent(groupKey, forKey: .group)
        try container.encodeIfPresent(activity, forKey: .activity)
        if !alsoAbout.isEmpty { try container.encode(alsoAbout, forKey: .alsoAbout) }
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    /// The `details_json` column: everything the flat `descriptions` columns have no room for.
    public var detailsJSON: String? { detailsJSON(redactions: [:]) }

    /// The same column with what `TextRedactor` took out of the title and the URL before the
    /// prompt was built (#49), under `redactions`, so a day's redactions can be counted from
    /// the stored rows. Empty counts add nothing, so a clean frame's JSON is unchanged.
    public func detailsJSON(redactions: [String: Int]) -> String? {
        var details: [String: JSONValue] = [:]
        if let document { details["document"] = .string(document) }
        if let projectHint { details["project_hint"] = .string(projectHint) }
        if let projectKey { details["project_key"] = .string(projectKey) }
        if projectNone { details["project_none"] = .bool(true) }
        if let groupKey { details["group"] = .string(groupKey) }
        if let activity { details["activity"] = .string(activity) }
        if !alsoAbout.isEmpty { details["also_about"] = .array(alsoAbout.map { .string($0) }) }
        if !redactions.isEmpty {
            details["redactions"] = .object(redactions.mapValues { .number(Double($0)) })
        }
        guard !details.isEmpty else { return nil }
        let data = try? JSONEncoder().encode(JSONValue.object(details))
        return data.flatMap { String(data: $0, encoding: .utf8) }
    }
}
