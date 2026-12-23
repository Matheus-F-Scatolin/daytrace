import Foundation

/// Settings → Projects (#52): the catalog as a tree, group first, then its projects with their
/// status, in the order the page draws it. Pure, so the grouping, the order, the counts, which
/// projects wait behind "Show 3 dormant" and what the find field matches are tested here rather
/// than in the app.
public struct ProjectsTree: Equatable, Sendable {
    /// One project under its group, with the status the row shows.
    public struct Row: Equatable, Sendable, Identifiable {
        public var id: String { project.key }
        public let project: ProjectEntry
        public let status: ProjectStatus

        public init(project: ProjectEntry, status: ProjectStatus) {
            self.project = project
            self.status = status
        }

        /// Dormant or archived: drawn a step back.
        public var isOff: Bool { status == .dormant || status == .archived }
    }

    /// One group and its projects. `group` is nil for the projects in no group.
    public struct Section: Equatable, Sendable, Identifiable {
        /// The group's key, or `ProjectsTree.ungroupedID`.
        public let id: String
        public let group: ProjectGroup?
        /// The active and cooling projects (and the workplace, whatever its status): what the
        /// group's count says and what an open group shows. Empty when all of them are quiet.
        public let rows: [Row]
        /// The dormant and archived projects, behind the link at the group's foot.
        public let quiet: [Row]

        public init(id: String, group: ProjectGroup?, rows: [Row], quiet: [Row] = []) {
            self.id = id
            self.group = group
            self.rows = rows
            self.quiet = quiet
        }

        /// The link at the group's foot: "Show 3 dormant", then "Hide dormant" once they are
        /// unfolded. Nil when the group has no quiet project.
        public func quietTitle(unfolded: Bool, locale: Locale = .autoupdatingCurrent) -> String? {
            guard !quiet.isEmpty else { return nil }
            let count = Format.count(quiet.count, locale: locale)
            let archived = quiet.filter { $0.status == .archived }.count
            switch archived {
            case 0: return unfolded ? L10n.string("Hide dormant") : L10n.format("Show %@ dormant", count)
            case quiet.count: return unfolded ? L10n.string("Hide archived") : L10n.format("Show %@ archived", count)
            default:
                return unfolded ? L10n.string("Hide dormant and archived") : L10n.format("Show %@ dormant and archived", count)
            }
        }
    }

    /// A group the find field matched, with the projects it shows, quiet ones included.
    public struct Match: Equatable, Sendable, Identifiable {
        public struct Row: Equatable, Sendable, Identifiable {
            public var id: String { row.id }
            public let row: ProjectsTree.Row
            /// The name in runs, the typed letters marked.
            public let name: [MomentHit.Piece]
            /// The aliases that match, when the name does not: why the row is here.
            public let aliases: [String]
        }

        public var id: String { section.id }
        public let section: Section
        /// The group's name in runs, the typed letters marked. Empty for the projects in no group.
        public let name: [MomentHit.Piece]
        public let rows: [Row]
    }

    /// The id of the section that holds projects in no group (or in a group that no longer exists).
    public static let ungroupedID = "\u{1}ungrouped"

    public let sections: [Section]

    public init(sections: [Section]) {
        self.sections = sections
    }

    /// The section a project is in, quiet or not.
    public func section(holding key: String) -> Section? {
        sections.first { section in (section.rows + section.quiet).contains { $0.id == key } }
    }

    /// Whether a project's row is drawn: found while something is being found, else in the open
    /// group, and unfolded when it is a quiet one.
    public func shows(_ key: String, open: String?, unfolded: Set<String>, finding query: String = "") -> Bool {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return finding(query).contains { $0.rows.contains { $0.id == key } }
        }
        guard let section = section(holding: key), section.id == open else { return false }
        return unfolded.contains(section.id) || section.rows.contains { $0.id == key }
    }

    /// The one section you are looking at, which a new project goes in: the only one found while
    /// something is being found, else the open one. Nil when there is none, or several.
    public func inView(open: String?, finding query: String = "") -> Section? {
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let found = finding(query)
            return found.count == 1 ? found[0].section : nil
        }
        return sections.first { $0.id == open }
    }

    /// The tree for `taxonomy` on `today` (`YYYY-MM-DD`, local). Groups come in the catalog's order
    /// and are left out when they hold no project; the projects in no group come last. Within a
    /// group: the workplace, then active and cooling, then the quiet ones, dormant before archived,
    /// each by name.
    public static func build(
        _ taxonomy: Taxonomy, today: String, settings: LifecycleSettings = .default
    ) -> ProjectsTree {
        let groups = taxonomy.groupList
        let known = Set(groups.map(\.key))
        var byGroup: [String: [Row]] = [:]
        for entry in taxonomy.projectList {
            let key = entry.group.flatMap { known.contains($0) ? $0 : nil } ?? ungroupedID
            byGroup[key, default: []].append(
                Row(project: entry, status: status(of: entry, today: today, settings: settings)))
        }
        func section(_ id: String, _ group: ProjectGroup?) -> Section? {
            guard let rows = byGroup[id], !rows.isEmpty else { return nil }
            let sorted = ordered(rows)
            return Section(id: id, group: group, rows: sorted.filter { !isQuiet($0) }, quiet: sorted.filter(isQuiet))
        }
        return ProjectsTree(
            sections: groups.compactMap { section($0.key, $0) } + [section(ungroupedID, nil)].compactMap { $0 })
    }

    // MARK: Find

    /// The projects whose name or alias holds `query`, under their groups, dormant and archived
    /// included; a group whose own name holds it shows whole. Case and accents do not matter.
    /// Empty for an empty query and when nothing matches.
    public func finding(_ query: String) -> [Match] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return sections.compactMap { section in
            let name = section.group.map { Self.pieces($0.name, finding: query) } ?? []
            let whole = name.contains(where: \.matches)
            let rows: [Match.Row] = (section.rows + section.quiet).compactMap { row in
                let pieces = Self.pieces(row.project.name, finding: query)
                let byName = pieces.contains(where: \.matches)
                let aliases = byName ? [] : row.project.distinctAliases.filter { Self.range(of: query, in: $0) != nil }
                guard whole || byName || !aliases.isEmpty else { return nil }
                return Match.Row(row: row, name: pieces, aliases: aliases)
            }
            return rows.isEmpty ? nil : Match(section: section, name: name, rows: rows)
        }
    }

    /// `text` in runs around the first place `query` stands in it, the spaces around the query
    /// aside; one unmarked run when it does not.
    public static func pieces(_ text: String, finding query: String) -> [MomentHit.Piece] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = range(of: query, in: text) else { return [MomentHit.Piece(text)] }
        return [
            MomentHit.Piece(String(text[..<range.lowerBound])),
            MomentHit.Piece(String(text[range]), matches: true),
            MomentHit.Piece(String(text[range.upperBound...])),
        ].filter { !$0.text.isEmpty }
    }

    private static func range(of query: String, in text: String) -> Range<String.Index>? {
        text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive])
    }

    // MARK: One project

    /// The project an Undo brought back or changed, which the page then shows: the one that
    /// reappeared, else the one that differs. Nil when there is none, or more than one.
    public static func touched(from old: Taxonomy, to new: Taxonomy) -> String? {
        let before = Dictionary(old.projectList.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let back = new.projectList.filter { before[$0.key] == nil }
        let changed = back.isEmpty ? new.projectList.filter { before[$0.key] != $0 } : back
        return changed.count == 1 ? changed[0].key : nil
    }

    /// The status a row shows: `ProjectLifecycle.effectiveStatus`, the one rule every reader uses
    /// between two refreshes, so an archive, a revival or a passed end date made since the last
    /// recompute shows at once and Settings says what an agent reads. A project never recomputed
    /// reads as active, as the screenshot model treats it.
    public static func status(
        of entry: ProjectEntry, today: String, settings: LifecycleSettings = .default
    ) -> ProjectStatus {
        ProjectLifecycle.effectiveStatus(entry, today: today, settings: settings) ?? .active
    }

    /// The groups a project can be moved to, in the catalog's order, leaving out the one it is in.
    public static func destinations(for entry: ProjectEntry, in taxonomy: Taxonomy) -> [ProjectGroup] {
        taxonomy.groupList.filter { $0.key != entry.group }
    }

    /// The catalog rules that point at `key`, in the catalog's order.
    public static func rules(for key: String, in taxonomy: Taxonomy) -> [CatalogRule] {
        taxonomy.catalogRuleList.filter { $0.target == .project(key) }
    }

    private static func isQuiet(_ row: Row) -> Bool { row.project.kind != .house && row.isOff }

    private static func ordered(_ rows: [Row]) -> [Row] {
        func rank(_ row: Row) -> Int {
            if row.project.kind == .house { return 0 }
            switch row.status {
            case .active: return 1
            case .cooling: return 2
            case .dormant: return 3
            case .archived: return 4
            }
        }
        return rows.sorted { a, b in
            let (ra, rb) = (rank(a), rank(b))
            if ra != rb { return ra < rb }
            let order = a.project.name.localizedStandardCompare(b.project.name)
            return order == .orderedSame ? a.project.key < b.project.key : order == .orderedAscending
        }
    }
}
