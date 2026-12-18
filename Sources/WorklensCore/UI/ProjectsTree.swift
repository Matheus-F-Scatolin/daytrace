import Foundation

/// Settings → Projects (#52): the catalog as a tree, group first, then its projects with their
/// status, in the order the section draws it. Pure, so the grouping, the order and what the
/// "Show dormant and archived" switch hides are tested here rather than in the app.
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
    }

    /// One group and the projects shown under it. `group` is nil for the projects in no group.
    public struct Section: Equatable, Sendable, Identifiable {
        /// The group's key, or `ProjectsTree.ungroupedID`.
        public let id: String
        public let group: ProjectGroup?
        public let rows: [Row]
        /// "<Group> · general": what time for the group that fits none of its projects is called
        /// (#51). Nil for the projects in no group, and for a group the screenshot model is not
        /// offered, where no such time can land.
        public let generalName: String?

        public init(id: String, group: ProjectGroup?, rows: [Row], generalName: String?) {
            self.id = id
            self.group = group
            self.rows = rows
            self.generalName = generalName
        }
    }

    /// The id of the section that holds projects in no group (or in a group that no longer exists).
    public static let ungroupedID = "\u{1}ungrouped"

    public let sections: [Section]
    /// The projects the switch hid: dormant and archived ones, when it is off.
    public let hidden: Int

    public init(sections: [Section], hidden: Int) {
        self.sections = sections
        self.hidden = hidden
    }

    /// Every row shown, in order.
    public var rows: [Row] { sections.flatMap(\.rows) }

    /// The tree for `taxonomy` on `today` (`YYYY-MM-DD`, local). With `showQuiet` off, dormant and
    /// archived projects are left out (the workplace never is). Groups come in the catalog's order
    /// and are shown when they hold a shown project; the projects in no group come last. Within a
    /// group: the workplace, then active, cooling, dormant and archived, each by name.
    public static func build(_ taxonomy: Taxonomy, showQuiet: Bool, today: String) -> ProjectsTree {
        let groups = taxonomy.groupList
        let known = Set(groups.map(\.key))
        var byGroup: [String: [Row]] = [:]
        var hidden = 0
        for entry in taxonomy.projectList {
            let row = Row(project: entry, status: status(of: entry, today: today))
            if !showQuiet, !isShownWhenQuiet(row) {
                hidden += 1
                continue
            }
            let key = entry.group.flatMap { known.contains($0) ? $0 : nil } ?? ungroupedID
            byGroup[key, default: []].append(row)
        }
        var sections: [Section] = []
        for group in groups {
            guard let rows = byGroup[group.key], !rows.isEmpty else { continue }
            sections.append(
                Section(
                    id: group.key, group: group, rows: ordered(rows),
                    generalName: group.enabled ? ProjectSpans.groupName(group.name) : nil
                )
            )
        }
        if let rows = byGroup[ungroupedID], !rows.isEmpty {
            sections.append(Section(id: ungroupedID, group: nil, rows: ordered(rows), generalName: nil))
        }
        return ProjectsTree(sections: sections, hidden: hidden)
    }

    /// The status a row shows. The stored one is recomputed only every few hours
    /// (`ProjectStatusRefresher`), so an archive or a revival made since is read from the entry
    /// itself: archived by hand with no evidence after that day is archived; revived on or after
    /// the last day seen is what `ProjectLifecycle` makes of the revival alone. A project never
    /// recomputed reads as active, as the screenshot model treats it.
    public static func status(of entry: ProjectEntry, today: String) -> ProjectStatus {
        if let archived = entry.archivedOn, (entry.lastSeen ?? "") <= archived { return .archived }
        if entry.archivedOn == nil, let revived = entry.revivedOn, revived >= (entry.lastSeen ?? ""),
           entry.status == nil || entry.status == .dormant || entry.status == .archived {
            return ProjectLifecycle.status(for: entry, activity: [], today: today)
        }
        return entry.status ?? .active
    }

    /// The groups a project can be moved to, in the catalog's order, leaving out the one it is in.
    public static func destinations(for entry: ProjectEntry, in taxonomy: Taxonomy) -> [ProjectGroup] {
        taxonomy.groupList.filter { $0.key != entry.group }
    }

    /// The catalog rules that point at `key`, in the catalog's order.
    public static func rules(for key: String, in taxonomy: Taxonomy) -> [CatalogRule] {
        taxonomy.catalogRuleList.filter { $0.target == .project(key) }
    }

    private static func isShownWhenQuiet(_ row: Row) -> Bool {
        row.project.kind == .house || row.status == .active || row.status == .cooling
    }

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
