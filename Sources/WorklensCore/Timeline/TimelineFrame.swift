import Foundation

/// One capture as the timeline sees it: a moment, what it was, and the few flags that decide
/// whether it becomes its own block. Flat and value-typed so `BlockBuilder` can stay a pure
/// function with no database in sight.
public struct TimelineFrame: Sendable, Equatable {
    public let captureId: String
    public let at: Date
    /// Nil while the frame is still pending or has failed — such frames are simply not drawn.
    public let appKey: String?
    public let taskKey: String?
    public let title: String?
    public let summary: String?
    /// The document, page, file or thread the describer named, from `descriptions.details_json`
    /// (#69). Parsed when the day's frames load, so the renderer never touches JSON.
    public let document: String?
    /// The company, deal or project the describer named, from the same column.
    public let projectHint: String?
    /// The catalog key the describer picked (#315, d5), when it picked one. A key the catalog no
    /// longer has is left for `ProjectNames` to drop.
    public let projectKey: String?
    /// d7 (#51): the group the describer put the frame in. Nil on older rows.
    public let groupKey: String?
    /// d7: the describer said no listed project fits (`project: "none"`); `projectHint` is then
    /// its free-text hint for the curator, not a project name. False on older rows.
    public let projectNone: Bool
    /// d7: the `ActivityVocabulary` key the describer picked. Nil on older rows.
    public let activity: String?
    /// d7: other catalog refs the frame touches (`project:<key>`, `entity:<key>`). Empty on
    /// older rows.
    public let alsoAbout: [String]
    public let bundleID: String?
    /// The prompt version that wrote the description (`d5`, `d7`), from the head of `raw_json`.
    /// Nil on a frame with no description or no stored model answer.
    public let promptVersion: String?
    /// The name macOS reports for the frontmost app. Kept because an app whose window title is
    /// its own name ("Claude", "Granola") says nothing, and that is what the check compares to.
    public let appName: String?
    public let url: String?
    public let isIdle: Bool
    public let isRedacted: Bool
    public let isMeeting: Bool
    /// Copied from an earlier frame: it costs nothing and it must not be quoted twice.
    public let isInherited: Bool
    public let isSensitive: Bool
    /// How long this frame stands for: the scheduler's interval when it was taken, from
    /// `captures.interval_seconds`. Nil on rows written before that column, which fall back to
    /// the configured interval `BlockBuilder` is handed.
    public let intervalSeconds: TimeInterval?

    public init(
        captureId: String,
        at: Date,
        appKey: String? = nil,
        taskKey: String? = nil,
        title: String? = nil,
        summary: String? = nil,
        document: String? = nil,
        projectHint: String? = nil,
        projectKey: String? = nil,
        groupKey: String? = nil,
        projectNone: Bool = false,
        activity: String? = nil,
        alsoAbout: [String] = [],
        promptVersion: String? = nil,
        bundleID: String? = nil,
        appName: String? = nil,
        url: String? = nil,
        isIdle: Bool = false,
        isRedacted: Bool = false,
        isMeeting: Bool = false,
        isInherited: Bool = false,
        isSensitive: Bool = false,
        intervalSeconds: TimeInterval? = nil
    ) {
        self.captureId = captureId
        self.at = at
        self.appKey = appKey
        self.taskKey = taskKey
        self.title = title
        self.summary = summary
        self.document = document
        self.projectHint = projectHint
        self.projectKey = projectKey
        self.groupKey = groupKey
        self.projectNone = projectNone
        self.activity = activity
        self.alsoAbout = alsoAbout
        self.promptVersion = promptVersion
        self.bundleID = bundleID
        self.appName = appName
        self.url = url
        self.isIdle = isIdle
        self.isRedacted = isRedacted
        self.isMeeting = isMeeting
        self.isInherited = isInherited
        self.isSensitive = isSensitive
        self.intervalSeconds = intervalSeconds
    }
}

public extension TimelineFrame {
    /// d7 or later (#51): the model was shown your rules as hints and answered over them, so its
    /// key outranks them. Known from a field only d7 writes, else from the stored prompt version.
    /// A d5 or d6 key was a guess made blind to your rules and keeps its old rank below them.
    var modelSawHints: Bool {
        projectNone || groupKey != nil || activity != nil || !alsoAbout.isEmpty
            || Self.isD7OrLater(promptVersion)
    }

    /// `d7`, `d8`, ... read as d7 or later; anything else, nil included, as older.
    static func isD7OrLater(_ version: String?) -> Bool {
        guard let version, version.hasPrefix("d"), let number = Int(version.dropFirst()) else { return false }
        return number >= 7
    }

    /// The prompt version at the head of a `raw_json` (`{"prompt_version":"d7",...}`, as
    /// `DescribePrompt.rawJSON` writes it). Read from the head alone, so a model answer that is
    /// not valid JSON still gives its version, and the rest of the column is never parsed.
    static func promptVersion(rawHead: String?) -> String? {
        let marker = #""prompt_version":""#
        guard let rawHead, let start = rawHead.range(of: marker)?.upperBound,
              let end = rawHead[start...].firstIndex(of: "\"") else { return nil }
        return String(rawHead[start..<end]).nonEmpty
    }
}

extension TimelineFrame {
    func moved(to at: Date) -> TimelineFrame {
        TimelineFrame(
            captureId: captureId, at: at, appKey: appKey, taskKey: taskKey, title: title,
            summary: summary, document: document, projectHint: projectHint, projectKey: projectKey,
            groupKey: groupKey, projectNone: projectNone, activity: activity, alsoAbout: alsoAbout,
            promptVersion: promptVersion, bundleID: bundleID, appName: appName, url: url,
            isIdle: isIdle, isRedacted: isRedacted, isMeeting: isMeeting,
            isInherited: isInherited, isSensitive: isSensitive, intervalSeconds: intervalSeconds
        )
    }
}

public extension TimelineFrame {
    /// The app/task pair this frame contributes to a block, or nil when the frame has no
    /// description yet and nothing else to say.
    ///
    /// Order matters: away from the keyboard outranks a meeting, and a blocked app outranks
    /// both — privacy is not negotiated with bookkeeping.
    var blockKey: (appKey: String, taskKey: String)? {
        if isIdle { return (BlockBuilder.idleKey, BlockBuilder.idleKey) }
        if isRedacted { return (appKey ?? BlockBuilder.unknownAppKey, BlockBuilder.redactedTaskKey) }
        if isMeeting { return (appKey ?? BlockBuilder.unknownAppKey, BlockBuilder.meetingTaskKey) }
        guard let appKey, let taskKey else { return nil }
        return (appKey, taskKey)
    }
}

public extension TimelineFrame {
    /// The fields the timeline reads out of `descriptions.details_json` (#69). Parsed once,
    /// where a day's frames are loaded, rather than in the renderer. `projectKey` is absent on
    /// every row written before d5 (#315), which then reads exactly as it did.
    struct Details: Sendable, Equatable {
        public var document: String?
        public var projectHint: String?
        public var projectKey: String?
        /// d7 (#51): the group the describer put the frame in, whether it said no listed project
        /// fits, the activity, and the other refs it touches. Absent on older rows.
        public var groupKey: String?
        public var projectNone: Bool
        public var activity: String?
        public var alsoAbout: [String]

        public init(
            document: String? = nil, projectHint: String? = nil, projectKey: String? = nil,
            groupKey: String? = nil, projectNone: Bool = false, activity: String? = nil, alsoAbout: [String] = []
        ) {
            self.document = document
            self.projectHint = projectHint
            self.projectKey = projectKey
            self.groupKey = groupKey
            self.projectNone = projectNone
            self.activity = activity
            self.alsoAbout = alsoAbout
        }
    }

    /// One decoder for every row: a day has hundreds of them.
    private static let detailsDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    /// Tolerant on purpose: an absent, empty or malformed column simply carries no document.
    static func details(json: String?) -> Details {
        guard let data = json?.nonEmpty?.data(using: .utf8) else { return Details() }
        guard let payload = try? detailsDecoder.decode(DetailsPayload.self, from: data) else {
            return Details()
        }
        return Details(
            document: payload.document?.nonEmpty,
            projectHint: payload.projectHint?.nonEmpty,
            projectKey: payload.projectKey?.nonEmpty,
            groupKey: payload.group?.nonEmpty,
            projectNone: payload.projectNone ?? false,
            activity: payload.activity?.nonEmpty,
            alsoAbout: (payload.alsoAbout ?? []).compactMap(\.nonEmpty)
        )
    }
}

/// Only the keys the timeline needs; `people` and `redactions` are none of its business.
private struct DetailsPayload: Decodable {
    var document: String?
    var projectHint: String?
    var projectKey: String?
    var group: String?
    var projectNone: Bool?
    var activity: String?
    var alsoAbout: [String]?
}
