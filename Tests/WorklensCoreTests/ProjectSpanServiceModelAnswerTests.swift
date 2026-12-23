import Foundation
import Testing
@testable import WorklensCore

// #51: d7 answers, catalog rules (#50) and who assigned a stretch, read from the store into the
// spans, `byProject` and the timesheet.

private let utc = TimeZone(identifier: "UTC")!
private let day = "2026-09-09"
private let dayStart = DayBoundaries.range(day: day, timeZone: utc)!.start
private func at(_ hour: Int, _ minute: Int) -> Date {
    dayStart.addingTimeInterval(Double(hour) * 3600 + Double(minute) * 60)
}

private let catalog = [
    ProjectEntry(key: "acme", name: "Acme Secret", group: "work"),
    ProjectEntry(key: "beta", name: "Beta Hidden", domains: ["partner.example"]),
    ProjectEntry(key: "halyard", name: "Halyard", kind: .house, domains: ["halyard.example"]),
]

private func rule(
    _ kind: CatalogRuleKind, _ match: String, _ target: CatalogRef, negative: Bool = false
) -> CatalogRule {
    CatalogRule(
        kind: kind, match: CatalogRuleMatcher.normalized(match, kind: kind) ?? match, target: target,
        negative: negative, createdBy: .user, createdAt: "2026-09-01T00:00:00Z"
    )
}

/// An in-memory store; each frame's `details_json` is written as given, one a minute.
private struct Store {
    let db: Database
    var rules: [CatalogRule] = []

    init() throws { db = try Database.inMemory() }

    func screen(
        from hour: Int, _ minute: Int, details: [String?], title: String = "Quarterly plan", raw: [String?] = []
    ) throws {
        for (offset, json) in details.enumerated() {
            let capture = Capture(
                capturedAt: at(hour, minute + offset), appName: "Xcode", windowTitle: title,
                browserUrl: "https://example.com/private/\(offset)", intervalSeconds: 60,
                describeStatus: .described
            )
            try CaptureStore(db).insert(capture)
            try DescriptionStore(db).insert(Description(
                captureId: capture.id, provider: "gemini", model: "test", appKey: "xcode",
                taskKey: "coding", summaryMd: "Edits code.", detailsJson: json,
                rawJson: offset < raw.count ? raw[offset] : nil
            ))
        }
        try ActivityBlockStore(db).upsert(ActivityBlock(
            day: day, startAt: at(hour, minute), endAt: at(hour, minute + details.count),
            appKey: "xcode", taskKey: "coding", captureCount: details.count, source: .screen
        ))
    }

    func meeting(from hour: Int, _ minute: Int, minutes: Int, participants: [String]) throws {
        let event = ContextEvent(
            id: "c\(hour)\(minute)", source: .calendar, externalId: "c\(hour)\(minute)",
            startAt: at(hour, minute), endAt: at(hour, minute + minutes), title: "Weekly sync",
            participantsJson: ContextEvent.encodeParticipants(participants), isMeeting: true,
            rawJson: #"{"attendees":[{"email":"you@halyard.example","self":true}]}"#
        )
        try ContextEventStore(db).upsert(event)
        try ActivityBlockStore(db).upsert(ActivityBlock(
            day: day, startAt: at(hour, minute), endAt: at(hour, minute + minutes), appKey: "calendar", taskKey: "meeting",
            source: .calendar
        ))
    }

    var stats: StatsService {
        let rules = rules
        return StatsService(
            db, timeZone: utc, projects: { catalog }, now: { at(23, 0) },
            groups: { ProjectGroup.presets }, catalogRules: { rules }
        )
    }

    func spans() throws -> [ProjectSpan] { try #require(try stats.daily(day: day).projectSpans) }
}

@Suite("Project spans over the store: the model's answer and the catalog (#51)")
struct ProjectSpanServiceModelAnswerTests {
    @Test("a d7 project beats a catalog URL rule on the same frame; the rule decides where the model said nothing")
    func modelBeatsCatalogRule() throws {
        var store = try Store()
        store.rules = [rule(.url, "example.com/private", .project("beta"))]
        try store.screen(from: 9, 0, details: [
            #"{"project_key":"acme","group":"work"}"#, #"{"project_key":"acme","group":"work"}"#, nil, nil,
        ])
        let spans = try store.spans()
        #expect(spans.map(\.project) == ["acme", "beta"])
        #expect(spans.map(\.rule) == [.projectKey, .ruleUrlPrefix])
        #expect(spans.first?.overridden == ["beta"])
    }

    @Test("none blocks a catalog rule and the curator's hint on its frame, never a meeting's company")
    func noneBlocksRules() throws {
        var store = try Store()
        store.rules = [rule(.title, "Quarterly plan", .project("beta"))]
        let none = #"{"project_none":true,"project_hint":"Acme Secret"}"#
        try store.screen(from: 9, 0, details: [none, none])
        try store.meeting(from: 10, 0, minutes: 30, participants: ["ana@globex.example", "you@halyard.example"])
        let spans = try store.spans()
        #expect(spans.map(\.project) == [nil, "company:globex.example"])
        #expect(spans.first?.unattributed == .noEvidence)
    }

    @Test("a group and no project is the group's general time in byProject and the timesheet")
    func groupOnly() throws {
        let store = try Store()
        let general = #"{"project_none":true,"project_hint":"some new thing","group":"side","activity":"writing"}"#
        try store.screen(from: 9, 0, details: [general, general, general])
        let spans = try store.spans()
        #expect(spans.map(\.project) == ["group:side"])
        #expect(spans.first?.rule == .group)
        #expect(spans.first?.group == "side")
        #expect(spans.first?.activity == "writing")

        let row = try #require(try store.stats.daily(day: day).byProject.first { $0.key == "group:side" })
        #expect(row.name == "Side projects · general")
        #expect(row.minutes == 3)

        let sheet = try store.stats.timesheet(from: day, to: day)
        let line = try #require(sheet.projects.first { $0.key == "group:side" })
        #expect(line.name == "Side projects · general")
        #expect(line.minutes == 3)
    }

    @Test("a span keeps its project's group, the activity, and also_about without minutes")
    func facetsFromTheStore() throws {
        let store = try Store()
        try store.screen(from: 9, 0, details: [
            #"{"project_key":"acme","group":"side","activity":"reviewing_code","also_about":["entity:organisation-globex"]}"#,
            #"{"project_key":"acme","also_about":["project:beta"]}"#,
            #"{"project_key":"acme"}"#,
        ])
        let span = try #require(try store.spans().first)
        #expect(span.project == "acme")
        #expect(span.group == "work")
        // One frame said reviewing; the other two fall back to their task key, coding.
        #expect(span.activity == "coding")
        #expect(span.alsoAbout == ["entity:organisation-globex", "project:beta"])
        #expect(span.secondsByRule == ["project_key": 180])
    }

    @Test("rows written before d7 read exactly as before")
    func oldRows() throws {
        let store = try Store()
        try store.screen(from: 9, 0, details: [#"{"project_hint":"Beta Hidden"}"#, #"{"project_key":"acme"}"#])
        let spans = try store.spans()
        #expect(spans.map(\.project) == ["beta", "acme"])
        #expect(spans.map(\.rule) == [.projectHint, .projectKey])
        #expect(spans.allSatisfy { $0.alsoAbout == nil })
        #expect(spans.map(\.group) == [nil, "work"])
    }

    @Test("a key written before d7 stays below your rules; a d7 key, by its fields or its prompt version, beats them")
    func preD7KeyBelowRules() throws {
        var store = try Store()
        store.rules = [rule(.url, "example.com/private", .project("beta"))]
        let key = #"{"project_key":"acme"}"#
        try store.screen(
            from: 9, 0,
            details: [key, key, key, #"{"project_key":"acme","activity":"coding"}"#],
            raw: [nil, #"{"prompt_version":"d5","output":{}}"#, #"{"prompt_version":"d7","output":not json"#, nil]
        )
        let spans = try store.spans()
        #expect(spans.map(\.project) == ["beta", "acme"])
        #expect(spans.map(\.rule) == [.ruleUrlPrefix, .projectKey])
        #expect(spans.map(\.seconds) == [120, 120])
        #expect(spans.first?.overridden == ["acme"])
        #expect(spans.last?.overridden == ["beta"])
    }

    @Test("the prompt version is read from the head of raw_json, valid JSON or not")
    func promptVersionFromRawHead() {
        #expect(TimelineFrame.promptVersion(rawHead: #"{"prompt_version":"d7","output":{"#) == "d7")
        #expect(TimelineFrame.promptVersion(rawHead: #"{"prompt_version":"d12","outp"#) == "d12")
        #expect(TimelineFrame.promptVersion(rawHead: #"{"output":{}}"#) == nil)
        #expect(TimelineFrame.promptVersion(rawHead: nil) == nil)
        #expect(TimelineFrame.isD7OrLater("d7") && TimelineFrame.isD7OrLater("d12"))
        #expect(!TimelineFrame.isD7OrLater("d6") && !TimelineFrame.isD7OrLater("v7") && !TimelineFrame.isD7OrLater(nil))
    }

    @Test("of two nested catalog domain rules, a meeting takes the most specific, as a frame does")
    func meetingNestedDomainRules() throws {
        var store = try Store()
        store.rules = [
            rule(.domain, "acme.example", .project("acme")),
            rule(.domain, "eng.acme.example", .project("beta")),
        ]
        try store.meeting(from: 10, 0, minutes: 30, participants: ["ana@eng.acme.example", "you@halyard.example"])
        let spans = try store.spans()
        #expect(spans.map(\.project) == ["beta"])
        #expect(spans.map(\.rule) == [.ruleDomain])
    }

    @Test("your assignment beats the model and a newer curator assignment, whatever its age")
    func userAssignmentWins() throws {
        let store = try Store()
        try store.screen(from: 9, 0, details: Array(repeating: #"{"project_key":"acme"}"#, count: 4))
        let assignments = ProjectAssignmentStore(store.db)
        try assignments.insert(from: at(9, 0), to: at(9, 2), projectKey: "beta", createdAt: at(1, 0), createdBy: .user)
        try assignments.insert(
            from: at(9, 0), to: at(9, 3), projectKey: "halyard", createdAt: at(8, 0), createdBy: .curator
        )
        let spans = try store.spans()
        #expect(spans.map(\.project) == ["beta", "halyard", "acme"])
        #expect(spans.map(\.rule) == [.assignment, .curatorAssignment, .projectKey])
    }

    @Test("a negative rule takes its target out; a negative stretch keeps the curator off that time")
    func negativeRules() throws {
        var store = try Store()
        store.rules = [
            rule(.url, "example.com/private", .project("beta")),
            rule(.title, "Quarterly plan", .project("beta"), negative: true),
        ]
        try store.screen(from: 9, 0, details: [nil, nil])
        #expect(try store.spans().map(\.project) == [nil])
        // The model's answer is taken out the same way.
        try store.screen(from: 11, 0, details: [#"{"project_key":"beta"}"#], title: "Quarterly plan")
        #expect(try store.spans().map(\.project) == [nil, nil])
        try store.screen(from: 12, 0, details: [#"{"project_key":"beta"}"#], title: "Something else")
        #expect(try store.spans().map(\.project) == [nil, nil, "beta"])

        store.rules = [rule(.url, "example.com/private", .project("beta"))]
        #expect(try store.spans().first?.project == "beta")

        let undone = CatalogRuleMatcher.stretchMatch(from: at(9, 0), to: at(9, 1))
        store.rules.append(rule(.stretch, undone, .project("halyard"), negative: true))
        try ProjectAssignmentStore(store.db).insert(
            from: at(9, 0), to: at(9, 2), projectKey: "halyard", createdAt: at(8, 0), createdBy: .curator
        )
        let spans = try store.spans().filter { $0.start < at(10, 0) }
        #expect(spans.map(\.project) == ["beta", "halyard"])
        #expect(spans.map(\.rule) == [.ruleUrlPrefix, .curatorAssignment])
    }

    @Test("the model's group beats a catalog rule on another group; a group rule decides where the model gave none")
    func modelGroupBeatsGroupRule() throws {
        var store = try Store()
        store.rules = [rule(.title, "Quarterly plan", .group("work"))]
        let side = #"{"project_none":true,"group":"side"}"#
        try store.screen(from: 9, 0, details: [side, side, side])
        try store.screen(from: 11, 0, details: [nil, nil, nil])
        let spans = try store.spans()
        #expect(spans.map(\.project) == ["group:side", "group:work"])
        #expect(spans.map(\.rule) == [.group, .group])
    }

    @Test("a longer URL rule on an entity never hides a project's shorter one")
    func entityURLRuleDoesNotPrune() throws {
        var store = try Store()
        store.rules = [
            rule(.url, "example.com/private", .entity("person-bob")),
            rule(.url, "example.com", .project("acme")),
        ]
        try store.screen(from: 9, 0, details: [nil, nil, nil])
        let spans = try store.spans()
        #expect(spans.map(\.project) == ["acme"])
        #expect(spans.map(\.rule) == [.ruleUrlPrefix])
    }

    @Test("a negative domain rule keeps a meeting off its project, by company and by domain rule")
    func negativeDomainRuleOnMeeting() throws {
        var store = try Store()
        try store.meeting(from: 10, 0, minutes: 30, participants: ["ana@partner.example", "you@halyard.example"])
        #expect(try store.spans().map(\.project) == ["beta"])
        store.rules = [rule(.domain, "partner.example", .project("beta"), negative: true)]
        let spans = try store.spans()
        #expect(spans.map(\.project) == [nil])
        #expect(spans.first?.unattributed == .meetingWithoutCompany)
    }

    @Test("one read gives each frame's hint, key and document")
    func dayDetails() throws {
        let store = try Store()
        try store.screen(from: 9, 0, details: [
            #"{"project_hint":"Beta Hidden","project_key":"beta","document":"notes.md"}"#,
            #"{"project_none":true,"project_key":"","document":"plan.md"}"#,
            "not json",
        ])
        let details = try DescriptionStore(store.db).dayDetails(day: day, timeZone: utc)
        #expect(Array(details.projectHints.values) == ["Beta Hidden"])
        #expect(Array(details.projectKeys.values) == ["beta"])
        #expect(details.documents.values.sorted() == ["notes.md", "plan.md"])
        #expect(try DescriptionStore(store.db).dayDetails(day: "2020-01-01", timeZone: utc) == .init())
    }

    @Test("a none row's hint is neither learned nor read as a project name")
    func noneHintIsNotAProject() throws {
        let store = try Store()
        try store.screen(from: 9, 0, details: [
            #"{"project_none":true,"project_hint":"some new thing"}"#, #"{"project_hint":"Beta Hidden"}"#,
        ])
        let descriptions = DescriptionStore(store.db)
        #expect(Array(try descriptions.dayDetails(day: day, timeZone: utc).projectHints.values) == ["Beta Hidden"])
        let observations = try descriptions.projectObservations(day: day, timeZone: utc)
        #expect(observations.values.map(\.hint) == ["Beta Hidden"])
        let frames = try TimelineQueries(store.db).frames(day: day, timeZone: utc)
        let named = TimelineRenderer.projectNames(frames: frames, projects: catalog)
        #expect(Set(named.values.map(\.key)) == ["beta"])
        #expect(named.count == 1)
    }
}
