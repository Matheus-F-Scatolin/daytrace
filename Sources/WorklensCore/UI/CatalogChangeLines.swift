import Foundation

/// Settings → Projects → What changed (#52): the catalog's change log in plain words, newest
/// first. Each line says what changed, who changed it and when, and whether Undo can take it back.
///
/// The log's stored `summary` is English, written for the CLI and for agents; this renders its own
/// localizable sentence from the line's action and payload (names as they were when the change was
/// made) and falls back to the summary only for a line it cannot read.
public struct CatalogChangeLine: Equatable, Sendable, Identifiable {
    public let id: Int64
    /// What changed: "Merged “Acme web” into Acme".
    public let sentence: String
    /// Who changed it: "You", "Daytrace", "The curator", an agent by its name.
    public let who: String
    public let at: Date
    /// This line has been undone since.
    public let undone: Bool
    /// Undo is offered: not undone yet, and not itself an undo.
    public let canUndo: Bool

    public init(id: Int64, sentence: String, who: String, at: Date, undone: Bool, canUndo: Bool) {
        self.id = id
        self.sentence = sentence
        self.who = who
        self.at = at
        self.undone = undone
        self.canUndo = canUndo
    }
}

public enum CatalogChangeLines {
    /// The names a line falls back to when its payload does not carry one: the catalog as it is now.
    public struct Names: Sendable, Equatable {
        public var projects: [String: String]
        public var groups: [String: String]
        public var entities: [String: String]

        public init(projects: [String: String] = [:], groups: [String: String] = [:], entities: [String: String] = [:]) {
            self.projects = projects
            self.groups = groups
            self.entities = entities
        }

        public init(_ taxonomy: Taxonomy) {
            func map<T>(_ items: [T], _ key: (T) -> String, _ name: (T) -> String) -> [String: String] {
                Dictionary(items.map { (key($0), name($0)) }, uniquingKeysWith: { first, _ in first })
            }
            self.init(
                projects: map(taxonomy.projectList, \.key, \.name),
                groups: map(taxonomy.groupList, \.key, \.name),
                entities: map(taxonomy.entityList, \.key, \.name)
            )
        }

        /// Every key with a name, projects first: what `ProjectsCopy.sentence` takes.
        public var all: [String: String] {
            entities.merging(groups) { first, _ in first }.merging(projects) { _, project in project }
        }
    }

    /// `changes` (newest first, as `CatalogEditor.changes` returns them) as lines. An undo line
    /// names the line it undid when that line is among `changes`.
    public static func lines(
        _ changes: [CatalogChange], names: Names, timeZone: TimeZone = .current, locale: Locale = .autoupdatingCurrent
    ) -> [CatalogChangeLine] {
        var sentences: [Int64: String] = [:]
        // Oldest first, so an undo line can quote the line it undid.
        for change in changes.reversed() {
            sentences[change.id] = sentence(for: change, names: names, undone: sentences, timeZone: timeZone, locale: locale)
        }
        return changes.map { change in
            CatalogChangeLine(
                id: change.id, sentence: sentences[change.id] ?? change.summary, who: who(change.actor),
                at: change.at, undone: change.undoneAt != nil, canUndo: change.canUndo
            )
        }
    }

    /// Who made a change, as a person reads it.
    public static func who(_ actor: CatalogActor) -> String {
        // `CatalogActor.agent` stores a blank name as `unknown`; never show that placeholder. An
        // agent never reads as you, Daytrace, the curator or the move to groups either: its name
        // is whatever its client sent.
        if let name = actor.agentName {
            return name.isEmpty || name == "unknown" || isReservedActorName(name) ? L10n.string("An agent") : name
        }
        switch actor {
        case .user: return L10n.string("You")
        case .learner: return L10n.string("Daytrace")
        case .curator: return L10n.string("The curator")
        case .migration: return L10n.string("The move to groups")
        default: return actor.rawValue
        }
    }

    /// Whether an agent's name is one of the words What changed uses for its own actors, in
    /// English or as shown, compared on letters and digits only so "You!", "the  Curator" or
    /// "Daytrace." are caught too.
    static func isReservedActorName(_ name: String) -> Bool {
        func letters(_ text: String) -> String {
            ProjectEntry.fold(text).filter { $0.isLetter || $0.isNumber }
        }
        let english = [
            "you", "me", "user", "daytrace", "worklens", "learner", "curator", "the curator",
            "migration", "the move to groups", "an agent",
        ]
        let shown = [
            L10n.string("You"), L10n.string("Daytrace"), L10n.string("The curator"),
            L10n.string("The move to groups"), L10n.string("An agent"),
        ]
        let reserved = Set((english + shown).map(letters))
        let folded = letters(name)
        // A name with no letter or digit in it says nothing about who wrote the line.
        return folded.isEmpty || reserved.contains(folded)
    }

    /// When: the time of day for today, the day for anything older.
    public static func when(_ date: Date, now: Date, timeZone: TimeZone = .current, locale: Locale = .autoupdatingCurrent) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if calendar.isDate(date, inSameDayAs: now) { return Format.clock(date, timeZone: timeZone, locale: locale) }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return Format.shortDate(date, timeZone: timeZone, locale: locale)
        }
        return Format.dateWithYear(date, timeZone: timeZone, locale: locale)
    }

    /// The detail under a line: "You · 14:05".
    public static func detail(_ line: CatalogChangeLine, now: Date, timeZone: TimeZone = .current, locale: Locale = .autoupdatingCurrent) -> String {
        L10n.format("%@ · %@", line.who, when(line.at, now: now, timeZone: timeZone, locale: locale))
    }

    /// UX 38: the lines of one day, under its heading.
    public struct Day: Equatable, Sendable, Identifiable {
        /// `YYYY-MM-DD`.
        public let id: String
        /// "Today", "Yesterday", "Wednesday, October 7", with the year when it is not this one.
        public let title: String
        public let lines: [CatalogChangeLine]
    }

    /// `lines` (newest first) grouped by day.
    public static func days(
        _ lines: [CatalogChangeLine], now: Date, timeZone: TimeZone = .current, locale: Locale = .autoupdatingCurrent
    ) -> [Day] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = DayBoundaries.dayString(now, timeZone: timeZone)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now).map { DayBoundaries.dayString($0, timeZone: timeZone) }
        var order: [String] = []
        var byDay: [String: [CatalogChangeLine]] = [:]
        for line in lines {
            let day = DayBoundaries.dayString(line.at, timeZone: timeZone)
            if byDay[day] == nil { order.append(day) }
            byDay[day, default: []].append(line)
        }
        return order.map { day in
            let title: String = switch day {
            case today: L10n.string("Today")
            case yesterday: L10n.string("Yesterday")
            case _ where day.prefix(4) == today.prefix(4): ReaderShellCopy.dayTitle(day, timeZone: timeZone, locale: locale)
            default: DayTitle.longDay(day, timeZone: timeZone, locale: locale)
            }
            return Day(id: day, title: title, lines: byDay[day] ?? [])
        }
    }

    /// Under a day's heading, only the time is left to say: "You · 14:05".
    public static func byline(_ line: CatalogChangeLine, timeZone: TimeZone = .current, locale: Locale = .autoupdatingCurrent) -> String {
        L10n.format("%@ · %@", line.who, Format.clock(line.at, timeZone: timeZone, locale: locale))
    }

    /// The head of the open list: "12 changes".
    public static func total(_ count: Int, locale: Locale = .autoupdatingCurrent) -> String {
        count == 1 ? L10n.string("1 change") : L10n.format("%@ changes", Format.count(count, locale: locale))
    }

    /// A rule, as the row's "Remove a rule" menu and the log name it: "Window title: launch".
    public static func ruleLabel(_ rule: CatalogRule) -> String {
        let kind = switch rule.kind {
        case .title: L10n.string("Window title")
        case .keyword: L10n.string("Word")
        case .app: L10n.string("App")
        case .url: L10n.string("Address")
        case .domain: L10n.string("Domain")
        case .repo: L10n.string("Repository")
        case .stretch: L10n.string("Stretch of time")
        }
        let label = rule.kind == .stretch ? kind : L10n.format("%@: %@", kind, rule.match)
        return rule.isNegative ? L10n.format("Never: %@", label) : label
    }

    // MARK: - One line

    static func sentence(
        for change: CatalogChange, names: Names, undone: [Int64: String], timeZone: TimeZone, locale: Locale
    ) -> String {
        if change.action == .undo {
            guard let id = change.undoes, let quoted = undone[id] else { return L10n.string("Undid an earlier change") }
            return L10n.format("Undid: %@", quoted)
        }
        guard let before = try? CatalogPayload.decode(change.before), let after = try? CatalogPayload.decode(change.after) else {
            return change.summary
        }
        // UX 37: a group made for one project, and the project moved into it, as one line.
        if after.op?.op == CatalogPayload.Op.batch, change.action == .setGroup {
            let read = Reader(before: before, after: after, names: names)
            if let group = read.created(\.groups), let (_, project) = read.changedProject(), project.group == group.key {
                return L10n.format("Moved %@ to %@, a new group", project.name, group.name)
            }
        }
        // The move to groups writes its own sentence for each line: what moved and what that
        // means for the time it shows. So does a line of several changes (an agent's group with
        // its projects, an organisation or an app taken off the list) and a new key, which a
        // sentence rebuilt from one part would hide.
        let ownSentence = [CatalogPayload.Op.batch, CatalogPayload.Op.rekey].contains(after.op?.op ?? "")
        if change.actor == .migration || ownSentence, !change.summary.isEmpty { return change.summary }
        let read = Reader(before: before, after: after, names: names)
        switch change.action {
        case .create:
            if let project = read.created(\.projects) {
                if let group = project.group {
                    return L10n.format("Created %@ in %@", project.name, read.groupName(group))
                }
                return L10n.format("Created %@", project.name)
            }
            if let group = read.created(\.groups) { return L10n.format("Created the group %@", group.name) }
            if let entity = read.created(\.entities) {
                return entity.kind == .organisation
                    ? L10n.format("Added the organisation %@", entity.name)
                    : L10n.format("Added the person %@", entity.name)
            }
        case .rename:
            if let (old, new) = read.renamed(\.projects, name: \.name) { return L10n.format("Renamed “%@” to %@", old, new) }
            if let (old, new) = read.renamed(\.groups, name: \.name) { return L10n.format("Renamed the group “%@” to %@", old, new) }
            if let (old, new) = read.renamed(\.entities, name: \.name) { return L10n.format("Renamed “%@” to %@", old, new) }
        case .merge:
            if let op = after.op, let source = op.source, let target = op.project {
                let sourceName = read.projectBefore(source)?.name
                    ?? MeetingAttribution.companyDomain(ofKey: source) ?? source
                return L10n.format("Merged “%@” into %@", sourceName, read.projectName(target))
            }
        case .setGroup:
            if let (old, new) = read.changedProject() {
                if let group = new.group { return L10n.format("Moved %@ to %@", new.name, read.groupName(group)) }
                return L10n.format("Took %@ out of %@", old.name, old.group.map(read.groupName) ?? L10n.string("its group"))
            }
        case .revive:
            if let (_, new) = read.changedProject() { return L10n.format("Revived %@", new.name) }
        case .archive:
            if let (_, new) = read.changedProject() { return L10n.format("Archived %@", new.name) }
        case .addRule:
            if let rule = read.created(\.rules) {
                return L10n.format("Added a rule for %@: %@", read.targetName(rule.target), ruleLabel(rule))
            }
        case .dropRule:
            if let rule = read.deleted(\.rules) {
                return L10n.format("Removed a rule for %@: %@", read.targetName(rule.target), ruleLabel(rule))
            }
        case .assign:
            if let op = after.op, let project = op.project, let from = op.from, let to = op.to {
                let range = L10n.format(
                    "%@, %@-%@", Format.shortDate(from, timeZone: timeZone, locale: locale),
                    Format.clock(from, timeZone: timeZone, locale: locale), Format.clock(to, timeZone: timeZone, locale: locale)
                )
                if project == ProjectAssignment.noProject {
                    return L10n.format("Took %@ out of its project", range)
                }
                return L10n.format("Filed %@ under %@", range, read.projectName(project))
            }
        case .entityUpdate:
            if let entity = read.deleted(\.entities) { return L10n.format("Forgot %@", entity.name) }
            if let (_, new) = read.changed(\.entities) { return L10n.format("Updated %@", new.name) }
        case .update:
            if let (old, new) = read.changedProject() {
                let was = old.distinctAliases
                let now = new.aliases ?? []
                let added = now.filter { alias in !was.contains { ProjectEntry.fold($0) == ProjectEntry.fold(alias) } }
                let removed = was.filter { alias in !now.contains { ProjectEntry.fold($0) == ProjectEntry.fold(alias) } }
                if added.count == 1, removed.isEmpty { return L10n.format("Added the alias “%@” to %@", added[0], new.name) }
                if removed.count == 1, added.isEmpty { return L10n.format("Removed the alias “%@” from %@", removed[0], new.name) }
                return L10n.format("Updated %@", new.name)
            }
        case .forget, .remove:
            if let project = read.deleted(\.projects) { return L10n.format("Removed %@", project.name) }
        case .undo:
            break
        }
        return change.summary
    }

    /// Reads one line's two payloads.
    private struct Reader {
        let before: CatalogPayload
        let after: CatalogPayload
        let names: Names

        /// The one item of a list that only `after` holds.
        func created<V>(_ list: KeyPath<CatalogPayload, [CatalogPayload.Slot<V>]?>) -> V? {
            let old = before[keyPath: list] ?? []
            return (after[keyPath: list] ?? []).first { slot in
                slot.value != nil && old.first(where: { $0.id == slot.id })?.value == nil
            }?.value
        }

        /// The one item of a list that only `before` holds.
        func deleted<V>(_ list: KeyPath<CatalogPayload, [CatalogPayload.Slot<V>]?>) -> V? {
            let new = after[keyPath: list] ?? []
            return (before[keyPath: list] ?? []).first { slot in
                slot.value != nil && new.first(where: { $0.id == slot.id })?.value == nil
            }?.value
        }

        /// The first item both sides hold, as it was and as it became.
        func changed<V>(_ list: KeyPath<CatalogPayload, [CatalogPayload.Slot<V>]?>) -> (V, V)? {
            for slot in before[keyPath: list] ?? [] {
                guard let old = slot.value,
                      let new = (after[keyPath: list] ?? []).first(where: { $0.id == slot.id })?.value else { continue }
                return (old, new)
            }
            return nil
        }

        func changedProject() -> (ProjectEntry, ProjectEntry)? { changed(\.projects) }

        func renamed<V>(_ list: KeyPath<CatalogPayload, [CatalogPayload.Slot<V>]?>, name: KeyPath<V, String>) -> (String, String)? {
            guard let (old, new) = changed(list), old[keyPath: name] != new[keyPath: name] else { return nil }
            return (old[keyPath: name], new[keyPath: name])
        }

        func projectBefore(_ key: String) -> ProjectEntry? {
            (before.projects ?? []).first { $0.id == key }?.value
        }

        func projectName(_ key: String) -> String {
            (after.projects ?? []).first { $0.id == key }?.value?.name
                ?? projectBefore(key)?.name ?? names.projects[key] ?? key
        }

        func groupName(_ key: String) -> String {
            (after.groups ?? []).first { $0.id == key }?.value?.name ?? names.groups[key] ?? key
        }

        func targetName(_ ref: CatalogRef) -> String {
            switch ref.kind {
            case .project: projectName(ref.key)
            case .group: groupName(ref.key)
            case .entity:
                (after.entities ?? []).first { $0.id == ref.key }?.value?.name
                    ?? (before.entities ?? []).first { $0.id == ref.key }?.value?.name
                    ?? names.entities[ref.key] ?? ref.key
            }
        }
    }
}

/// The word a project row shows for its status.
public extension ProjectStatus {
    var word: String {
        switch self {
        case .active: L10n.string("Active")
        case .cooling: L10n.string("Cooling")
        case .dormant: L10n.string("Dormant")
        case .archived: L10n.string("Archived")
        }
    }
}
