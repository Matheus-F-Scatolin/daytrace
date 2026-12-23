import Foundation

/// UX 25: which project each row of the detail window is filed under, read from the day's spans
/// the way the timeline's headings are, so the two always agree.
public struct MomentProjects: Equatable, Sendable {
    public struct Project: Equatable, Sendable {
        /// The key the spans use: a project's own, or `group:<key>` for a group's general time.
        public var key: String
        public var name: String

        public init(key: String, name: String) {
            self.key = key
            self.name = name
        }
    }

    public let byMoment: [String: Project]

    public init(moments: [WaterfallDetail.Moment], spans: [ProjectSpan]) {
        var found: [String: Project] = [:]
        for moment in moments where moment.key != WaterfallDetail.meetingsKey {
            guard let project = ProjectSpans.project(from: moment.start, to: moment.end, in: spans) else { continue }
            found[moment.id] = Project(key: project.key, name: project.name)
        }
        byMoment = found
    }

    /// The project most of the moment is filed under, or `No project`.
    public func name(of moment: WaterfallDetail.Moment) -> String {
        byMoment[moment.id]?.name ?? MomentProjectCopy.none
    }
}

/// UX 25: the menu a row's project name opens: the projects you are working on under their group,
/// then `No project`.
public struct MomentProjectMenu: Equatable, Sendable {
    public struct Choice: Equatable, Sendable {
        /// What `CatalogOperation.assign` files under; `ProjectAssignment.noProject` for none.
        public var key: String
        /// The key the spans carry that time under, which the checkmark is found by.
        public var spanKey: String
        public var name: String
        /// The group's name, on the first project of each group when there is more than one group.
        public var heading: String?
        /// `No project` is set apart from the projects.
        public var isNone: Bool { key == ProjectAssignment.noProject }
    }

    public let choices: [Choice]

    public init(_ tree: ProjectsTree) {
        var choices: [Choice] = []
        let named = tree.sections.contains { $0.group != nil && !$0.rows.isEmpty }
        for section in tree.sections {
            for (index, row) in section.rows.enumerated() {
                let spanKey = ProjectSpanService.spanKey(for: row.project)
                let isGeneral = spanKey != row.project.key
                choices.append(Choice(
                    key: row.project.key, spanKey: spanKey,
                    name: isGeneral ? ProjectSpans.groupName(section.group?.name ?? row.project.name) : row.project.name,
                    heading: index == 0 && named ? section.group?.name ?? MomentProjectCopy.noGroup : nil
                ))
            }
        }
        choices.append(Choice(
            key: ProjectAssignment.noProject, spanKey: ProjectAssignment.noProject, name: MomentProjectCopy.none
        ))
        self.choices = choices
    }

    /// The row to check for a moment filed under `project`; nil when the menu does not list it.
    public func chosen(_ project: MomentProjects.Project?) -> Int? {
        let key = project?.key ?? ProjectAssignment.noProject
        return choices.firstIndex { $0.spanKey == key }
    }
}

public enum MomentProjectCopy {
    public static let none = L10n.string("No project")
    public static let noGroup = L10n.string("No group")
    public static let chooseHint = L10n.string("Chooses the project this moment is filed under")
    public static func label(_ name: String) -> String { L10n.format("Project: %@", name) }

    /// `Moved 14:10-14:50 to Harbor`, or `Moved 14:10-14:50 out of Harbor` for `No project`.
    public static func moved(
        from start: Date, to end: Date, into choice: MomentProjectMenu.Choice, outOf previous: String?,
        timeZone: TimeZone, locale: Locale = Format.fixed
    ) -> String {
        let range = Format.clock(start, timeZone: timeZone, locale: locale)
            + "-" + Format.clock(end, timeZone: timeZone, locale: locale)
        if choice.isNone, let previous { return L10n.format("Moved %@ out of %@", range, previous) }
        return L10n.format("Moved %@ to %@", range, choice.name)
    }
}
