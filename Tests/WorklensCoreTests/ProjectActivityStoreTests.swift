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
private func frames(_ db: WorklensCore.Database, _ day: String, from hour: Int, _ details: [String?]) throws {
    for (offset, json) in details.enumerated() {
        let capture = Capture(
            capturedAt: at(day, hour, offset), appName: "Xcode", windowTitle: "Quarterly secret plan",
            intervalSeconds: 60, describeStatus: .described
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

    @Test("frames and sessions on the same day land in one row")
    func combined() throws {
        let db = try Database.inMemory()
        try frames(db, dayOne, from: 9, [hint("Gamma"), hint("Gamma")])
        try session(db, "s1", repo: "me/gamma-tool", prompts: [at(dayOne, 12)])
        let activity = try ProjectActivityStore(db).activity(days: [dayOne], catalog: catalog, timeZone: utc)
        #expect(activity == ["gamma": [ProjectDayActivity(day: dayOne, frames: 2, agentSessions: 1)]])
    }
}
