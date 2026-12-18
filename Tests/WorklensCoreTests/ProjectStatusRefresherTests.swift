import Foundation
import Testing
@testable import WorklensCore

// #50: the housekeeping job that recomputes heat and status.

private let utc = TimeZone(identifier: "UTC")!
private let day = "2026-09-09"
private func at(_ hour: Int, _ minute: Int = 0, plusDays: Int = 0) -> Date {
    DayBoundaries.range(day: day, timeZone: utc)!.start
        .addingTimeInterval(Double(plusDays) * 86_400 + Double(hour) * 3600 + Double(minute) * 60)
}

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant: Date
    init(_ instant: Date) { self.instant = instant }
    var now: Date {
        get { lock.withLock { instant } }
        set { lock.withLock { instant = newValue } }
    }
}

private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("worklens-status-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private struct Fixture {
    let dir = tempDir()
    let db: Database
    let taxonomy: TaxonomyStore
    let clock = Clock(at(12))

    init() throws {
        db = try Database.inMemory()
        taxonomy = try TaxonomyStore(dataDir: dir)
        var seeded = taxonomy.current
        seeded.projects = [
            ProjectEntry(key: "acme", name: "Acme Secret"),
            ProjectEntry(key: "beta", name: "Beta Hidden", lastSeen: "2026-06-01"),
        ]
        try taxonomy.save(seeded)
        for minute in 0..<30 {
            let capture = Capture(
                capturedAt: at(9, minute), appName: "Xcode", windowTitle: "Quarterly secret plan",
                intervalSeconds: 60, describeStatus: .described
            )
            try CaptureStore(db).insert(capture)
            try DescriptionStore(db).insert(Description(
                captureId: capture.id, provider: "gemini", model: "test", appKey: "xcode", taskKey: "coding",
                summaryMd: "Edits code.", detailsJson: #"{"project_hint":"Acme Secret"}"#
            ))
        }
    }

    var refresher: ProjectStatusRefresher {
        let clock = clock
        return ProjectStatusRefresher(db: db, taxonomy: taxonomy, settings: .default, timeZone: utc, now: { clock.now })
    }

    func project(_ key: String) -> ProjectEntry? { taxonomy.current.project(key: key) }

    /// Row counts of every table but `app_state` (where the refresh instant goes), so a refresh
    /// that wrote a change-log line, whatever its table is called, shows up as a difference.
    func rowCounts() throws -> [String: Int] {
        Dictionary(
            try db.tableCounts().filter { $0.table != "app_state" }.map { ($0.table, $0.rows) },
            uniquingKeysWith: { first, _ in first }
        )
    }
}

@Suite("Project status refresh (#50)")
struct ProjectStatusRefresherTests {
    @Test("the first pass recomputes and saves once, and is not due again within six hours")
    func savesOnceThenWaits() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        let versionBefore = fixture.taxonomy.current.version
        let rowsBefore = try fixture.rowCounts()
        #expect(!rowsBefore.isEmpty)

        #expect(try fixture.refresher.isDue())
        #expect(try fixture.refresher.refreshIfDue())
        #expect(fixture.project("acme")?.status == .active)
        #expect(fixture.project("acme")?.heat == 1)
        #expect(fixture.project("acme")?.lastSeen == day)
        // Quiet since June: past the dormant days, so archived; its stored day is kept.
        #expect(fixture.project("beta")?.status == .archived)
        #expect(fixture.project("beta")?.lastSeen == "2026-06-01")
        #expect(fixture.taxonomy.current.version == versionBefore + 1)
        #expect(try fixture.rowCounts() == rowsBefore)

        fixture.clock.now = at(17, 59)
        #expect(try !fixture.refresher.isDue())
        #expect(try !fixture.refresher.refreshIfDue())
        #expect(fixture.taxonomy.current.version == versionBefore + 1)
    }

    @Test("a due pass that changes nothing writes nothing")
    func unchangedIsNotSaved() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        try fixture.refresher.refresh()
        let version = fixture.taxonomy.current.version
        let rowsBefore = try fixture.rowCounts()

        fixture.clock.now = at(18)
        #expect(try fixture.refresher.isDue())
        let outcome = try fixture.refresher.refresh()
        #expect(!outcome.saved)
        #expect(outcome.changed == 0)
        #expect(outcome.byStatus == [.active: 1, .archived: 1])
        #expect(fixture.taxonomy.current.version == version)
        #expect(try fixture.rowCounts() == rowsBefore)
    }

    @Test("an edit saved while the activity is read survives the refresh")
    func editDuringRefreshSurvives() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        let taxonomy = fixture.taxonomy
        var refresher = fixture.refresher
        refresher.afterActivityRead = {
            var edited = taxonomy.current
            edited.projects = edited.projectList.map { entry in
                var entry = entry
                if entry.key == "acme" { entry.name = "Acme Renamed" }
                return entry
            }
            edited.projects?.append(ProjectEntry(key: "gamma", name: "Gamma"))
            try taxonomy.save(edited)
        }
        let outcome = try refresher.refresh()
        #expect(outcome.saved)
        #expect(fixture.project("acme")?.name == "Acme Renamed")
        #expect(fixture.project("acme")?.status == .active)
        #expect(fixture.project("gamma") != nil)
        #expect(fixture.project("beta")?.status == .archived)
    }

    @Test("an edit another process wrote to the file is seen before the store reloads it")
    func fileEditFromAnotherProcessSurvives() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        let taxonomy = fixture.taxonomy
        var refresher = fixture.refresher
        refresher.afterActivityRead = {
            var edited = taxonomy.current
            edited.version += 5
            edited.projects?.append(ProjectEntry(key: "gamma", name: "Gamma"))
            try Taxonomy.encoder().encode(edited).write(to: taxonomy.fileURL, options: .atomic)
        }
        try refresher.refresh()
        let saved = try Taxonomy.decode(Data(contentsOf: taxonomy.fileURL))
        #expect(saved.project(key: "gamma") != nil)
        #expect(saved.project(key: "acme")?.status == .active)
    }

    @Test("a new local day is due even within six hours, and heat cools the next day")
    func newDayIsDue() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        fixture.clock.now = at(22)
        try fixture.refresher.refresh()

        fixture.clock.now = at(1, plusDays: 1)
        #expect(try fixture.refresher.isDue())
        #expect(try fixture.refresher.refreshIfDue())
        let heat = try #require(fixture.project("acme")?.heat)
        #expect(heat < 1 && heat > 0.9)
        #expect(fixture.project("acme")?.lastSeen == day)
    }
}
