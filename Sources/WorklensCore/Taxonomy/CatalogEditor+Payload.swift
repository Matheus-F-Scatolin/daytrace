import Foundation

// The change log's payloads (#50) and the working copy `CatalogEditor` edits.
//
// A line's `before` and `after` are each one `CatalogPayload`, as compact JSON with sorted keys
// and dates in milliseconds since 1970:
//
//     {
//       "op":          {"op": "merge", "project": "<target key>", "source": "<source key>"},
//       "projects":    [{"id": "<key>", "index": 3, "value": {ProjectEntry}}, ...],
//       "groups":      [{"id": "<key>", "index": 4, "value": {ProjectGroup}}],
//       "entities":    [{"id": "<key>", "index": 0, "value": {CatalogEntity}}],
//       "rules":       [{"id": "<rule id>", "index": 2, "value": {CatalogRule}}],
//       "never_merge": [{"id": "<a>|<b>", "index": 0, "value": {NeverMergePair}}],
//       "forgotten":   [{"id": "<folded spelling>", "index": 5, "value": "<folded spelling>"}],
//       "ignored_domains": [{"id": "<domain>", "index": 1, "value": "<domain>"}],
//       "assignments": [{"id": 17, "row": {ProjectAssignment}}]
//     }
//
// Only touched items appear, the same ids in both halves: an item whose `value` (or `row`) is
// absent did not exist on that side, so a create has no value before and a merged-away project
// has none after. `index` is the item's position in its list on that side, which undo uses to put
// it back where it was. Item values are encoded with their own (camelCase) keys. `op` is in
// `after` only, and only where undo needs it: to teach (merge, create_project and assign), or to
// move what lives outside the catalog back (rekey).

struct CatalogPayload: Codable, Equatable {
    struct Slot<Value: Codable & Equatable>: Codable, Equatable {
        var id: String
        var index: Int?
        var value: Value?
    }

    struct RowSlot: Codable, Equatable {
        var id: Int64
        var row: ProjectAssignment?
    }

    /// What undo needs to write the "never again" record.
    struct Op: Codable, Equatable {
        static let merge = "merge"
        static let createProject = "create_project"
        static let assign = "assign"
        /// A project's new key: undo moves the rule votes and the grouping list back, and keeps
        /// the new key as an alias. `batch`: several changes as one line, whose summary is its
        /// sentence in What changed.
        static let rekey = "rekey"
        static let batch = "batch"

        var op: String
        /// The project created, assigned to, or merged into.
        var project: String?
        /// Merge: the key folded away. Rekey: the old key.
        var source: String?
        /// Create: the project's name.
        var name: String?
        var from: Date?
        var to: Date?
    }

    var op: Op?
    var projects: [Slot<ProjectEntry>]?
    var groups: [Slot<ProjectGroup>]?
    var entities: [Slot<CatalogEntity>]?
    var rules: [Slot<CatalogRule>]?
    var neverMerge: [Slot<NeverMergePair>]?
    var forgotten: [Slot<String>]?
    /// #52: forgetting a `company:<domain>` project adds its domain.
    var ignoredDomains: [Slot<String>]?
    var assignments: [RowSlot]?

    enum CodingKeys: String, CodingKey {
        case op, projects, groups, entities, rules, forgotten, assignments
        case neverMerge = "never_merge"
        case ignoredDomains = "ignored_domains"
    }

    func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    static func decode(_ json: String) throws -> CatalogPayload {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try decoder.decode(CatalogPayload.self, from: Data(json.utf8))
    }

    /// The touched items of each list, as `old` and `new` hold them.
    static func diff(_ old: CatalogDraft, _ new: CatalogDraft) -> (before: CatalogPayload, after: CatalogPayload) {
        var before = CatalogPayload()
        var after = CatalogPayload()
        (before.projects, after.projects) = slots(old.projects, new.projects, id: \.key)
        (before.groups, after.groups) = slots(old.groups, new.groups, id: \.key)
        (before.entities, after.entities) = slots(old.entities, new.entities, id: \.key)
        (before.rules, after.rules) = slots(old.rules, new.rules, id: \.id)
        (before.neverMerge, after.neverMerge) = slots(old.neverMerge, new.neverMerge, id: CatalogDraft.pairID)
        (before.forgotten, after.forgotten) = slots(old.forgotten, new.forgotten, id: { $0 })
        (before.ignoredDomains, after.ignoredDomains) = slots(old.ignoredDomains, new.ignoredDomains, id: { $0 })
        return (before, after)
    }

    /// The rows each side held, by id; `nil` when no row was touched.
    static func rowSlots(ids: [Int64], in rows: [ProjectAssignment]) -> [RowSlot]? {
        guard !ids.isEmpty else { return nil }
        return ids.map { id in RowSlot(id: id, row: rows.first { $0.id == id }) }
    }

    /// Items present on one side only, or whose value differs. Nil when nothing in the list changed.
    private static func slots<Value: Codable & Equatable>(
        _ old: [Value], _ new: [Value], id: (Value) -> String
    ) -> ([Slot<Value>]?, [Slot<Value>]?) {
        let oldByID = indexed(old, id: id)
        let newByID = indexed(new, id: id)
        var order: [String] = []
        var seen: Set<String> = []
        for item in old + new where seen.insert(id(item)).inserted { order.append(id(item)) }
        let touched = order.filter { oldByID[$0]?.value != newByID[$0]?.value }
        guard !touched.isEmpty else { return (nil, nil) }
        return (
            touched.map { Slot(id: $0, index: oldByID[$0]?.index, value: oldByID[$0]?.value) },
            touched.map { Slot(id: $0, index: newByID[$0]?.index, value: newByID[$0]?.value) }
        )
    }

    static func indexed<Value>(_ items: [Value], id: (Value) -> String) -> [String: (index: Int, value: Value)] {
        var result: [String: (index: Int, value: Value)] = [:]
        for (index, item) in items.enumerated() where result[id(item)] == nil {
            result[id(item)] = (index, item)
        }
        return result
    }
}

/// The lists `CatalogEditor` edits, out of a `Taxonomy` and back in.
struct CatalogDraft: Equatable {
    var projects: [ProjectEntry]
    var groups: [ProjectGroup]
    var entities: [CatalogEntity]
    var rules: [CatalogRule]
    var neverMerge: [NeverMergePair]
    var forgotten: [String]
    var ignoredDomains: [String]

    init(_ taxonomy: Taxonomy) {
        projects = taxonomy.projectList
        groups = taxonomy.groupList
        entities = taxonomy.entityList
        rules = taxonomy.catalogRuleList
        neverMerge = taxonomy.neverMergeList
        forgotten = taxonomy.forgottenEntities ?? []
        ignoredDomains = taxonomy.ignoredDomains ?? []
    }

    static func pairID(_ pair: NeverMergePair) -> String { pair.a + "|" + pair.b }

    /// `base` with these lists in it. An empty list is written the way `base` had it when that
    /// was empty too, and as nil otherwise for the lists #50 added, so an undo gives back the
    /// file it found.
    func taxonomy(over base: Taxonomy) -> Taxonomy {
        var result = base
        result.projects = projects.isEmpty && (base.projects?.isEmpty ?? true) ? base.projects : projects
        result.groups = groups
        result.entities = entities.isEmpty ? nil : entities
        result.catalogRules = rules.isEmpty ? nil : rules
        result.neverMerge = neverMerge.isEmpty ? nil : neverMerge
        result.forgottenEntities = forgotten.isEmpty ? nil : forgotten
        // `ignored_domains` predates #50: an empty list stays as `base` had it when that was empty.
        result.ignoredDomains = ignoredDomains.isEmpty
            ? ((base.ignoredDomains?.isEmpty ?? true) ? base.ignoredDomains : nil)
            : ignoredDomains
        return result
    }

    // MARK: Undo

    /// Does every item `after` names still hold that value? Housekeeping's computed fields do not
    /// count: a project's status, heat and last-seen day, an entity's status and seen days, and a
    /// rule's agreed and overruled counts.
    func matches(_ after: CatalogPayload) -> Bool {
        Self.matches(projects, after.projects, id: \.key, normalized: Self.withoutComputed)
            && Self.matches(groups, after.groups, id: \.key, normalized: { $0 })
            && Self.matches(entities, after.entities, id: \.key, normalized: Self.withoutComputed)
            && Self.matches(rules, after.rules, id: \.id, normalized: Self.withoutComputed)
            && Self.matches(neverMerge, after.neverMerge, id: Self.pairID, normalized: { $0 })
            && Self.matches(forgotten, after.forgotten, id: { $0 }, normalized: { $0 })
            && Self.matches(ignoredDomains, after.ignoredDomains, id: { $0 }, normalized: { $0 })
    }

    /// Puts every touched item back as `before` had it, at its old index, keeping the computed
    /// fields the item has now. A preset group the line turned on stays on while a project is still
    /// in it: one placed there since did not touch the group, which was on already.
    mutating func restore(before: CatalogPayload, after: CatalogPayload) {
        projects = Self.restored(projects, before.projects, after.projects, id: \.key) { old, now in
            var value = old
            if let now {
                value.status = now.status
                value.heat = now.heat
                value.lastSeen = now.lastSeen
            }
            return value
        }
        groups = Self.restored(groups, before.groups, after.groups, id: \.key) { old, _ in old }
        let touchedGroups = Set((before.groups ?? []).map(\.id))
        let usedGroups = Set(projects.compactMap(\.group))
        for index in groups.indices where groups[index].preset == true && !groups[index].enabled
            && touchedGroups.contains(groups[index].key) && usedGroups.contains(groups[index].key) {
            groups[index].enabled = true
        }
        entities = Self.restored(entities, before.entities, after.entities, id: \.key) { old, now in
            var value = old
            if let now {
                value.status = now.status
                value.firstSeen = now.firstSeen
                value.lastSeen = now.lastSeen
            }
            return value
        }
        rules = Self.restored(rules, before.rules, after.rules, id: \.id) { old, now in
            var value = old
            if let now {
                value.agreed = now.agreed
                value.disagreed = now.disagreed
            }
            return value
        }
        neverMerge = Self.restored(neverMerge, before.neverMerge, after.neverMerge, id: Self.pairID) { old, _ in old }
        forgotten = Self.restored(forgotten, before.forgotten, after.forgotten, id: { $0 }) { old, _ in old }
        ignoredDomains = Self.restored(ignoredDomains, before.ignoredDomains, after.ignoredDomains, id: { $0 }) { old, _ in old }
    }

    static func withoutComputed(_ entry: ProjectEntry) -> ProjectEntry {
        var value = entry
        value.status = nil
        value.heat = nil
        value.lastSeen = nil
        return value
    }

    static func withoutComputed(_ entity: CatalogEntity) -> CatalogEntity {
        var value = entity
        value.status = nil
        value.firstSeen = nil
        value.lastSeen = nil
        return value
    }

    static func withoutComputed(_ rule: CatalogRule) -> CatalogRule {
        var value = rule
        value.agreed = nil
        value.disagreed = nil
        return value
    }

    private static func matches<Value: Codable & Equatable>(
        _ items: [Value], _ slots: [CatalogPayload.Slot<Value>]?, id: (Value) -> String,
        normalized: (Value) -> Value
    ) -> Bool {
        let byID = CatalogPayload.indexed(items, id: id)
        return (slots ?? []).allSatisfy { slot in
            switch (byID[slot.id]?.value, slot.value) {
            case (nil, nil): true
            case let (now?, expected?): normalized(now) == normalized(expected)
            default: false
            }
        }
    }

    /// Takes out every item either side touched, then puts the `before` ones back in index order,
    /// which rebuilds the old list exactly when nothing else moved since.
    private static func restored<Value: Codable & Equatable>(
        _ items: [Value], _ before: [CatalogPayload.Slot<Value>]?, _ after: [CatalogPayload.Slot<Value>]?,
        id: (Value) -> String, keeping: (Value, Value?) -> Value
    ) -> [Value] {
        let touched = Set((before ?? []).map(\.id) + (after ?? []).map(\.id))
        guard !touched.isEmpty else { return items }
        let current = CatalogPayload.indexed(items, id: id)
        var result = items.filter { !touched.contains(id($0)) }
        let back = (before ?? []).compactMap { slot in slot.value.map { (slot.index ?? Int.max, slot.id, $0) } }
        for (index, key, value) in back.sorted(by: { $0.0 < $1.0 }) {
            result.insert(keeping(value, current[key]?.value), at: min(index, result.count))
        }
        return result
    }
}
