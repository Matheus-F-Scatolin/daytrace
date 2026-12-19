import Foundation

// Heat and status (#50): how warm each project is, and whether it is active, cooling, dormant or
// archived. Pure and deterministic: days are local `YYYY-MM-DD` strings and the distance between
// two of them is counted on the Gregorian calendar, so no time zone or clock is read here.
// `ProjectStatusRefresher` feeds it from the store in housekeeping.

public extension LifecycleSettings {
    /// The PROJECT_* keys. A half-life or a gap factor that is not positive falls back to the
    /// default rather than dividing by zero.
    init(config: Config) {
        let fallback = LifecycleSettings.default
        self.init(
            halfLifeDays: config.projectHeatHalfLifeDays > 0 ? config.projectHeatHalfLifeDays : fallback.halfLifeDays,
            activeHeat: max(0, config.projectActiveHeat),
            activeQuietDays: max(0, config.projectActiveQuietDays),
            coolingQuietDays: max(0, config.projectCoolingQuietDays),
            dormantQuietDays: max(0, config.projectDormantQuietDays),
            recurringGapFactor: config.projectRecurringGapFactor > 0
                ? config.projectRecurringGapFactor : fallback.recurringGapFactor
        )
    }
}

public enum ProjectLifecycle {
    /// Screenshots in one day that count as a full day of work.
    static let framesForFullDay = 30.0
    /// Agent sessions in one day that count as a full day of agent work.
    static let sessionsForFullDay = 4.0
    /// What a full day of agent sessions weighs against a full day of screenshots.
    static let sessionWeight = 0.5
    /// The fewest distinct evidence days that make a rhythm.
    static let rhythmMinimumDays = 3

    // MARK: - Heat

    /// Σ over days up to `today` of `min(1, frames/30) + 0.5 * min(1, agentSessions/4)`, each
    /// weighted `0.5^(daysAgo / halfLife)`. A revival day adds one more full day (weight 1.0).
    /// Rows for the same day are added up first; days after `today` and unreadable days count for
    /// nothing.
    public static func heat(
        activity: [ProjectDayActivity], today: String, settings: LifecycleSettings = .default,
        revivedOn: String? = nil
    ) -> Double {
        guard let now = dayNumber(today) else { return 0 }
        let halfLife = settings.halfLifeDays > 0 ? settings.halfLifeDays : LifecycleSettings.default.halfLifeDays
        func weight(_ day: Int) -> Double { pow(0.5, Double(now - day) / halfLife) }
        var total = 0.0
        for (day, totals) in byDay(activity) where day <= now {
            let frames = min(1, Double(totals.frames) / framesForFullDay)
            let sessions = sessionWeight * min(1, Double(totals.sessions) / sessionsForFullDay)
            total += (frames + sessions) * weight(day)
        }
        if let revived = revivedOn.flatMap(dayNumber), revived <= now {
            total += weight(revived)
        }
        return total
    }

    // MARK: - Quiet

    /// Days since the last day with any evidence (screenshots, agent sessions, or the revival day),
    /// up to `today`. Nil when there is none.
    public static func quiet(activity: [ProjectDayActivity], today: String, revivedOn: String? = nil) -> Int? {
        guard let now = dayNumber(today),
              let last = evidenceDays(activity, revivedOn: revivedOn, upTo: now).last else { return nil }
        return now - last
    }

    /// The last day with any evidence, as `YYYY-MM-DD`; nil when there is none up to `today`.
    public static func lastEvidenceDay(activity: [ProjectDayActivity], today: String, revivedOn: String? = nil) -> String? {
        guard let now = dayNumber(today),
              let last = evidenceDays(activity, revivedOn: revivedOn, upTo: now).last else { return nil }
        return dayString(last)
    }

    // MARK: - Rhythm

    /// Whether a recurring project's rhythm holds: at least three distinct evidence days, and the
    /// current quiet stretch at most `recurringGapFactor` times the median gap between them.
    public static func rhythmHolds(
        activity: [ProjectDayActivity], today: String, settings: LifecycleSettings = .default,
        revivedOn: String? = nil, lastSeen: String? = nil
    ) -> Bool {
        guard let now = dayNumber(today) else { return false }
        let days = evidenceDays(activity, revivedOn: revivedOn, upTo: now)
        guard days.count >= rhythmMinimumDays, let last = days.last else { return false }
        let gaps = zip(days.dropFirst(), days).map { Double($0 - $1) }.sorted()
        let middle = gaps.count / 2
        let usual = gaps.count.isMultiple(of: 2) ? (gaps[middle - 1] + gaps[middle]) / 2 : gaps[middle]
        let stored = lastSeen.flatMap(dayNumber).map { min($0, now) } ?? last
        let quiet = now - max(last, stored)
        return Double(quiet) <= settings.recurringGapFactor * usual
    }

    // MARK: - Status

    /// Where `entry` is in its life on `today`, in this order:
    /// 1. its `endsOn` has passed (strictly before today): archived, whatever the heat;
    /// 2. archived by hand (`archivedOn`) with no evidence on any later day: archived;
    /// 3. recurring and its rhythm holds: active;
    /// 4. never seen (no evidence in `activity`, no revival, no stored `lastSeen`): dormant, so a
    ///    project created today is not archived before its first screenshot;
    /// 5. heat at or above `activeHeat` and quiet for fewer than `activeQuietDays`: active;
    /// 6. quiet for fewer than `coolingQuietDays`: cooling; fewer than `dormantQuietDays`:
    ///    dormant; otherwise archived.
    /// The stored `lastSeen` stands for history older than the `activity` window.
    public static func status(
        for entry: ProjectEntry, activity: [ProjectDayActivity], today: String,
        settings: LifecycleSettings = .default
    ) -> ProjectStatus {
        guard let now = dayNumber(today) else { return entry.status ?? .dormant }
        if let ends = entry.endsOn.flatMap(dayNumber), ends < now { return .archived }

        var days = evidenceDays(activity, revivedOn: entry.revivedOn, upTo: now)
        if let stored = entry.lastSeen.flatMap(dayNumber), stored <= now { days.append(stored) }
        let last = days.max()

        if let archived = entry.archivedOn.flatMap(dayNumber), !days.contains(where: { $0 > archived }) {
            return .archived
        }
        if entry.recurring == true,
           rhythmHolds(activity: activity, today: today, settings: settings, revivedOn: entry.revivedOn, lastSeen: entry.lastSeen) {
            return .active
        }
        guard let last else { return .dormant }
        let quiet = now - last
        let heat = heat(activity: activity, today: today, settings: settings, revivedOn: entry.revivedOn)
        if heat >= settings.activeHeat, quiet < settings.activeQuietDays { return .active }
        if quiet < settings.coolingQuietDays { return .cooling }
        if quiet < settings.dormantQuietDays { return .dormant }
        return .archived
    }

    // MARK: - Recompute

    /// Every project's `status`, `heat` (rounded to three decimals, so an unchanged day writes an
    /// unchanged file) and `lastSeen` (the later of its last screenshot or session day and the
    /// stored one; never the revival day), and
    /// every entity's status from its `lastSeen`: active within `coolingQuietDays`, else dormant.
    /// `activity` is keyed by project key; a project with no entry has no evidence in the window.
    /// Nothing else changes. An unreadable `today` leaves the taxonomy as it is.
    public static func recompute(
        _ taxonomy: Taxonomy, activity: [String: [ProjectDayActivity]], today: String,
        settings: LifecycleSettings = .default
    ) -> Taxonomy {
        guard let now = dayNumber(today) else { return taxonomy }
        var next = taxonomy
        if let projects = taxonomy.projects {
            next.projects = projects.map { entry in
                let rows = activity[entry.key] ?? []
                var updated = entry
                updated.status = status(for: entry, activity: rows, today: today, settings: settings)
                let rawHeat = heat(activity: rows, today: today, settings: settings, revivedOn: entry.revivedOn)
                updated.heat = (rawHeat * 1000).rounded() / 1000
                // Screenshots and sessions only: a revival is read live from `revivedOn`, so
                // undoing one (clearing it, restoring `archivedOn`) archives the project again.
                let evidence = lastEvidenceDay(activity: rows, today: today)
                updated.lastSeen = later(evidence, entry.lastSeen)
                return updated
            }
        }
        if let entities = taxonomy.entities {
            next.entities = entities.map { entity in
                guard let seen = entity.lastSeen.flatMap(dayNumber) else { return entity }
                var updated = entity
                updated.status = now - seen < settings.coolingQuietDays ? .active : .dormant
                return updated
            }
        }
        return next
    }

    // MARK: - Between refreshes

    /// The status every reader shows between two refreshes (#52): Settings, the MCP reads, the
    /// curator's search and work list, and the screenshot model's list. `archive` and `revive`
    /// write `archivedOn` / `revivedOn` at once, but `status` moves only at the next recompute, up
    /// to six hours later, so this lays what the recompute will make of them over the stored one,
    /// in the recompute's own order:
    /// 1. its `endsOn` has passed: archived;
    /// 2. archived by hand with no day seen after it: archived;
    /// 3. revived and not archived since: the warmer of the stored status and what `status(for:)`
    ///    makes of the revival alone (active the day of a fresh revival). The recompute reads the
    ///    same revival plus whatever was seen since, so it never comes out colder than that;
    /// otherwise the stored status, nil when it was never computed. Reads no store.
    public static func effectiveStatus(
        _ entry: ProjectEntry, today: String, settings: LifecycleSettings = .default
    ) -> ProjectStatus? {
        guard let now = dayNumber(today) else { return entry.status }
        if let ends = entry.endsOn.flatMap(dayNumber), ends < now { return .archived }
        if let archived = entry.archivedOn.flatMap(dayNumber) {
            let seen = entry.lastSeen.flatMap(dayNumber)
            if seen.map({ $0 <= archived }) ?? true { return .archived }
        }
        guard entry.archivedOn == nil, let revived = entry.revivedOn.flatMap(dayNumber), revived <= now else {
            return entry.status
        }
        let revival = status(for: entry, activity: [], today: today, settings: settings)
        guard let stored = entry.status else { return revival }
        return warmth(revival) > warmth(stored) ? revival : stored
    }

    /// Active, cooling, dormant, archived: from warmest to coldest.
    private static func warmth(_ status: ProjectStatus) -> Int {
        switch status {
        case .active: 3
        case .cooling: 2
        case .dormant: 1
        case .archived: 0
        }
    }

    // MARK: - The model's list

    /// Whether the screenshot model is offered `entry` on `today`: active and cooling projects as
    /// `effectiveStatus` reads them (a recurring project whose rhythm holds is active; an archive
    /// or a revival counts at once, not at the next refresh), the workplace always, and any project
    /// with no status yet, so a catalog that was never recomputed is offered whole.
    public static func isListed(
        _ entry: ProjectEntry, today: String = currentDay(), settings: LifecycleSettings = .default
    ) -> Bool {
        entry.kind == .house || (effectiveStatus(entry, today: today, settings: settings)?.isListed ?? true)
    }

    /// The listed projects, the workplace first, then in catalog order.
    public static func modelList(
        _ taxonomy: Taxonomy, today: String = currentDay(), settings: LifecycleSettings = .default
    ) -> [ProjectEntry] {
        let listed = taxonomy.projectList.filter { isListed($0, today: today, settings: settings) }
        return listed.filter { $0.kind == .house } + listed.filter { $0.kind != .house }
    }

    /// Today, local, as the readers that take no day of their own read it.
    public static func currentDay() -> String {
        DayBoundaries.dayString(Date())
    }

    // MARK: - Days

    /// The days numbered from 1970-01-01 on the proleptic Gregorian calendar; nil unless the text
    /// is a real `YYYY-MM-DD` date.
    static func dayNumber(_ day: String) -> Int? {
        let parts = day.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let dayOfMonth = Int(parts[2]),
              (1...12).contains(month), (1...daysIn(month: month, year: year)).contains(dayOfMonth)
        else { return nil }
        // Howard Hinnant's days_from_civil.
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let monthIndex = (month + 9) % 12
        let dayOfYear = (153 * monthIndex + 2) / 5 + dayOfMonth - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// The inverse of `dayNumber`.
    static func dayString(_ number: Int) -> String {
        let z = number + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthIndex = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * monthIndex + 2) / 5 + 1
        let month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9
        let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 2: (year.isMultiple(of: 4) && !year.isMultiple(of: 100)) || year.isMultiple(of: 400) ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    /// Frames and sessions per readable day.
    private static func byDay(_ activity: [ProjectDayActivity]) -> [Int: (frames: Int, sessions: Int)] {
        var totals: [Int: (frames: Int, sessions: Int)] = [:]
        for row in activity {
            guard let day = dayNumber(row.day) else { continue }
            let current = totals[day] ?? (0, 0)
            totals[day] = (current.frames + max(0, row.frames), current.sessions + max(0, row.agentSessions))
        }
        return totals
    }

    /// Distinct days up to `now` with screenshots or agent sessions, plus the revival day; sorted.
    private static func evidenceDays(_ activity: [ProjectDayActivity], revivedOn: String?, upTo now: Int) -> [Int] {
        var days = Set(byDay(activity).filter { $0.value.frames > 0 || $0.value.sessions > 0 }.keys)
        if let revived = revivedOn.flatMap(dayNumber) { days.insert(revived) }
        return days.filter { $0 <= now }.sorted()
    }

    /// The later of two days; a day that does not read is ignored.
    private static func later(_ first: String?, _ second: String?) -> String? {
        switch (first.flatMap(dayNumber), second.flatMap(dayNumber)) {
        case let (a?, b?): a >= b ? first : second
        case (_?, nil): first
        case (nil, _?): second
        case (nil, nil): first ?? second
        }
    }
}
