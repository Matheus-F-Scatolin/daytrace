import Foundation
import Testing
@testable import WorklensCore

/// #52: the learner writes through `CatalogEditor`, one change-log line per learned item, so What
/// changed shows it, Undo takes it back, and a line written before it can be undone once it is.
@Suite("Learner writes logged lines (#52)")
struct CatalogLearnerTests {
    private static let utc = TimeZone(identifier: "UTC")!
    private static let now = Date(timeIntervalSince1970: 1_790_000_000)

    private struct Fixture {
        let dir: URL
        let store: TaxonomyStore
        let db: Database
        let catalog: ProjectCatalog
        let editor: CatalogEditor

        func project(_ key: String) -> ProjectEntry? { store.current.project(key: key) }
        func cleanUp() { try? FileManager.default.removeItem(at: dir) }
    }

    private func fixture(_ projects: [ProjectEntry]) throws -> Fixture {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("worklens-learner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try TaxonomyStore(dataDir: dir)
        var taxonomy = store.current
        taxonomy.projects = projects
        try store.save(taxonomy)
        let db = try Database.inMemory()
        return Fixture(
            dir: dir, store: store, db: db, catalog: ProjectCatalog(db: db, taxonomy: store, timeZone: Self.utc),
            editor: CatalogEditor(db: db, taxonomy: store, timeZone: Self.utc, now: { Self.now })
        )
    }

    /// One described screenshot a minute on `day`, each with its hint.
    private func screens(_ db: Database, day: String, hints: [String]) throws {
        let start = try #require(DayBoundaries.range(day: day, timeZone: Self.utc)?.start).addingTimeInterval(9 * 3600)
        for (offset, hint) in hints.enumerated() {
            let capture = Capture(
                capturedAt: start.addingTimeInterval(Double(offset) * 60), appName: "Xcode", windowTitle: "Plan",
                browserUrl: nil, intervalSeconds: 60, describeStatus: .described
            )
            try CaptureStore(db).insert(capture)
            try DescriptionStore(db).insert(Description(
                captureId: capture.id, provider: "gemini", model: "test", appKey: "xcode", taskKey: "coding",
                summaryMd: "Edits code.", detailsJson: #"{"project_hint":"\#(hint)"}"#
            ))
        }
    }

    @Test("a learned alias is a line by Daytrace, and an earlier line can be undone once it is")
    func learnedAliasIsALine() throws {
        let f = try fixture([ProjectEntry(key: "riverbend", name: "Riverbend Capital Group")])
        defer { f.cleanUp() }
        let yours = try f.editor.apply(.updateProject(key: "riverbend", ProjectPatch(about: "A fund you are evaluating")), actor: .user)
        try screens(f.db, day: "2026-09-08", hints: ["Riverbend Capital Group"])
        try screens(f.db, day: "2026-09-09", hints: ["Riverbend Capital"])

        let change = try f.catalog.learn(upTo: "2026-09-09", mode: .aliasesOnly)
        #expect(change.addedAliases == ["riverbend": ["Riverbend Capital"]])
        #expect(f.project("riverbend")?.aliases == ["Riverbend Capital"])
        let lines = try f.editor.changes()
        #expect(lines.count == 2)
        let learned = try #require(lines.first)
        #expect(learned.actor == .learner)
        #expect(learned.action == .update)
        let shown = CatalogChangeLines.lines([learned], names: .init(f.store.current))
        #expect(shown.first?.who == "Daytrace")
        #expect(shown.first?.sentence == "Added the alias \u{201C}Riverbend Capital\u{201D} to Riverbend Capital Group")

        // Your line comes after the learner's in undo order: refused, with a line to undo first.
        #expect(throws: CatalogEditorError.changedSince(yours.id)) { try f.editor.undo(yours.id, actor: .user) }
        try f.editor.undo(learned.id, actor: .user)
        #expect(f.project("riverbend")?.aliases == nil)
        try f.editor.undo(yours.id, actor: .user)
        #expect(f.project("riverbend")?.about == nil)
    }

    @Test("a project learned when you ask is still the learner's; one you undid is not made again, even by you")
    func learnedProjectIsALine() throws {
        let f = try fixture([])
        defer { f.cleanUp() }
        try screens(f.db, day: "2026-09-08", hints: ["Meridian"])
        try screens(f.db, day: "2026-09-09", hints: ["Meridian", "Meridian Lab"])

        let change = try f.catalog.learn(upTo: "2026-09-09", mode: .full, actor: .user)
        #expect(change.addedProjects.map(\.key) == ["meridian"])
        // Learned, even when you asked for the pass: a create by you would lift the never-again rule.
        let created = try #require(try f.editor.changes().first)
        #expect(created.actor == .learner)
        #expect(created.action == .create)
        #expect(f.project("meridian")?.createdBy == .learner)

        try f.editor.undo(created.id, actor: .user)
        #expect(f.project("meridian") == nil)
        let again = try f.catalog.learn(upTo: "2026-09-09", mode: .full)
        #expect(again.isEmpty)
        #expect(f.project("meridian") == nil)
        // `daytrace projects learn --full` learns as you; the project you undid stays undone.
        let byHand = try f.catalog.learn(upTo: "2026-09-09", mode: .full, actor: .user)
        #expect(byHand.isEmpty)
        #expect(f.project("meridian") == nil)
        #expect(f.store.current.catalogRuleList.contains { $0.isNegative && $0.target == .project("meridian") })
    }

    @Test("housekeeping learns as Daytrace")
    func housekeepingIsTheLearner() throws {
        let f = try fixture([ProjectEntry(key: "riverbend", name: "Riverbend Capital Group")])
        defer { f.cleanUp() }
        try screens(f.db, day: "2026-09-08", hints: ["Riverbend Capital Group"])
        try screens(f.db, day: "2026-09-09", hints: ["Riverbend Capital"])
        let morning = try #require(DayBoundaries.range(day: "2026-09-10", timeZone: Self.utc)?.start).addingTimeInterval(9 * 3600)
        let change = try #require(try f.catalog.learnIfDue(now: morning, mode: .aliasesOnly))
        #expect(!change.isEmpty)
        #expect(try f.editor.changes().map(\.actor) == [.learner])
    }
}
