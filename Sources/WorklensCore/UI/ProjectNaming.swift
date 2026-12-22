import Foundation

/// UX 37: names typed straight into Settings → Projects: whether a project or a group can take
/// one, and what "New group…" does with it.
public enum ProjectNaming {
    /// What a name typed over another comes to.
    public enum Verdict: Equatable, Sendable {
        /// Nothing to save: it is the name it already had.
        case same
        case save(String)
        case empty
        /// The key of what already has it.
        case taken(by: String)
    }

    /// `typed` for the project `key`. Another project's alias counts as its name.
    public static func project(_ key: String, typed: String, in taxonomy: Taxonomy) -> Verdict {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .empty }
        if taxonomy.projectList.first(where: { $0.key == key })?.name == name { return .same }
        if let owner = taxonomy.projectList.first(where: { $0.key != key && $0.matches(name) }) { return .taken(by: owner.key) }
        return .save(name)
    }

    /// `typed` for the group `key`.
    public static func group(_ key: String, typed: String, in taxonomy: Taxonomy) -> Verdict {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .empty }
        if taxonomy.groupList.first(where: { $0.key == key })?.name == name { return .same }
        if let owner = existingGroup(named: name, in: taxonomy), owner.key != key { return .taken(by: owner.key) }
        return .save(name)
    }

    /// What Return does in "New group…".
    public enum Filing: Equatable, Sendable {
        case empty
        /// The project is in that group already.
        case already
        /// A group has the name: the project just moves there.
        case move(ProjectGroup)
        /// The group is made and the project filed in it, as one change with one Undo.
        case create(CatalogOperation, name: String)
    }

    public static func newGroup(_ typed: String, for project: ProjectEntry, in taxonomy: Taxonomy) -> Filing {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .empty }
        if let group = existingGroup(named: name, in: taxonomy) {
            return group.key == project.group ? .already : .move(group)
        }
        // A renamed group keeps its key, so the folded name can be taken with the name free.
        let keys = Set(taxonomy.groupList.map(\.key))
        let base = ProjectEntry.fold(name)
        var key = base
        var number = 2
        while keys.contains(key) {
            key = "\(base) \(number)"
            number += 1
        }
        let operation = CatalogOperation.batch(
            [
                .createGroup(ProjectGroup(key: key, name: name, enabled: true)),
                .setGroup(project: project.key, group: key),
            ],
            action: .setGroup, summary: "Moved \(project.name) to \(name), a new group"
        )
        return .create(operation, name: name)
    }

    private static func existingGroup(named name: String, in taxonomy: Taxonomy) -> ProjectGroup? {
        taxonomy.groupList.first { ProjectEntry.fold($0.name) == ProjectEntry.fold(name) }
    }
}
