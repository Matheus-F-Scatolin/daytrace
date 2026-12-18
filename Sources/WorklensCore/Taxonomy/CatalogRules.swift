import Foundation

/// Pure matching of what a frame carries against the catalog's rules (#50). A hit is evidence,
/// never a verdict: #51 turns hits into hints the screenshot model may overrule. Never logs, because
/// a rule's match is a title fragment, a URL, a host or a repo.
public struct CatalogRuleMatcher: Sendable {
    /// What one frame (or one stretch) carries. Every field is optional; a rule whose field is
    /// missing simply does not match.
    public struct Input: Sendable, Equatable {
        public var title: String?
        public var url: String?
        public var appKey: String?
        public var bundleID: String?
        public var documentName: String?
        /// `owner/repo`, in any spelling `ProjectRuleMatcher.normalizedRepo` reads.
        public var repo: String?
        /// Hosts seen besides the URL's own (meeting attendee domains, links on screen).
        public var hosts: [String]
        /// On-screen text a keyword rule may find.
        public var text: [String]
        /// When the frame was taken; only stretch rules read it.
        public var at: Date?

        public init(
            title: String? = nil, url: String? = nil, appKey: String? = nil, bundleID: String? = nil,
            documentName: String? = nil, repo: String? = nil, hosts: [String] = [], text: [String] = [],
            at: Date? = nil
        ) {
            self.title = title
            self.url = url
            self.appKey = appKey
            self.bundleID = bundleID
            self.documentName = documentName
            self.repo = repo
            self.hosts = hosts
            self.text = text
            self.at = at
        }
    }

    /// One positive rule that matched, and what it points at.
    public struct Hit: Sendable, Equatable {
        public var rule: CatalogRule
        public var target: CatalogRef

        public init(rule: CatalogRule, target: CatalogRef) {
            self.rule = rule
            self.target = target
        }
    }

    /// A rule with its match normalized once, up front.
    private struct Prepared: Sendable {
        let rule: CatalogRule
        let value: String
        let stretch: Stretch?
    }

    private struct Stretch: Sendable {
        let from: Date
        let to: Date
    }

    private let positives: [Prepared]
    private let negatives: [Prepared]

    /// Rules whose match does not normalize for their kind are skipped: validation reports them.
    public init(rules: [CatalogRule]) {
        var positives: [Prepared] = []
        var negatives: [Prepared] = []
        for rule in rules {
            guard let value = Self.normalized(rule.match, kind: rule.kind) else { continue }
            let stretch = rule.kind == .stretch ? Self.stretch(value).map { Stretch(from: $0.from, to: $0.to) } : nil
            let prepared = Prepared(rule: rule, value: value, stretch: stretch)
            if rule.isNegative { negatives.append(prepared) } else { positives.append(prepared) }
        }
        self.positives = positives.sorted(by: Self.ordered)
        self.negatives = negatives
    }

    public var isEmpty: Bool { positives.isEmpty }

    /// The positive rules that match `input`, most specific first (repo, URL, domain, title,
    /// keyword, app, then rule id). A target that a matching negative rule names is dropped; a
    /// negative rule never suppresses any other target.
    public func hits(_ input: Input) -> [Hit] {
        guard !positives.isEmpty else { return [] }
        let fields = Fields(input)
        let suppressed = Set(negatives.filter { Self.matches($0, fields) }.map(\.rule.target))
        return positives
            .filter { !suppressed.contains($0.rule.target) && Self.matches($0, fields) }
            .map { Hit(rule: $0.rule, target: $0.rule.target) }
    }

    // MARK: Matching

    /// `Input`, normalized once per call.
    private struct Fields {
        let title: String?
        let keywordHaystacks: [String]
        let apps: Set<String>
        let url: String?
        let hosts: [String]
        let repo: String?
        let at: Date?

        init(_ input: Input) {
            let title = input.title.map(ProjectEntry.fold).flatMap { $0.isEmpty ? nil : $0 }
            self.title = title
            let others = ([input.url, input.documentName] + input.text.map(Optional.some))
                .compactMap { $0.map(ProjectEntry.fold) }
                .filter { !$0.isEmpty }
            keywordHaystacks = (title.map { [$0] } ?? []) + others
            apps = Set([input.appKey, input.bundleID].compactMap { value in
                value.flatMap { CatalogRuleMatcher.normalized($0, kind: .app) }
            })
            let url = input.url.flatMap(ProjectRuleMatcher.strippedURL)
            self.url = url
            hosts = (input.hosts + [ProjectRuleMatcher.host(of: input.url)].compactMap { $0 })
                .compactMap(ProjectRuleMatcher.normalizedDomain)
            repo = input.repo.flatMap(ProjectRuleMatcher.normalizedRepo)
            at = input.at
        }
    }

    private static func matches(_ rule: Prepared, _ fields: Fields) -> Bool {
        switch rule.rule.kind {
        case .title:
            guard let title = fields.title else { return false }
            return title.contains(rule.value)
        case .keyword:
            return fields.keywordHaystacks.contains { $0.contains(rule.value) }
        case .app:
            return fields.apps.contains(rule.value)
        case .url:
            guard let url = fields.url else { return false }
            return ProjectRuleMatcher.url(url, startsWith: rule.value)
        case .domain:
            return fields.hosts.contains { ProjectRuleMatcher.host($0, isUnder: rule.value) }
        case .repo:
            return fields.repo == rule.value
        case .stretch:
            guard let at = fields.at, let stretch = rule.stretch else { return false }
            return at >= stretch.from && at < stretch.to
        }
    }

    /// Lower ranks first. A stretch rule is only ever negative, so its rank is a formality.
    static func specificity(_ kind: CatalogRuleKind) -> Int {
        switch kind {
        case .repo: 0
        case .url: 1
        case .domain: 2
        case .title: 3
        case .keyword: 4
        case .app: 5
        case .stretch: 6
        }
    }

    private static func ordered(_ lhs: Prepared, _ rhs: Prepared) -> Bool {
        let left = specificity(lhs.rule.kind)
        let right = specificity(rhs.rule.kind)
        return left == right ? lhs.rule.id < rhs.rule.id : left < right
    }

    // MARK: Normalization

    /// The stored form of a rule's match for its kind, or nil when the value cannot be a rule of
    /// that kind.
    /// - `title`, `keyword`: folded like a project name, at least 3 characters.
    /// - `app`: an app key or a bundle identifier, lowercased, with no spaces.
    /// - `url`: `ProjectRuleMatcher.normalizedURLPrefix`.
    /// - `domain`: `ProjectRuleMatcher.normalizedDomain`.
    /// - `repo`: `ProjectRuleMatcher.normalizedRepo`.
    /// - `stretch`: `<from>/<to>`, two ISO 8601 instants with `from` before `to`, kept as written.
    public static func normalized(_ value: String, kind: CatalogRuleKind) -> String? {
        switch kind {
        case .title, .keyword:
            let folded = ProjectEntry.fold(value)
            return folded.count >= 3 ? folded : nil
        case .app:
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
            return text
        case .url:
            return ProjectRuleMatcher.normalizedURLPrefix(value)
        case .domain:
            return ProjectRuleMatcher.normalizedDomain(value)
        case .repo:
            return ProjectRuleMatcher.normalizedRepo(value)
        case .stretch:
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return stretch(text) == nil ? nil : text
        }
    }

    /// The two instants of a stretch match, or nil unless both parse and `from` is before `to`.
    public static func stretch(_ match: String) -> (from: Date, to: Date)? {
        let parts = match.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let from = instant(String(parts[0])),
              let to = instant(String(parts[1])),
              from < to else { return nil }
        return (from, to)
    }

    /// The match a stretch rule stores for `[from, to)`: UTC, with milliseconds. The formatter
    /// rounds to the nearest millisecond, so `from` is first taken down and `to` up to a whole
    /// millisecond: the stored stretch always covers the whole of the original one.
    public static func stretchMatch(from: Date, to: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: wholeMillisecond(from, .down)) + "/"
            + formatter.string(from: wholeMillisecond(to, .up))
    }

    private static func wholeMillisecond(_ date: Date, _ rule: FloatingPointRoundingRule) -> Date {
        let milliseconds = (date.timeIntervalSince1970 * 1000).rounded(rule)
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }

    private static func instant(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }

    // MARK: Negative rules and counters

    /// Does a negative rule stop `project` being created again? True when a negative keyword rule
    /// targets `project:<key>` and its match is the folded `name`, which is what undoing a
    /// `create` writes.
    public static func blocks(project key: String, name: String, rules: [CatalogRule]) -> Bool {
        let folded = ProjectEntry.fold(name)
        guard !folded.isEmpty else { return false }
        let target = CatalogRef.project(key)
        return rules.contains { rule in
            rule.isNegative && rule.kind == .keyword && rule.target == target
                && ProjectEntry.fold(rule.match) == folded
        }
    }

    /// `rules` with the agreed and disagreed counters of the named rule ids each raised by one.
    /// An id in both sets raises both; ids that name no rule are ignored.
    public static func recording(
        _ rules: [CatalogRule], agreed: Set<String>, disagreed: Set<String>
    ) -> [CatalogRule] {
        guard !agreed.isEmpty || !disagreed.isEmpty else { return rules }
        return rules.map { rule in
            var rule = rule
            if agreed.contains(rule.id) { rule.agreed = (rule.agreed ?? 0) + 1 }
            if disagreed.contains(rule.id) { rule.disagreed = (rule.disagreed ?? 0) + 1 }
            return rule
        }
    }
}
