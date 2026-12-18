import Foundation

/// Time by group and by activity (#52) for `stats`, `span` and `timeline`, rolled up from the
/// project spans (#51) the rest of the answer already rests on. Keys and minutes only.
extension WorklensMCPTools {
    struct RollupRow: Codable, Sendable, Equatable {
        var key: String
        var name: String
        var minutes: Int
    }

    struct Rollup: Codable, Sendable, Equatable {
        var byGroup: [RollupRow] = []
        var byActivity: [RollupRow] = []
    }

    /// The key time with no group is filed under.
    static let noGroupKey = "none"

    /// Screen and meeting spans by activity, whatever their project: activities run across
    /// projects, so email or chat with no project still counts. By group: a span with a project
    /// under the span's own group, else the project's in the catalog, else `none`; a span with no
    /// project under the group its frames named, and nowhere when they named none (that time is
    /// the `unattributed` row's).
    static func rollup(_ spans: [ProjectSpan], catalog: [ProjectEntry], groups: [ProjectGroup]) -> Rollup {
        var groupSeconds: [String: Double] = [:]
        var activitySeconds: [String: Double] = [:]
        let entries = Dictionary(catalog.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        for span in spans {
            if let activity = span.activity { activitySeconds[activity, default: 0] += span.seconds }
            let group: String?
            if let project = span.project {
                group = span.group ?? ProjectSpans.group(ofKey: project) ?? entries[project]?.group ?? noGroupKey
            } else {
                group = span.group
            }
            if let group { groupSeconds[group, default: 0] += span.seconds }
        }
        func rows(_ seconds: [String: Double], name: (String) -> String) -> [RollupRow] {
            seconds
                .map { RollupRow(key: $0.key, name: name($0.key), minutes: Int(($0.value / 60).rounded())) }
                .filter { $0.minutes > 0 }
                .sorted { ($0.minutes, $1.key) > ($1.minutes, $0.key) }
        }
        let groupNames = Dictionary(groups.map { ($0.key, $0.name) }, uniquingKeysWith: { first, _ in first })
        return Rollup(
            byGroup: rows(groupSeconds) { $0 == noGroupKey ? "No group" : (groupNames[$0] ?? $0) },
            byActivity: rows(activitySeconds) { ActivityVocabulary.activity(key: $0)?.name ?? $0 }
        )
    }

    /// Several days' rollups summed.
    static func rollup(days spans: [[ProjectSpan]], catalog: [ProjectEntry], groups: [ProjectGroup]) -> Rollup {
        rollup(spans.flatMap { $0 }, catalog: catalog, groups: groups)
    }

    /// `base`'s own JSON with `byGroup` and `byActivity` beside its keys.
    struct WithRollup<Base: Encodable>: Encodable {
        var base: Base
        var rollup: Rollup

        enum CodingKeys: String, CodingKey { case byGroup, byActivity }

        func encode(to encoder: Encoder) throws {
            try base.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(rollup.byGroup, forKey: .byGroup)
            try container.encode(rollup.byActivity, forKey: .byActivity)
        }
    }

    /// The days' spans read afresh, for an answer whose own reader dropped them (a week, a range).
    /// A day that cannot be read adds nothing.
    static func spans(
        days: [String], db: Database, taxonomy: TaxonomyStore, timeZone: TimeZone, config: Config
    ) -> [[ProjectSpan]] {
        let service = ProjectSpanService(
            db, timeZone: timeZone, taxonomy: taxonomy, baseIntervals: DayAccounting.BaseIntervals(config: config)
        )
        return days.map { (try? service.spans(day: $0)) ?? [] }
    }

    /// The lines `timeline` appends: where the day's time went by group and by activity.
    static func rollupMarkdown(_ rollup: Rollup) -> String? {
        guard !rollup.byGroup.isEmpty || !rollup.byActivity.isEmpty else { return nil }
        var lines: [String] = []
        if !rollup.byGroup.isEmpty {
            lines.append("## By group")
            lines.append("")
            lines += rollup.byGroup.map { "- \($0.name): \(StatsAggregator.duration($0.minutes))" }
        }
        if !rollup.byActivity.isEmpty {
            if !lines.isEmpty { lines.append("") }
            lines.append("## By activity")
            lines.append("")
            lines += rollup.byActivity.map { "- \($0.name): \(StatsAggregator.duration($0.minutes))" }
        }
        return lines.joined(separator: "\n")
    }

    /// A `by: "project"` timesheet with each row's group and the minutes by group.
    struct GroupedTimesheet: Encodable {
        var base: Timesheet
        var groups: [String: String]
        var byGroup: [RollupRow]

        enum CodingKeys: String, CodingKey { case byGroup, projectGroups }

        func encode(to encoder: Encoder) throws {
            try base.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(byGroup, forKey: .byGroup)
            try container.encode(groups, forKey: .projectGroups)
        }
    }

    static func groupedTimesheet(_ sheet: Timesheet, catalog: [ProjectEntry], groups: [ProjectGroup]) -> GroupedTimesheet {
        let entries = Dictionary(catalog.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let names = Dictionary(groups.map { ($0.key, $0.name) }, uniquingKeysWith: { first, _ in first })
        var rowGroups: [String: String] = [:]
        var minutes: [String: Int] = [:]
        for row in sheet.projects {
            let group = ProjectSpans.group(ofKey: row.key) ?? entries[row.key]?.group ?? noGroupKey
            rowGroups[row.key] = group
            minutes[group, default: 0] += row.minutes
        }
        let byGroup = minutes
            .map { RollupRow(key: $0.key, name: $0.key == noGroupKey ? "No group" : (names[$0.key] ?? $0.key), minutes: $0.value) }
            .filter { $0.minutes > 0 }
            .sorted { ($0.minutes, $1.key) > ($1.minutes, $0.key) }
        return GroupedTimesheet(base: sheet, groups: rowGroups, byGroup: byGroup)
    }
}
