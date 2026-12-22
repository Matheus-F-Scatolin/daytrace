import Foundation

// Each `CatalogOperation` as an edit of a `CatalogDraft` (#50): pure, so a dry run and the real
// write plan the same change. What it means for `project_assignments` is returned as
// `AssignmentWork` for `CatalogEditor` to run inside its transaction.

/// What an operation does to `project_assignments`.
enum AssignmentWork: Equatable {
    case none
    /// Merge: every row on the first key moves to the second.
    case reassign(from: String, to: String)
    /// Assign: one new row.
    case insert(from: Date, to: Date, project: String)
}

/// An operation, planned: the log line's action and wording, and what undo needs to teach.
struct PlannedChange: Equatable {
    var action: CatalogAction
    var summary: String
    var op: CatalogPayload.Op?
    var assignments: AssignmentWork = .none
    /// Forget: the project no stretch may be filed under by hand, checked against
    /// `project_assignments` inside the transaction.
    var requiresNoStretches: String?
    /// Projects the change takes out of the catalog: `CatalogEditor` refuses while time is filed
    /// under one (#52).
    var removes: [String] = []
}

extension CatalogDraft {
    mutating func apply(_ operation: CatalogOperation, actor: CatalogActor, today: String) throws -> PlannedChange {
        switch operation {
        case let .createProject(entry): try createProject(entry, actor: actor, today: today)
        case let .createGroup(group): try createGroup(group, actor: actor)
        case let .createEntity(entity): try createEntity(entity, actor: actor)
        case let .rename(ref, name): try rename(ref, to: name)
        case let .merge(source, target): try merge(source, into: target)
        case let .rekey(project, key, name): try rekey(project, to: key, name: name)
        case let .setGroup(project, group): try setGroup(project, group: group)
        case let .revive(project): try revive(project, today: today)
        case let .archive(project): try archive(project, today: today)
        case let .addRule(rule): try addRule(rule)
        case let .dropRule(id): try dropRule(id)
        case let .assign(from, to, project): try assign(from: from, to: to, project: project, actor: actor)
        case let .updateEntity(key, patch): try updateEntity(key, patch, actor: actor)
        case let .forgetEntity(key): try forgetEntity(key)
        case let .updateProject(key, patch): try updateProject(key, patch)
        case let .forgetProject(key): try forgetProject(key)
        case let .removeProject(key): try removeProject(key)
        case let .batch(operations, action, summary):
            try batch(operations, action: action, summary: summary, actor: actor, today: today)
        }
    }

    // MARK: Remove and batch (#52)

    private mutating func removeProject(_ key: String) throws -> PlannedChange {
        let index = try projectIndex(key)
        let removed = projects.remove(at: index)
        return PlannedChange(action: .remove, summary: "Took \(removed.name) out of your projects", removes: [key])
    }

    private mutating func batch(
        _ operations: [CatalogOperation], action: CatalogAction, summary: String, actor: CatalogActor, today: String
    ) throws -> PlannedChange {
        var removes: [String] = []
        for operation in operations {
            let planned = try apply(operation, actor: actor, today: today)
            guard planned.assignments == .none else { throw CatalogEditorError.batchMovesTime }
            removes += planned.removes
        }
        // Its summary is its sentence: What changed could only rebuild one part of it.
        return PlannedChange(action: action, summary: summary, op: .init(op: CatalogPayload.Op.batch), removes: removes)
    }

    // MARK: Create

    private mutating func createProject(
        _ proposed: ProjectEntry, actor: CatalogActor, today: String
    ) throws -> PlannedChange {
        var entry = proposed
        entry.name = Self.trimmed(entry.name)
        guard !entry.name.isEmpty else { throw CatalogEditorError.emptyName }
        let key = Self.trimmed(entry.key)
        entry.key = key.isEmpty ? ProjectEntry.fold(entry.name) : key
        let aliases = Self.uniqued((entry.aliases ?? []).map(Self.trimmed).filter {
            !$0.isEmpty && ProjectEntry.fold($0) != ProjectEntry.fold(entry.name)
        })
        entry.aliases = aliases.isEmpty ? nil : aliases
        if projects.contains(where: { $0.key == entry.key }) { throw CatalogEditorError.keyTaken(entry.key) }
        for spelling in entry.spellings + [entry.key] {
            if let owner = projects.first(where: { $0.matches(spelling) }) {
                throw CatalogEditorError.spellingTaken(spelling, owner: owner.key)
            }
        }
        // Undoing a create writes this rule, so the curator does not bring the project back. You
        // adding it yourself is the one thing that lifts it: the rule goes in the same change, so
        // undoing your add puts it back.
        let folded = ProjectEntry.fold(entry.name)
        let neverAgain: (CatalogRule) -> Bool = {
            $0.isNegative && $0.kind == .keyword && $0.target == .project(entry.key) && ProjectEntry.fold($0.match) == folded
        }
        if rules.contains(where: neverAgain) {
            guard actor == .user else { throw CatalogEditorError.negativeRuleBlocks(entry.key) }
            rules.removeAll(where: neverAgain)
        }
        if entry.createdBy == nil { entry.createdBy = actor }
        // A new project has just been seen; without this the next status pass files it as dormant.
        if entry.lastSeen == nil { entry.lastSeen = today }
        var summary = "Created project \(entry.name)"
        if let group = entry.group { summary += " in " + (try place(inGroup: group)) }
        projects.append(entry)
        return PlannedChange(
            action: .create, summary: summary,
            op: .init(op: CatalogPayload.Op.createProject, project: entry.key, name: entry.name)
        )
    }

    private mutating func createGroup(_ proposed: ProjectGroup, actor: CatalogActor) throws -> PlannedChange {
        var group = proposed
        group.name = Self.trimmed(group.name)
        guard !group.name.isEmpty else { throw CatalogEditorError.emptyName }
        let key = Self.trimmed(group.key)
        group.key = key.isEmpty ? ProjectEntry.fold(group.name) : key
        if groups.contains(where: { $0.key == group.key }) { throw CatalogEditorError.keyTaken(group.key) }
        if let owner = groups.first(where: { ProjectEntry.fold($0.name) == ProjectEntry.fold(group.name) }) {
            throw CatalogEditorError.spellingTaken(group.name, owner: owner.key)
        }
        // Only the migration writes the presets; any other group is the actor's own.
        if actor != .migration { group.preset = nil }
        if group.preset != true, group.createdBy == nil { group.createdBy = actor }
        groups.append(group)
        return PlannedChange(action: .create, summary: "Created group \(group.name)")
    }

    private mutating func createEntity(_ proposed: CatalogEntity, actor: CatalogActor) throws -> PlannedChange {
        var entity = proposed
        entity.name = Self.trimmed(entity.name)
        guard !entity.name.isEmpty else { throw CatalogEditorError.emptyName }
        let key = Self.trimmed(entity.key)
        entity.key = key.isEmpty ? CatalogEntity.key(kind: entity.kind, name: entity.name) : key
        entity.spellings = Self.spellings(entity.spellings ?? [], besides: entity.name)
        for spelling in entity.allSpellings where forgotten.contains(ProjectEntry.fold(spelling)) {
            throw CatalogEditorError.forgottenEntity(spelling)
        }
        if entities.contains(where: { $0.key == entity.key }) { throw CatalogEditorError.keyTaken(entity.key) }
        try checkEntitySpellings(entity.allSpellings, kind: entity.kind, besides: nil)
        // Only you write notes, and only your own line is marked as yours.
        if actor != .user {
            entity.notes = nil
            entity.notesPrivate = nil
        }
        if entity.whoToYou == nil {
            entity.whoToYouBy = nil
        } else if actor != .migration || entity.whoToYouBy == nil {
            entity.whoToYouBy = actor
        }
        if entity.createdBy == nil { entity.createdBy = actor }
        entities.append(entity)
        let noun = entity.kind == .organisation ? "organisation" : "person"
        return PlannedChange(action: .create, summary: "Added \(noun) \(entity.name)")
    }

    // MARK: Rename and merge

    private mutating func rename(_ ref: CatalogRef, to name: String) throws -> PlannedChange {
        let name = Self.trimmed(name)
        guard !name.isEmpty else { throw CatalogEditorError.emptyName }
        switch ref.kind {
        case .project:
            let index = try projectIndex(ref.key)
            if let owner = projects.first(where: { $0.key != ref.key && $0.matches(name) }) {
                throw CatalogEditorError.spellingTaken(name, owner: owner.key)
            }
            let old = projects[index].name
            var aliases = (projects[index].aliases ?? []).filter { ProjectEntry.fold($0) != ProjectEntry.fold(name) }
            if ProjectEntry.fold(old) != ProjectEntry.fold(name) { aliases.append(old) }
            projects[index].name = name
            projects[index].aliases = aliases.isEmpty ? nil : aliases
            return PlannedChange(action: .rename, summary: "Renamed \u{201C}\(old)\u{201D} to \(name)")
        case .group:
            let index = try groupIndex(ref.key)
            if let owner = groups.first(where: { $0.key != ref.key && ProjectEntry.fold($0.name) == ProjectEntry.fold(name) }) {
                throw CatalogEditorError.spellingTaken(name, owner: owner.key)
            }
            let old = groups[index].name
            groups[index].name = name
            return PlannedChange(action: .rename, summary: "Renamed group \u{201C}\(old)\u{201D} to \(name)")
        case .entity:
            let index = try entityIndex(ref.key)
            let old = entities[index].name
            try renameEntity(at: index, to: name)
            return PlannedChange(action: .rename, summary: "Renamed \u{201C}\(old)\u{201D} to \(name)")
        }
    }

    /// Folds `source` into `target`, as `ProjectCatalog.merge` does, and also points the catalog
    /// rules and assigned stretches that named the source at the target. Entities' links are left.
    private mutating func merge(_ source: String, into target: String) throws -> PlannedChange {
        guard source != target else { throw CatalogEditorError.cannotMergeIntoItself(source) }
        if neverMerge.contains(where: { $0.covers(source, target) }) {
            throw CatalogEditorError.neverMerge(source, target)
        }
        let targetIndex = try projectIndex(target)
        let op = CatalogPayload.Op(op: CatalogPayload.Op.merge, project: target, source: source)
        guard let sourceIndex = projects.firstIndex(where: { $0.key == source }) else {
            // #318: a `company:<domain>` the learner suggested rather than wrote: its domain
            // becomes the target's, as it would had the entry existed.
            guard let domain = MeetingAttribution.companyDomain(ofKey: source) else {
                throw CatalogEditorError.unknownProject(source)
            }
            let domains = Self.uniquedDomains((projects[targetIndex].domains ?? []) + [domain])
            projects[targetIndex].domains = domains.isEmpty ? nil : domains
            return PlannedChange(
                action: .merge,
                summary: "Merged \u{201C}\(domain)\u{201D} into \(projects[targetIndex].name)", op: op
            )
        }
        // #315: the house mark is never lost to a target that is already something else.
        if projects[sourceIndex].kind == .house, let kind = projects[targetIndex].kind, kind != .house {
            throw CatalogEditorError.mergeWouldDropHouse(source)
        }
        let removed = projects.remove(at: sourceIndex)
        let index = try projectIndex(target)
        let additions = ([removed.key] + removed.spellings).filter { !projects[index].matches($0) }
        projects[index].aliases = (projects[index].aliases ?? []) + Self.uniqued(additions)
        if projects[index].kind == nil { projects[index].kind = removed.kind }
        if projects[index].group == nil { projects[index].group = removed.group }
        let domains = Self.uniquedDomains(
            (projects[index].domains ?? []) + (removed.domains ?? [])
                + (MeetingAttribution.companyDomain(ofKey: removed.key).map { [$0] } ?? [])
        )
        projects[index].domains = domains.isEmpty ? nil : domains
        for kind in [ProjectRuleKind.repo, .urlPrefix] {
            let values = Self.uniqued(kind.values(on: projects[index]) + kind.values(on: removed))
            projects[index] = kind.setting(values, on: projects[index])
        }
        // Rules that named the source name the target; one that would repeat a rule the target
        // already has is dropped.
        var repointed: [CatalogRule] = []
        for rule in rules {
            guard rule.target == .project(source) else {
                repointed.append(rule)
                continue
            }
            var moved = rule
            moved.target = .project(target)
            moved.id = CatalogRule.id(kind: moved.kind, match: moved.match, target: moved.target, negative: moved.isNegative)
            if !rules.contains(where: { $0.id == moved.id }), !repointed.contains(where: { $0.id == moved.id }) {
                repointed.append(moved)
            }
        }
        rules = repointed
        return PlannedChange(
            action: .merge, summary: "Merged \u{201C}\(removed.name)\u{201D} into \(projects[index].name)", op: op,
            assignments: .reassign(from: source, to: target)
        )
    }

    /// Why `key` cannot be a project's key, or nil when it can: it must be what `ProjectEntry.fold`
    /// makes of it, and hold no `:` (a reference's or `company:`'s separator), `/` or `|` (a
    /// never-merge pair's).
    static func keyProblem(_ key: String) -> String? {
        if key.isEmpty { return "it is empty" }
        if ProjectEntry.fold(key) != key { return "a key is lowercase, unaccented, with single spaces" }
        if key.contains(where: { ":/|\\".contains($0) }) { return "a key holds no colon, slash or bar" }
        if key.count > ProjectBar.maximumLength { return "it is too long" }
        return nil
    }

    /// Gives `source` the key `newKey` (and the name `name`, when set), keeping `source` as an
    /// alias so every stored answer that named it still resolves. Rules and never-merge pairs that
    /// named the old key name the new one. Rules and pairs an earlier line left on `newKey` while
    /// no project had it (the never-again rule an undone create or `not_a_project` writes, a stale
    /// pair) are taken out in the same line, so they do not start applying to this project; undo
    /// puts them back. The stretches filed under it move with it (`AssignmentWork.reassign`), and
    /// `CatalogEditor` moves its rule votes and its place on the curator's grouping list in the
    /// same write.
    private mutating func rekey(_ source: String, to proposed: String, name: String?) throws -> PlannedChange {
        let newKey = Self.trimmed(proposed)
        var index = try projectIndex(source)
        if let why = Self.keyProblem(newKey) { throw CatalogEditorError.invalidKey(newKey, why) }
        let oldName = projects[index].name
        if let name, Self.trimmed(name) != oldName {
            _ = try rename(.project(source), to: name)
        }
        guard newKey != source else {
            return PlannedChange(action: .rename, summary: "Renamed \u{201C}\(oldName)\u{201D} to \(projects[index].name)")
        }
        if projects.contains(where: { $0.key == newKey }) { throw CatalogEditorError.keyTaken(newKey) }
        if let owner = projects.first(where: { $0.key != source && $0.matches(newKey) }) {
            throw CatalogEditorError.spellingTaken(newKey, owner: owner.key)
        }
        index = try projectIndex(source)
        projects[index].key = newKey
        if !projects[index].matches(source) { projects[index].aliases = (projects[index].aliases ?? []) + [source] }

        rules.removeAll { $0.target == .project(newKey) }
        neverMerge.removeAll { $0.a == newKey || $0.b == newKey }
        var moved: [CatalogRule] = []
        for rule in rules {
            guard rule.target == .project(source) else {
                moved.append(rule)
                continue
            }
            var rule = rule
            rule.target = .project(newKey)
            rule.id = CatalogRule.id(kind: rule.kind, match: rule.match, target: rule.target, negative: rule.isNegative)
            if !rules.contains(where: { $0.id == rule.id }), !moved.contains(where: { $0.id == rule.id }) { moved.append(rule) }
        }
        rules = moved
        neverMerge = neverMerge.map { pair in
            guard pair.a == source || pair.b == source else { return pair }
            let other = pair.a == source ? pair.b : pair.a
            return NeverMergePair(other, newKey, createdBy: pair.createdBy, createdAt: pair.createdAt)
        }

        let name = projects[index].name
        let summary = name != oldName
            ? "Renamed \u{201C}\(oldName)\u{201D} to \(name) and changed its key to \(newKey); \(source) still finds it"
            : "Changed the key of \(name) to \(newKey); \(source) still finds it"
        return PlannedChange(
            action: .rename, summary: summary,
            op: .init(op: CatalogPayload.Op.rekey, project: newKey, source: source),
            assignments: .reassign(from: source, to: newKey)
        )
    }

    // MARK: Place, archive, revive

    private mutating func setGroup(_ project: String, group: String?) throws -> PlannedChange {
        let index = try projectIndex(project)
        let name = projects[index].name
        guard let group else {
            projects[index].group = nil
            return PlannedChange(action: .setGroup, summary: "Took \(name) out of its group")
        }
        let groupName = try place(inGroup: group)
        projects[index].group = group
        return PlannedChange(action: .setGroup, summary: "Moved \(name) to \(groupName)")
    }

    private mutating func revive(_ project: String, today: String) throws -> PlannedChange {
        let index = try projectIndex(project)
        projects[index].revivedOn = today
        projects[index].archivedOn = nil
        return PlannedChange(action: .revive, summary: "Revived \(projects[index].name)")
    }

    private mutating func archive(_ project: String, today: String) throws -> PlannedChange {
        let index = try projectIndex(project)
        projects[index].archivedOn = today
        return PlannedChange(action: .archive, summary: "Archived \(projects[index].name)")
    }

    /// The group's name. Placing a project in a preset that is off turns it on: that is the
    /// evidence the presets wait for.
    private mutating func place(inGroup key: String) throws -> String {
        let index = try groupIndex(key)
        if !groups[index].enabled, groups[index].preset == true { groups[index].enabled = true }
        return groups[index].name
    }

    // MARK: Rules and stretches

    private mutating func addRule(_ proposed: CatalogRule) throws -> PlannedChange {
        var rule = proposed
        rule.match = Self.trimmed(rule.match)
        guard !rule.match.isEmpty else { throw CatalogEditorError.invalidRule("the match is empty") }
        // Stored normalized, so two spellings of one rule share one id (and validation accepts it).
        let neverAgain = rule.isNegative && rule.kind == .keyword && rule.target.kind == .project
        if let normalized = CatalogRuleMatcher.normalized(rule.match, kind: rule.kind) {
            rule.match = normalized
        } else if neverAgain, !ProjectEntry.fold(rule.match).isEmpty {
            rule.match = ProjectEntry.fold(rule.match)
        } else {
            throw CatalogEditorError.invalidRule("the match is not a usable \(rule.kind.rawValue)")
        }
        if rule.kind == .stretch, !rule.isNegative {
            throw CatalogEditorError.invalidRule("a stretch rule can only say never")
        }
        rule.id = CatalogRule.id(kind: rule.kind, match: rule.match, target: rule.target, negative: rule.isNegative)
        if rules.contains(where: { $0.id == rule.id }) { throw CatalogEditorError.ruleTaken(rule.id) }
        if !rule.isNegative { try requireTarget(rule.target) }
        rules.append(rule)
        return PlannedChange(action: .addRule, summary: "Added " + ruleWording(rule))
    }

    private mutating func dropRule(_ id: String) throws -> PlannedChange {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { throw CatalogEditorError.unknownRule(id) }
        let rule = rules.remove(at: index)
        return PlannedChange(action: .dropRule, summary: "Dropped " + ruleWording(rule))
    }

    /// `ProjectAssignment.noProject` takes the stretch out of every project, and only you can.
    private func assign(from: Date, to: Date, project: String, actor: CatalogActor) throws -> PlannedChange {
        guard from < to else { throw CatalogEditorError.emptyRange }
        let summary = project == ProjectAssignment.noProject && actor == .user
            ? "Took a stretch out of its project"
            : "Filed a stretch under \(projects[try projectIndex(project)].name)"
        return PlannedChange(
            action: .assign, summary: summary,
            op: .init(op: CatalogPayload.Op.assign, project: project, from: from, to: to),
            assignments: .insert(from: from, to: to, project: project)
        )
    }

    // MARK: Updates

    /// A `whoToYou` line you wrote is kept, silently, when anyone else offers one: a curator pass
    /// updates many entities at once and should not fail on yours. Notes are yours alone.
    private mutating func updateEntity(_ key: String, _ patch: CatalogEntityPatch, actor: CatalogActor) throws -> PlannedChange {
        let index = try entityIndex(key)
        if let name = patch.name { try renameEntity(at: index, to: Self.trimmed(name)) }
        var entity = entities[index]
        if let spellings = patch.spellings {
            entity.spellings = Self.spellings(spellings, besides: entity.name)
            for spelling in entity.allSpellings where forgotten.contains(ProjectEntry.fold(spelling)) {
                throw CatalogEditorError.forgottenEntity(spelling)
            }
            try checkEntitySpellings(entity.allSpellings, kind: entity.kind, besides: entity.key)
        }
        if let domains = patch.domains {
            let cleaned = Self.uniquedDomains(domains)
            entity.domains = cleaned.isEmpty ? nil : cleaned
        }
        if let website = patch.website { entity.website = Self.nonEmpty(website) }
        if let emails = patch.emails { entity.emails = Self.list(emails) }
        if let handles = patch.handles { entity.handles = Self.list(handles) }
        if let organisation = patch.organisation { entity.organisation = Self.nonEmpty(organisation) }
        if let role = patch.role { entity.role = Self.nonEmpty(role) }
        if let line = patch.whoToYou, actor == .user || entity.whoToYouBy != .user {
            entity.whoToYou = Self.nonEmpty(line)
            entity.whoToYouBy = entity.whoToYou == nil ? nil : actor
        }
        if actor == .user {
            if let notes = patch.notes { entity.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes }
            if let isPrivate = patch.notesPrivate { entity.notesPrivate = isPrivate ? true : nil }
        }
        entities[index] = entity
        return PlannedChange(action: .entityUpdate, summary: "Updated \(entity.name)")
    }

    /// Takes the entity out, with every catalog rule that points at it, and puts every spelling it
    /// answered to on the do-not-learn list. A person's link to a forgotten organisation is left.
    private mutating func forgetEntity(_ key: String) throws -> PlannedChange {
        let index = try entityIndex(key)
        let entity = entities.remove(at: index)
        rules.removeAll { $0.target == .entity(key) }
        // People keep their own entries; only the link to a forgotten organisation goes.
        for person in entities.indices where entities[person].organisation == key {
            entities[person].organisation = nil
        }
        for spelling in entity.allSpellings {
            let folded = ProjectEntry.fold(spelling)
            if !folded.isEmpty, !forgotten.contains(folded) { forgotten.append(folded) }
        }
        return PlannedChange(action: .entityUpdate, summary: "Forgot \(entity.name)")
    }

    private mutating func updateProject(_ key: String, _ patch: ProjectPatch) throws -> PlannedChange {
        let index = try projectIndex(key)
        if let about = patch.about { projects[index].about = Self.nonEmpty(about) }
        if let recurring = patch.recurring { projects[index].recurring = recurring ? true : nil }
        if let endsOn = patch.endsOn { projects[index].endsOn = Self.nonEmpty(endsOn) }
        if patch.addAliases != nil || patch.removeAliases != nil {
            // Changes, not a whole list: applied to the draft read inside the write lock, so an
            // alias the learner, the curator or an agent added since the caller looked is kept.
            let name = projects[index].name
            let old = projects[index].aliases ?? []
            let dropping = Set((patch.removeAliases ?? []).map(ProjectEntry.fold))
            var aliases = old.filter { !dropping.contains(ProjectEntry.fold($0)) }
            for alias in (patch.addAliases ?? []).map(Self.trimmed) where !alias.isEmpty {
                let folded = ProjectEntry.fold(alias)
                guard folded != ProjectEntry.fold(name), !aliases.contains(where: { ProjectEntry.fold($0) == folded }) else { continue }
                if let owner = projects.first(where: { $0.key != key && $0.matches(alias) }) {
                    throw CatalogEditorError.spellingTaken(alias, owner: owner.key)
                }
                aliases.append(alias)
            }
            projects[index].aliases = aliases.isEmpty ? nil : aliases
            let added = aliases.filter { new in !old.contains { ProjectEntry.fold($0) == ProjectEntry.fold(new) } }
            // An alias stored twice is one alias, and taking it off reads so.
            let removed = ProjectEntry.distinct(old.filter { was in !aliases.contains { ProjectEntry.fold($0) == ProjectEntry.fold(was) } })
            if patch.about == nil, patch.recurring == nil, patch.endsOn == nil, !Self.touchesKindOrRules(patch) {
                if added.count == 1, removed.isEmpty {
                    return PlannedChange(action: .update, summary: "Added the alias \u{201C}\(added[0])\u{201D} to \(name)")
                }
                if removed.count == 1, added.isEmpty {
                    return PlannedChange(action: .update, summary: "Removed the alias \u{201C}\(removed[0])\u{201D} from \(name)")
                }
            }
        }
        if let summary = try updateKindAndRules(index, patch), patch.about == nil, patch.recurring == nil,
           patch.endsOn == nil, patch.addAliases == nil, patch.removeAliases == nil {
            return PlannedChange(action: .update, summary: summary)
        }
        return PlannedChange(action: .update, summary: "Updated \(projects[index].name)")
    }

    private static func touchesKindOrRules(_ patch: ProjectPatch) -> Bool {
        patch.kind != nil || patch.clearKind == true || patch.addRule != nil || patch.removeRule != nil
    }

    /// The kind and rule half of a patch (#52), so `projects kind` and `projects rule` write a line
    /// like every other edit. Refuses a second house, and a rule another project holds, with the
    /// errors `ProjectCatalog` has always given. Returns the line's summary when only one of these
    /// changed.
    private mutating func updateKindAndRules(_ index: Int, _ patch: ProjectPatch) throws -> String? {
        guard Self.touchesKindOrRules(patch) else { return nil }
        let key = projects[index].key
        let name = projects[index].name
        var summaries: [String] = []
        if patch.clearKind == true {
            projects[index].kind = nil
            summaries.append("Took the kind off \(name)")
        } else if let kind = patch.kind {
            if kind == .house, let other = projects.first(where: { $0.kind == .house && $0.key != key }) {
                throw ProjectCatalogError.houseTaken(other.key)
            }
            projects[index].kind = kind
            summaries.append("Marked \(name) as " + Self.word(kind))
        }
        if let rule = patch.addRule {
            let added = try ProjectCatalog.adding(rule.kind, rule.value, to: key, in: projects)
            projects = added.projects
            summaries.append("Added the " + Self.word(rule.kind) + " rule \u{201C}\(added.value)\u{201D} to \(name)")
        }
        if let rule = patch.removeRule {
            let removed = try ProjectCatalog.removing(rule.kind, rule.value, in: projects)
            guard removed.entry.key == key else { throw ProjectCatalogError.unknownRule(rule.kind, removed.value) }
            projects = removed.projects
            summaries.append("Removed the " + Self.word(rule.kind) + " rule \u{201C}\(removed.value)\u{201D} from \(name)")
        }
        return summaries.count == 1 ? summaries[0] : nil
    }

    private static func word(_ kind: ProjectKind) -> String {
        switch kind {
        case .house: "your workplace"
        case .company: "a company"
        case .side: "a side project"
        }
    }

    private static func word(_ kind: ProjectRuleKind) -> String {
        switch kind {
        case .domain: "domain"
        case .repo: "repo"
        case .urlPrefix: "URL prefix"
        }
    }

    /// Takes the project out, with every positive rule that points at it; a negative rule may name
    /// a key that is gone. A `company:<domain>` entry's domain joins `ignored_domains`, so its
    /// meetings stop counting and the learner does not bring it back. `CatalogEditor` refuses it
    /// while stretches are filed under the project by hand.
    private mutating func forgetProject(_ key: String) throws -> PlannedChange {
        let index = try projectIndex(key)
        let entry = projects.remove(at: index)
        rules.removeAll { $0.target == .project(key) && !$0.isNegative }
        if let domain = MeetingAttribution.companyDomain(ofKey: key) {
            let normalized = MeetingAttribution.normalized(domain)
            if !normalized.isEmpty, !ignoredDomains.contains(where: { MeetingAttribution.normalized($0) == normalized }) {
                ignoredDomains.append(normalized)
            }
        }
        return PlannedChange(action: .forget, summary: "Removed project \(entry.name)", requiresNoStretches: key)
    }

    // MARK: Helpers

    private func projectIndex(_ key: String) throws -> Int {
        guard let index = projects.firstIndex(where: { $0.key == key }) else { throw CatalogEditorError.unknownProject(key) }
        return index
    }

    private func groupIndex(_ key: String) throws -> Int {
        guard let index = groups.firstIndex(where: { $0.key == key }) else { throw CatalogEditorError.unknownGroup(key) }
        return index
    }

    private func entityIndex(_ key: String) throws -> Int {
        guard let index = entities.firstIndex(where: { $0.key == key }) else { throw CatalogEditorError.unknownEntity(key) }
        return index
    }

    private func requireTarget(_ ref: CatalogRef) throws {
        switch ref.kind {
        case .project: _ = try projectIndex(ref.key)
        case .entity: _ = try entityIndex(ref.key)
        case .group: _ = try groupIndex(ref.key)
        }
    }

    /// An entity keeps its key when renamed; the old name stays a spelling.
    private mutating func renameEntity(at index: Int, to name: String) throws {
        guard !name.isEmpty else { throw CatalogEditorError.emptyName }
        if forgotten.contains(ProjectEntry.fold(name)) { throw CatalogEditorError.forgottenEntity(name) }
        let entity = entities[index]
        try checkEntitySpellings([name], kind: entity.kind, besides: entity.key)
        var spellings = (entity.spellings ?? []).filter { ProjectEntry.fold($0) != ProjectEntry.fold(name) }
        if ProjectEntry.fold(entity.name) != ProjectEntry.fold(name) { spellings.append(entity.name) }
        entities[index].name = name
        entities[index].spellings = spellings.isEmpty ? nil : spellings
    }

    /// An organisation and a person may share a name; two of the same kind may not.
    private func checkEntitySpellings(_ spellings: [String], kind: EntityKind, besides key: String?) throws {
        for spelling in spellings {
            if let owner = entities.first(where: { $0.key != key && $0.kind == kind && $0.matches(spelling) }) {
                throw CatalogEditorError.spellingTaken(spelling, owner: owner.key)
            }
        }
    }

    private func ruleWording(_ rule: CatalogRule) -> String {
        let kind = switch rule.kind {
        case .url: "URL"
        case .stretch: "time"
        default: rule.kind.rawValue
        }
        return "a \(kind) rule " + (rule.isNegative ? "against " : "for ") + name(of: rule.target)
    }

    private func name(of ref: CatalogRef) -> String {
        switch ref.kind {
        case .project: projects.first { $0.key == ref.key }?.name ?? ref.key
        case .entity: entities.first { $0.key == ref.key }?.name ?? ref.key
        case .group: groups.first { $0.key == ref.key }?.name ?? ref.key
        }
    }

    static func trimmed(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func nonEmpty(_ value: String) -> String? {
        let value = trimmed(value)
        return value.isEmpty ? nil : value
    }

    private static func list(_ values: [String]) -> [String]? {
        var seen: Set<String> = []
        let cleaned = values.map(trimmed).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func spellings(_ values: [String], besides name: String) -> [String]? {
        let cleaned = uniqued(values.map(trimmed).filter { !$0.isEmpty && ProjectEntry.fold($0) != ProjectEntry.fold(name) })
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func uniqued(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert(ProjectEntry.fold($0)).inserted }
    }

    private static func uniquedDomains(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.map(MeetingAttribution.normalized).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
