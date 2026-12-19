import Foundation
import Testing
@testable import WorklensCore

private let today = "2026-03-31"

/// The day `offset` days before `today`.
private func ago(_ offset: Int) -> String {
    ProjectLifecycle.dayString(ProjectLifecycle.dayNumber(today)! - offset)
}

/// A full day of screenshots (30 frames) on each of `daysAgo`.
private func fullDays(_ daysAgo: [Int], frames: Int = 30, sessions: Int = 0) -> [ProjectDayActivity] {
    daysAgo.map { ProjectDayActivity(day: ago($0), frames: frames, agentSessions: sessions) }
}

private func entry(
    _ key: String = "acme", kind: ProjectKind? = nil, status: ProjectStatus? = nil, recurring: Bool? = nil,
    endsOn: String? = nil, archivedOn: String? = nil, revivedOn: String? = nil, lastSeen: String? = nil
) -> ProjectEntry {
    ProjectEntry(
        key: key, name: key.capitalized, kind: kind, status: status, recurring: recurring, endsOn: endsOn,
        archivedOn: archivedOn, revivedOn: revivedOn, lastSeen: lastSeen
    )
}

private func status(_ project: ProjectEntry, _ activity: [ProjectDayActivity], _ settings: LifecycleSettings = .default) -> ProjectStatus {
    ProjectLifecycle.status(for: project, activity: activity, today: today, settings: settings)
}

@Suite("Project heat and status (#50)")
struct ProjectLifecycleTests {
    @Test("days count on the calendar, leap days included, and only real dates read")
    func dayArithmetic() {
        #expect(ProjectLifecycle.dayNumber("1970-01-01") == 0)
        #expect(ProjectLifecycle.dayNumber("2024-03-01")! - ProjectLifecycle.dayNumber("2024-02-28")! == 2)
        #expect(ProjectLifecycle.dayNumber("2026-03-01")! - ProjectLifecycle.dayNumber("2026-02-28")! == 1)
        for day in ["2024-02-29", "1999-12-31", "2026-12-18", "2100-03-01"] {
            #expect(ProjectLifecycle.dayString(ProjectLifecycle.dayNumber(day)!) == day)
        }
        for bad in ["2023-02-29", "2026-13-01", "2026-1-01", "yesterday", "", "2026-04-31"] {
            #expect(ProjectLifecycle.dayNumber(bad) == nil, "\(bad)")
        }
    }

    @Test("heat halves at the half-life, caps each day, and weighs agent sessions at a half")
    func decay() {
        let full = ProjectLifecycle.heat(activity: fullDays([0]), today: today)
        #expect(abs(full - 1) < 1e-9)
        let halfLifeAgo = ProjectLifecycle.heat(activity: fullDays([14]), today: today)
        #expect(abs(halfLifeAgo - 0.5) < 1e-9)
        let twoHalfLives = ProjectLifecycle.heat(activity: fullDays([28]), today: today)
        #expect(abs(twoHalfLives - 0.25) < 1e-9)
        // A shorter half-life from the settings.
        let week = LifecycleSettings(halfLifeDays: 7)
        #expect(abs(ProjectLifecycle.heat(activity: fullDays([7]), today: today, settings: week) - 0.5) < 1e-9)
        // 300 frames are still one day; 15 frames are half of one.
        #expect(abs(ProjectLifecycle.heat(activity: fullDays([0], frames: 300), today: today) - 1) < 1e-9)
        #expect(abs(ProjectLifecycle.heat(activity: fullDays([0], frames: 15), today: today) - 0.5) < 1e-9)
        // Four agent sessions are half a day, eight are still half; two rows for one day add up.
        #expect(abs(ProjectLifecycle.heat(activity: fullDays([0], frames: 0, sessions: 4), today: today) - 0.5) < 1e-9)
        #expect(abs(ProjectLifecycle.heat(activity: fullDays([0], frames: 0, sessions: 8), today: today) - 0.5) < 1e-9)
        let split = fullDays([0], frames: 15) + fullDays([0], frames: 15, sessions: 4)
        #expect(abs(ProjectLifecycle.heat(activity: split, today: today) - 1.5) < 1e-9)
        // A revival day is one more full day; days after today count for nothing.
        #expect(abs(ProjectLifecycle.heat(activity: [], today: today, revivedOn: ago(14)) - 0.5) < 1e-9)
        #expect(ProjectLifecycle.heat(activity: [ProjectDayActivity(day: "2026-04-02", frames: 30, agentSessions: 0)], today: today) == 0)
    }

    @Test("active needs the heat and fewer than 14 quiet days, exactly at the boundaries")
    func activeBoundary() {
        let strict = LifecycleSettings(activeHeat: 1)
        #expect(status(entry(), fullDays([0], frames: 30), strict) == .active)   // heat 1.0 == threshold
        #expect(status(entry(), fullDays([0], frames: 29), strict) == .cooling)  // heat 0.967 < threshold
        // Heat well above 0.6, last seen 13 days ago: active; 14 days ago: cooling.
        #expect(status(entry(), fullDays(Array(13...20))) == .active)
        #expect(status(entry(), fullDays(Array(14...21))) == .cooling)
    }

    @Test("cooling, dormant and archived change over at 21 and 60 quiet days")
    func quietBoundaries() {
        #expect(status(entry(), fullDays([20])) == .cooling)
        #expect(status(entry(), fullDays([21])) == .dormant)
        #expect(status(entry(), fullDays([59])) == .dormant)
        #expect(status(entry(), fullDays([60])) == .archived)
        #expect(ProjectLifecycle.quiet(activity: fullDays([59, 21]), today: today) == 21)
        #expect(ProjectLifecycle.quiet(activity: [], today: today) == nil)
    }

    @Test("a project never seen is dormant, not archived; a stored last day stands for older history")
    func neverSeen() {
        #expect(status(entry(), []) == .dormant)
        #expect(status(entry(lastSeen: ago(5)), []) == .cooling)
        #expect(status(entry(lastSeen: ago(30)), []) == .dormant)
        #expect(status(entry(lastSeen: ago(70)), []) == .archived)
    }

    @Test("archived by hand stays archived until a later day has evidence or a revival")
    func archivedAndRevived() {
        // Seen before the archive day and on it: still archived.
        #expect(status(entry(archivedOn: ago(10)), fullDays([15, 10])) == .archived)
        // Any later evidence revives it, and its heat decides from there.
        #expect(status(entry(archivedOn: ago(10)), fullDays([3])) == .active)
        #expect(status(entry(archivedOn: ago(10)), fullDays([9], frames: 1)) == .cooling)
        // A revival after the archive day counts as a full day of evidence.
        #expect(status(entry(archivedOn: ago(10), revivedOn: ago(5)), []) == .active)
        #expect(status(entry(archivedOn: ago(10), revivedOn: ago(12)), []) == .archived)
        // Revived and then left alone: it cools and goes quiet like anything else.
        #expect(status(entry(revivedOn: ago(25)), []) == .dormant)
    }

    @Test("a recurring weekly project stays active across a 10-day gap and goes stale after 30")
    func recurringRhythm() {
        // Three frames a week: far too little heat to be active on its own.
        let weekly = fullDays([10, 17, 24, 31, 38], frames: 3)
        #expect(status(entry(), weekly) == .cooling)
        #expect(status(entry(recurring: true), weekly) == .active)
        let lapsed = fullDays([30, 37, 44, 51, 58], frames: 3)
        #expect(status(entry(recurring: true), lapsed) == .dormant)
        // Two days are not a rhythm yet.
        #expect(!ProjectLifecycle.rhythmHolds(activity: fullDays([3, 10], frames: 3), today: today))
        // The usual interval is the median gap: one long break does not stretch it.
        let mostlyWeekly = fullDays([10, 17, 24, 31, 80], frames: 3)
        #expect(ProjectLifecycle.rhythmHolds(activity: mostlyWeekly, today: today))
        #expect(!ProjectLifecycle.rhythmHolds(activity: fullDays([11, 18, 25, 32], frames: 3), today: today))
    }

    @Test("an end date that has passed archives, even a hot or recurring project; the day itself does not")
    func endsOn() {
        #expect(status(entry(endsOn: ago(1)), fullDays([0, 1, 2])) == .archived)
        #expect(status(entry(recurring: true, endsOn: ago(1)), fullDays([0, 7, 14, 21])) == .archived)
        #expect(status(entry(endsOn: today), fullDays([0, 1, 2])) == .active)
        #expect(status(entry(endsOn: "2026-06-01"), fullDays([0])) == .active)
    }

    @Test("recompute sets status, rounded heat and the later last day on every project, and entity freshness")
    func recompute() {
        var taxonomy = Taxonomy.seed
        taxonomy.projects = [
            entry("acme"),
            entry("beta", lastSeen: ago(40)),
            entry("gamma", lastSeen: "2026-03-30"),
            entry("delta", status: .active),
        ]
        taxonomy.entities = [
            CatalogEntity(key: "org:acme", kind: .organisation, name: "Acme", lastSeen: ago(20)),
            CatalogEntity(key: "person:ana", kind: .person, name: "Ana", lastSeen: ago(21)),
            CatalogEntity(key: "person:bo", kind: .person, name: "Bo"),
        ]
        let activity = [
            "acme": fullDays([0, 1], frames: 20),
            "gamma": fullDays([5], frames: 30),
        ]
        let next = ProjectLifecycle.recompute(taxonomy, activity: activity, today: today)
        let projects = Dictionary(uniqueKeysWithValues: next.projectList.map { ($0.key, $0) })
        #expect(projects["acme"]?.status == .active)
        #expect(projects["acme"]?.lastSeen == today)
        // 2/3 + 2/3 * 0.5^(1/14) = 1.3009...
        #expect(projects["acme"]?.heat == 1.301)
        #expect(projects["beta"]?.status == .dormant)
        #expect(projects["beta"]?.lastSeen == ago(40))
        #expect(projects["beta"]?.heat == 0)
        // The stored day is later than the window's evidence, so it stays.
        #expect(projects["gamma"]?.lastSeen == "2026-03-30")
        #expect(projects["delta"]?.status == .dormant)
        #expect(projects["delta"]?.lastSeen == nil)
        let entities = Dictionary(uniqueKeysWithValues: next.entityList.map { ($0.key, $0.status) })
        #expect(entities["org:acme"] == .active)
        #expect(entities["person:ana"] == .dormant)
        #expect(entities["person:bo"] == .some(nil))
        // Nothing else moves, and a second pass over the same day changes nothing.
        #expect(next.apps == taxonomy.apps)
        #expect(next.version == taxonomy.version)
        #expect(ProjectLifecycle.recompute(next, activity: activity, today: today) == next)
        // An unreadable day leaves the catalog alone.
        #expect(ProjectLifecycle.recompute(taxonomy, activity: activity, today: "soon") == taxonomy)
    }

    @Test("a revival is not stored as the last day, so undoing it archives the project again")
    func undoRevival() {
        var taxonomy = Taxonomy.seed
        taxonomy.projects = [entry("acme", archivedOn: ago(30), lastSeen: ago(40))]
        // Revived three days ago: archivedOn cleared, revivedOn set, then a refresh.
        taxonomy.projects?[0].archivedOn = nil
        taxonomy.projects?[0].revivedOn = ago(3)
        let revived = ProjectLifecycle.recompute(taxonomy, activity: [:], today: today)
        #expect(revived.projectList[0].status == .active)
        #expect(revived.projectList[0].lastSeen == ago(40))
        // Undo: the revival goes, the archive comes back, and the next refresh agrees.
        var undone = revived
        undone.projects?[0].revivedOn = nil
        undone.projects?[0].archivedOn = ago(30)
        let after = ProjectLifecycle.recompute(undone, activity: [:], today: today)
        #expect(after.projectList[0].status == .archived)
    }

    @Test("the model's list is active and cooling projects, the workplace first and always")
    func modelList() {
        var taxonomy = Taxonomy.seed
        taxonomy.projects = [
            entry("acme", status: .active),
            entry("beta", status: .dormant),
            entry("gamma", status: .cooling),
            entry("house", kind: .house, status: .dormant),
            entry("delta", status: .archived),
            entry("fresh"),
        ]
        #expect(ProjectLifecycle.modelList(taxonomy, today: today).map(\.key) == ["house", "acme", "gamma", "fresh"])
        #expect(!ProjectLifecycle.isListed(entry(status: .archived), today: today))
    }

    @Test("the model's list counts an archive, a revival and an end date at once, before the refresh")
    func modelListBetweenRefreshes() {
        var taxonomy = Taxonomy.seed
        taxonomy.projects = [
            entry("archived", status: .active, archivedOn: today, lastSeen: ago(1)),
            entry("revived", status: .dormant, revivedOn: today, lastSeen: ago(40)),
            entry("ended", status: .active, endsOn: ago(1), lastSeen: ago(1)),
            entry("acme", status: .active),
        ]
        #expect(ProjectLifecycle.modelList(taxonomy, today: today).map(\.key) == ["revived", "acme"])
    }

    @Test("between refreshes the status is what the recompute will give")
    func effectiveStatusMatchesRecompute() {
        let cases = [
            // A fresh revival: one full day of heat, so active, not cooling.
            entry(status: .archived, revivedOn: today, lastSeen: ago(90)),
            entry(status: .dormant, revivedOn: ago(3), lastSeen: ago(60)),
            entry(status: .archived, revivedOn: ago(20), lastSeen: ago(200)),
            entry(revivedOn: today),
            // An end date that passed yesterday archives it, whatever is stored.
            entry(status: .active, endsOn: ago(1), lastSeen: today),
            // Archived by hand with nothing seen since.
            entry(status: .active, archivedOn: today, lastSeen: ago(2)),
        ]
        for item in cases {
            var taxonomy = Taxonomy.seed
            taxonomy.projects = [item]
            let recomputed = ProjectLifecycle.recompute(taxonomy, activity: [:], today: today).projectList[0].status
            #expect(ProjectLifecycle.effectiveStatus(item, today: today) == recomputed, "\(item)")
        }
        #expect(ProjectLifecycle.effectiveStatus(entry(status: .archived, revivedOn: today), today: today) == .active)
        // Nothing hand-set: the stored status, nil when it was never computed.
        #expect(ProjectLifecycle.effectiveStatus(entry(status: .cooling), today: today) == .cooling)
        #expect(ProjectLifecycle.effectiveStatus(entry(), today: today) == nil)
    }

    @Test("the PROJECT_* keys load into the settings, with the issue's defaults")
    func settingsFromConfig() throws {
        let cwd = FileManager.default.temporaryDirectory.appendingPathComponent("worklens-lifecycle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cwd) }
        let defaults = try Config.load(layers: [[:]], cwd: cwd)
        #expect(LifecycleSettings(config: defaults) == .default)
        let tuned = try Config.load(layers: [[
            "PROJECT_HEAT_HALF_LIFE_DAYS": "7", "PROJECT_ACTIVE_HEAT": "0.8", "PROJECT_ACTIVE_QUIET_DAYS": "10",
            "PROJECT_COOLING_QUIET_DAYS": "30", "PROJECT_DORMANT_QUIET_DAYS": "90", "PROJECT_RECURRING_GAP_FACTOR": "2",
        ]], cwd: cwd)
        #expect(LifecycleSettings(config: tuned) == LifecycleSettings(
            halfLifeDays: 7, activeHeat: 0.8, activeQuietDays: 10, coolingQuietDays: 30,
            dormantQuietDays: 90, recurringGapFactor: 2
        ))
        #expect(throws: (any Error).self) { try Config.validate(key: "PROJECT_DORMANT_QUIET_DAYS", value: "0") }
    }
}
