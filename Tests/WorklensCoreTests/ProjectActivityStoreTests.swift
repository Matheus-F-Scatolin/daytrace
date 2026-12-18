import Foundation
import GRDB
import Testing
@testable import WorklensCore

// #50: the evidence heat is made of, read from descriptions and agent sessions.

private let utc = TimeZone(identifier: "UTC")!
private let dayOne = "2026-09-09"
private let dayTwo = "2026-09-10"
private let dayThree = "2026-09-11"
private func at(_ day: String, _ hour: Int, _ minute: Int = 0) -> Date {
    DayBoundaries.range(day: day, timeZone: utc)!.start.addingTimeInterval(Double(hour) * 3600 + Double(minute) * 60)
}

private let catalog = [
    ProjectEntry(key: "acme", name: "Acme Secret", aliases: ["Acme Old"]),
    ProjectEntry(key: "beta", name: "Beta Hidden"),
    ProjectEntry(key: "gamma", name: "Gamma", rules: ProjectRules(repos: ["me/gamma-tool"])),
]

/// Described frames, one a minute from `hour`, each with `details` as its details JSON.
private func frames(
    _ db: WorklensCore.Database, _ day: String, from hour: Int, _ details: [String?], url: String? = nil,
    title: String = "Quarterly secret plan"
) throws {
    for (offset, json) in details.enumerated() {
        let capture = Capture(
            capturedAt: at(day, hour, offset), appName: "Xcode", windowTitle: title,
            browserUrl: url, intervalSeconds: 60, describeStatus: .described
        )
        try CaptureStore(db).insert(capture)
        try DescriptionStore(db).insert(Description(
            captureId: capture.id, provider: "gemini", model: "test", appKey: "xcode",
            taskKey: "coding", summaryMd: "Edits code.", detailsJson: json
        ))
    }
}

private func hint(_ text: String) -> String { #"{"project_hint":"\#(text)"}"# }
private func key(_ text: String) -> String { #"{"project_key":"\#(text)"}"# }

/// A session in `repo` (or a consult of `parent`) with a prompt at each of `prompts`.
private func session(
    _ db: WorklensCore.Database, _ id: String, repo: String?, parent: String? = nil, prompts: [Date]
) throws {
    try db.writer.write { db in
        try AgentSession(
            id: id, tool: AgentStoreParsers.claudeCode, parentId: parent, startAt: prompts.first,
            endAt: prompts.last, repo: repo
        ).insert(db)
        for (index, prompt) in prompts.enumerated() {
            try AgentPrompt(recordId: "\(id)-\(index)", sessionId: id, at: prompt).insert(db)
        }
    }
}

private func rule(
    _ kind: CatalogRuleKind, _ match: String, _ target: CatalogRef, negative: Bool = false
) -> CatalogRule {
    CatalogRule(
        kind: kind, match: CatalogRuleMatcher.normalized(match, kind: kind) ?? match, target: target,
        negative: negative, createdBy: .user, createdAt: "2026-09-01T00:00:00Z"
    )
}

@Suite("Project activity for heat (#50)")
struct ProjectActivityStoreTests {
    @Test("frames count per catalog project by hint and by key, aliases under the canonical key")
    func framesPerProject() throws {
        let db = try Database.inMemory()
        try frames(db, dayOne, from: 9, [
            hint("Acme Secret"), hint("Acme Secret"), hint("Acme Secret"), key("acme old"),
            key("beta"), key("beta"), hint("Unknown Thing"), nil,
        ])
        try frames(db, dayTwo, from: 9, [hint("Beta Hidden")])
        try frames(db, dayThree, from: 9, [key("acme"), key("acme")])

        let activity = try ProjectActivityStore(db).activity(days: [dayTwo, dayOne], catalog: catalog, timeZone: utc)
        #expect(activity["acme"] == [ProjectDayActivity(day: dayOne, frames: 4, agentSessions: 0)])
        #expect(activity["beta"] == [
            ProjectDayActivity(day: dayOne, frames: 2, agentSessions: 0),
            ProjectDayActivity(day: dayTwo, frames: 1, agentSessions: 0),
        ])
        #expect(activity["gamma"] == nil)
        #expect(Set(activity.keys) == ["acme", "beta"])
        #expect(try ProjectActivityStore(db).activity(days: [dayOne], catalog: [], timeZone: utc).isEmpty)
    }

    @Test("agent sessions count once per day under the repo's project, a consult under its parent")
    func sessionsPerProject() throws {
        let db = try Database.inMemory()
        // Named like the repo: two prompts and a Codex consult are one session.
        try session(db, "s1", repo: "me/acme-secret", prompts: [at(dayOne, 9), at(dayOne, 10), at(dayTwo, 9)])
        try session(db, "s1-consult", repo: nil, parent: "s1", prompts: [at(dayOne, 11)])
        try session(db, "s1b", repo: "me/acme-secret", prompts: [at(dayOne, 15)])
        // A repo rule on the entry, and a catalog rule pointing a second repo at beta.
        try session(db, "s2", repo: "me/gamma-tool", prompts: [at(dayTwo, 14)])
        try session(db, "s3", repo: "Me/Delta", prompts: [at(dayOne, 16)])
        // Nobody's repo, a negative rule, and a day outside the window.
        try session(db, "s4", repo: "me/unknown", prompts: [at(dayOne, 17)])
        try session(db, "s5", repo: "me/never", prompts: [at(dayOne, 18)])
        try session(db, "s6", repo: "me/acme-secret", prompts: [at(dayThree, 9)])

        let rules = [
            CatalogRule(kind: .repo, match: "me/delta", target: .project("beta"), createdBy: .user, createdAt: "2026-09-01T00:00:00Z"),
            CatalogRule(
                kind: .repo, match: "me/never", target: .project("beta"), negative: true, createdBy: .user,
                createdAt: "2026-09-01T00:00:00Z"
            ),
            CatalogRule(kind: .repo, match: "me/unknown", target: .entity("org:acme"), createdBy: .user, createdAt: "2026-09-01T00:00:00Z"),
        ]
        let activity = try ProjectActivityStore(db).activity(
            days: [dayOne, dayTwo], catalog: catalog, rules: rules, timeZone: utc
        )
        #expect(activity["acme"] == [
            ProjectDayActivity(day: dayOne, frames: 0, agentSessions: 2),
            ProjectDayActivity(day: dayTwo, frames: 0, agentSessions: 1),
        ])
        #expect(activity["beta"] == [ProjectDayActivity(day: dayOne, frames: 0, agentSessions: 1)])
        #expect(activity["gamma"] == [ProjectDayActivity(day: dayTwo, frames: 0, agentSessions: 1)])
    }

    @Test("a project the timeline bills through an assignment or a URL rule has evidence")
    func assignmentsAndRules() throws {
        let db = try Database.inMemory()
        let ruled = catalog + [
            ProjectEntry(key: "delta", name: "Delta", rules: ProjectRules(urlPrefixes: ["docs.example.com/delta"])),
        ]
        // No hint anywhere: three frames on a page a URL rule claims, two more under an assignment.
        try frames(db, dayOne, from: 9, [nil, nil, nil], url: "https://docs.example.com/delta/plan")
        try frames(db, dayOne, from: 14, [nil, nil], url: "https://example.org/elsewhere")
        _ = try ProjectAssignmentStore(db).insert(from: at(dayOne, 14), to: at(dayOne, 15), projectKey: "beta")
        // An assignment over a stretch with no frame under it still counts once.
        _ = try ProjectAssignmentStore(db).insert(from: at(dayTwo, 8), to: at(dayTwo, 9), projectKey: "acme")

        let activity = try ProjectActivityStore(db).activity(days: [dayOne, dayTwo], catalog: ruled, timeZone: utc)
        #expect(activity["delta"] == [ProjectDayActivity(day: dayOne, frames: 3, agentSessions: 0)])
        #expect(activity["beta"] == [ProjectDayActivity(day: dayOne, frames: 2, agentSessions: 0)])
        #expect(activity["acme"] == [ProjectDayActivity(day: dayTwo, frames: 1, agentSessions: 0)])
    }

    @Test("a frame named by a hint and a rule for the same project counts once")
    func frameCountsOnce() throws {
        let db = try Database.inMemory()
        let ruled = [ProjectEntry(key: "delta", name: "Delta", rules: ProjectRules(urlPrefixes: ["docs.example.com/delta"]))]
        try frames(db, dayOne, from: 9, [hint("Delta"), hint("Delta")], url: "https://docs.example.com/delta/plan")
        _ = try ProjectAssignmentStore(db).insert(from: at(dayOne, 9), to: at(dayOne, 10), projectKey: "delta")
        let activity = try ProjectActivityStore(db).activity(days: [dayOne], catalog: ruled, timeZone: utc)
        #expect(activity == ["delta": [ProjectDayActivity(day: dayOne, frames: 2, agentSessions: 0)]])
    }

    @Test("a repo credits the project named like it and the one its rule names, and an orphan consult keeps its repo")
    func repoUnionAndOrphanConsult() throws {
        let db = try Database.inMemory()
        let both = [
            ProjectEntry(key: "acme", name: "Acme Secret", rules: ProjectRules(repos: ["me/beta-hidden"])),
            ProjectEntry(key: "beta", name: "Beta Hidden"),
        ]
        try session(db, "s1", repo: "me/beta-hidden", prompts: [at(dayOne, 9)])
        // A consult whose parent session was never stored.
        try session(db, "c1", repo: "me/beta-hidden", parent: "gone", prompts: [at(dayTwo, 9)])
        let activity = try ProjectActivityStore(db).activity(days: [dayOne, dayTwo], catalog: both, timeZone: utc)
        let expected = [
            ProjectDayActivity(day: dayOne, frames: 0, agentSessions: 1),
            ProjectDayActivity(day: dayTwo, frames: 0, agentSessions: 1),
        ]
        #expect(activity["acme"] == expected)
        #expect(activity["beta"] == expected)
    }

    @Test("frames and sessions on the same day land in one row")
    func combined() throws {
        let db = try Database.inMemory()
        try frames(db, dayOne, from: 9, [hint("Gamma"), hint("Gamma")])
        try session(db, "s1", repo: "me/gamma-tool", prompts: [at(dayOne, 12)])
        let activity = try ProjectActivityStore(db).activity(days: [dayOne], catalog: catalog, timeZone: utc)
        #expect(activity == ["gamma": [ProjectDayActivity(day: dayOne, frames: 2, agentSessions: 1)]])
    }

    // #51: heat reads the rows the spans decide from, through the spans' own filters.

    @Test("a frame the model answered none counts nothing through a rule, a resource or its hint")
    func noneBlocksHeat() throws {
        let db = try Database.inMemory()
        let none = #"{"project_none":true,"project_hint":"Acme Secret"}"#
        try frames(db, dayOne, from: 9, [none, none, none], url: "https://github.com/me/gamma/pull/1")
        try frames(db, dayTwo, from: 9, [nil, nil], url: "https://github.com/me/gamma/pull/1")
        let rules = [rule(.title, "quarterly secret plan", .project("acme"))]
        let activity = try ProjectActivityStore(db).activity(
            days: [dayOne, dayTwo], catalog: catalog, rules: rules, timeZone: utc
        )
        #expect(activity["acme"] == [ProjectDayActivity(day: dayTwo, frames: 2, agentSessions: 0)])
        #expect(activity["gamma"] == [ProjectDayActivity(day: dayTwo, frames: 2, agentSessions: 0)])
    }

    @Test("a negative rule takes its target off the frames it matches, beside a positive rule and the model's key")
    func negativeRuleOnFrames() throws {
        let db = try Database.inMemory()
        try frames(db, dayOne, from: 9, [nil, key("acme")], url: "https://acme.example/inbox", title: "Acme newsletter")
        try frames(db, dayOne, from: 10, [nil], url: "https://acme.example/deal")
        let rules = [
            rule(.domain, "acme.example", .project("acme")),
            rule(.title, "acme newsletter", .project("acme"), negative: true),
        ]
        let activity = try ProjectActivityStore(db).activity(days: [dayOne], catalog: catalog, rules: rules, timeZone: utc)
        #expect(activity["acme"] == [ProjectDayActivity(day: dayOne, frames: 1, agentSessions: 0)])
    }

    @Test("a negative stretch rule takes its project off frames, meetings and prompts inside it")
    func negativeStretch() throws {
        let db = try Database.inMemory()
        try frames(db, dayOne, from: 9, [key("acme"), key("acme"), key("acme"), key("acme")])
        try session(db, "s1", repo: "me/acme", prompts: [at(dayOne, 9, 1)])
        try session(db, "s2", repo: "me/acme", prompts: [at(dayOne, 11)])
        let stretch = CatalogRuleMatcher.stretchMatch(from: at(dayOne, 9), to: at(dayOne, 9, 2))
        let rules = [rule(.repo, "me/acme", .project("acme")), rule(.stretch, stretch, .project("acme"), negative: true)]
        let activity = try ProjectActivityStore(db).activity(days: [dayOne], catalog: catalog, rules: rules, timeZone: utc)
        #expect(activity["acme"] == [ProjectDayActivity(day: dayOne, frames: 2, agentSessions: 1)])
    }

    @Test("the curator's assignment never counts a frame a negative rule takes its project off; yours does")
    func assignmentsAndNegatives() throws {
        let db = try Database.inMemory()
        try frames(db, dayOne, from: 9, [nil, nil, nil])
        try frames(db, dayTwo, from: 9, [nil, nil, nil])
        let assignments = ProjectAssignmentStore(db)
        try assignments.insert(
            from: at(dayOne, 9), to: at(dayOne, 9, 3), projectKey: "beta", createdAt: at(dayOne, 8), createdBy: .curator
        )
        try assignments.insert(
            from: at(dayTwo, 9), to: at(dayTwo, 9, 3), projectKey: "beta", createdAt: at(dayTwo, 8), createdBy: .user
        )
        let rules = [rule(.title, "quarterly secret plan", .project("beta"), negative: true)]
        let activity = try ProjectActivityStore(db).activity(
            days: [dayOne, dayTwo], catalog: catalog, rules: rules, timeZone: utc
        )
        #expect(activity["beta"] == [ProjectDayActivity(day: dayTwo, frames: 3, agentSessions: 0)])
    }

    @Test("a negative repo rule keeps sessions off its target; a catalog domain rule on attendees counts")
    func repoNegativesAndMeetingRules() throws {
        let db = try Database.inMemory()
        try session(db, "s1", repo: "me/gamma-tool", prompts: [at(dayOne, 9)])
        let event = ContextEvent(
            id: "m1", source: .calendar, externalId: "m1", startAt: at(dayOne, 10), endAt: at(dayOne, 10, 30),
            title: "Weekly sync",
            participantsJson: ContextEvent.encodeParticipants(["ana@globex.example", "you@halyard.example"]),
            isMeeting: true, rawJson: #"{"attendees":[{"email":"you@halyard.example","self":true}]}"#
        )
        try ContextEventStore(db).upsert(event)
        let rules = [
            rule(.repo, "me/gamma-tool", .project("gamma"), negative: true),
            rule(.domain, "globex.example", .project("beta")),
        ]
        let activity = try ProjectActivityStore(db).activity(
            days: [dayOne], catalog: catalog, rules: rules, tick: 60, now: at(dayTwo, 0), timeZone: utc
        )
        #expect(activity["gamma"] == nil)
        #expect(activity["beta"] == [ProjectDayActivity(day: dayOne, frames: 30, agentSessions: 0)])
    }
}
