import Foundation
import GRDB
import Testing
@testable import WorklensCore

/// #51: the curator: its tools, its bar, its schedule and its guardrails, over a scripted model.
@Suite("Curator")
struct CuratorTests {
    private static let utc = TimeZone(identifier: "UTC")!
    /// Day 4 of the fixture, mid-morning: days 1 to 3 have ended.
    private static let now = day("2026-12-14").addingTimeInterval(10 * 3600)

    private static func day(_ value: String) -> Date { DayBoundaries.range(day: value, timeZone: utc)!.start }

    private struct Fixture {
        let dir: URL
        let store: TaxonomyStore
        let db: WorklensCore.Database
        var taxonomy: Taxonomy { store.current }

        func cleanUp() { try? FileManager.default.removeItem(at: dir) }

        /// One screenshot a minute from `hour:minute` on `day`, for `minutes`.
        func frames(
            _ day: String, hour: Double = 9, minutes: Int, hint: String? = nil, projectKey: String? = nil,
            none: Bool = false, summary: String = "Edits the launch checklist.", status: DescribeStatus = .described,
            title: String = "Secret window title", url: String = "https://secret.example/path", alsoAbout: [String] = [],
            interval: Int = 60, sensitive: Bool = false
        ) throws {
            let start = CuratorTests.day(day).addingTimeInterval(hour * 3600)
            var details: [String: Any] = [:]
            if let hint { details["project_hint"] = hint }
            if let projectKey { details["project_key"] = projectKey }
            if none { details["project_none"] = true }
            if !alsoAbout.isEmpty { details["also_about"] = alsoAbout }
            let json = details.isEmpty ? nil : String(
                decoding: try JSONSerialization.data(withJSONObject: details, options: [.sortedKeys]), as: UTF8.self
            )
            if status == .described {
                try ActivityBlockStore(db).upsert(ActivityBlock(
                    day: day, startAt: start, endAt: start.addingTimeInterval(Double(minutes) * 60), appKey: "textedit",
                    taskKey: "writing", captureCount: minutes, source: .screen
                ))
            }
            for minute in 0..<minutes {
                let capture = Capture(
                    capturedAt: start.addingTimeInterval(Double(minute) * 60), imagePath: "screenshots/x.jpg",
                    appBundleId: "com.apple.TextEdit", appName: "TextEdit", windowTitle: title,
                    browserUrl: url, intervalSeconds: interval, describeStatus: status
                )
                try CaptureStore(db).insert(capture)
                guard status == .described else { continue }
                try DescriptionStore(db).insert(Description(
                    captureId: capture.id, provider: "fake", model: "fake", appKey: "textedit", taskKey: "writing",
                    summaryMd: summary, detailsJson: json, isSensitive: sensitive
                ))
            }
        }

        func runner(
            _ model: (any CuratorModel)?, settings: CuratorRunner.Settings = .init(), now: Date = CuratorTests.now,
            lifecycle: LifecycleSettings = .default
        ) -> CuratorRunner {
            CuratorRunner(
                db: db, taxonomy: store, model: model, settings: settings, timeZone: CuratorTests.utc, tick: 60,
                lifecycle: lifecycle, now: { now }
            )
        }

        func tools(
            days: [String], stretches: [String: (from: Date, to: Date)] = [:], rules: [String: String] = [:],
            dryRun: Bool = false
        ) -> CuratorTools {
            CuratorTools(
                db: db, taxonomy: store, scope: .init(days: days, stretches: stretches, rules: rules, dryRun: dryRun),
                timeZone: CuratorTests.utc, tick: 60, now: { CuratorTests.now }
            )
        }

        func curatorCalls() throws -> Int {
            try db.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM llm_calls WHERE purpose = 'curator'") ?? 0 }
        }
    }

    private func fixture(_ edit: (inout Taxonomy) -> Void = { _ in }) throws -> Fixture {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("worklens-curator-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try TaxonomyStore(dataDir: dir)
        var seeded = store.current
        seeded.projects = [
            ProjectEntry(key: "daytrace", name: "Daytrace", group: ProjectGroup.sideKey, status: .active),
            ProjectEntry(key: "acme", name: "Acme", kind: .house, group: ProjectGroup.workKey, status: .active),
        ]
        seeded.entities = []
        seeded.catalogRules = []
        edit(&seeded)
        try store.save(seeded)
        return Fixture(dir: dir, store: store, db: try WorklensCore.Database.inMemory())
    }

    private func reply(_ calls: [(String, [String: Any])], done: Bool = true) throws -> String {
        let object: [String: Any] = ["calls": calls.map { ["tool": $0.0, "args": $0.1] }, "done": done]
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    // MARK: The project bar

    @Test("the bar refuses a project with no anchor and too little evidence, and a name that is not one")
    func barRefusesCreate() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        // 40 minutes on one day: well under two hours over three days.
        try f.frames("2026-12-13", minutes: 40, hint: "Lighthouse")
        try f.frames("2026-12-13", hour: 11, minutes: 1, projectKey: "acme", url: "https://github.com/me/lighthouse/pull/3")
        let tools = f.tools(days: ["2026-12-13"])

        let refused = try tools.run(CuratorCall(.createProject, CuratorArgs(name: "Lighthouse")))
        #expect(!refused.ok)
        #expect(refused.text.contains("below the bar"))
        #expect(f.taxonomy.projectList.count == 2)

        // A name that does not stand on its own is refused even with an anchor.
        for name in ["Untitled document", "Slack", "notes.pdf", "github.com", "Work"] {
            let result = try tools.run(CuratorCall(.createProject, CuratorArgs(name: name, repo: "me/lighthouse")))
            #expect(!result.ok, "\(name): \(result.text)")
        }

        // An anchor clears the bar.
        let anchored = try tools.run(CuratorCall(.createProject, CuratorArgs(name: "Lighthouse", repo: "me/lighthouse")))
        #expect(anchored.ok, "\(anchored.text)")
        let created = try #require(f.taxonomy.projectList.first { $0.key == "lighthouse" })
        #expect(created.createdBy == .curator)
        #expect(created.rules?.repos == ["me/lighthouse"])
        #expect(try CatalogChangeStore(f.db).recent(limit: 5).first?.actor == .curator)
    }

    @Test("about two hours over three different days clears the bar without an anchor")
    func evidenceClearsBar() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        for day in ["2026-12-11", "2026-12-12", "2026-12-13"] {
            try f.frames(day, minutes: 41, hint: "Harbor deck")
        }
        let tools = f.tools(days: ["2026-12-13"])
        let tally = try tools.barTally(for: ["Harbor deck"])
        #expect(tally.days.count == 3)
        #expect(ProjectBar.evidenceSuffices(tally))
        let result = try tools.run(CuratorCall(.createProject, CuratorArgs(name: "Harbor deck")))
        #expect(result.ok)

        // Two days are not enough, however many minutes.
        #expect(!ProjectBar.evidenceSuffices(CuratorEvidence.Tally(minutes: 600, days: ["a", "b"])))
    }

    // MARK: Merge

    @Test("a never-merge pair refuses the merge, and the refusal comes back to the model")
    func neverMergeRefused() throws {
        let f = try fixture { taxonomy in
            taxonomy.projects?.append(ProjectEntry(key: "daytrace app", name: "Daytrace app", status: .active))
            taxonomy.neverMerge = [NeverMergePair("daytrace", "daytrace app", createdBy: .user, createdAt: "2026-12-01T00:00:00Z")]
        }
        defer { f.cleanUp() }
        let result = try f.tools(days: ["2026-12-13"]).run(
            CuratorCall(.merge, CuratorArgs(project: "daytrace app", into: "daytrace"))
        )
        #expect(!result.ok)
        #expect(result.text.contains("never merged"))
        #expect(f.taxonomy.projectList.count == 3)
        #expect(try CatalogChangeStore(f.db).recent(limit: 5).isEmpty)
        // And the pair is not offered as a duplicate.
        #expect(CuratorWorkList.nearDuplicates(f.taxonomy.projectList, neverMerge: f.taxonomy.neverMergeList).isEmpty)
    }

    // MARK: Schedule

    @Test("catch-up curates three missed days in order, one call each, each in the ledger")
    func catchUpInOrder() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try AppStateStore(f.db).set(CuratorRunner.lastCuratedKey, "2026-12-10")
        for day in ["2026-12-11", "2026-12-12", "2026-12-13"] {
            try f.frames(day, minutes: 20, none: true)
        }
        let model = FakeCuratorModel()
        let outcome = try await f.runner(model).runIfDue()

        #expect(outcome.daysCurated == ["2026-12-11", "2026-12-12", "2026-12-13"])
        #expect(outcome.waitingOn == nil)
        let curated = model.requests.map { request in
            request.userPrompt.components(separatedBy: "\n").first ?? ""
        }
        #expect(curated == [
            "Days being curated: 2026-12-11", "Days being curated: 2026-12-12", "Days being curated: 2026-12-13",
        ])
        #expect(try AppStateStore(f.db).get(CuratorRunner.lastCuratedKey) == "2026-12-13")
        #expect(try f.curatorCalls() == 3)
        // Today had nothing to look at, so the light pass made no call; it is stamped all the same.
        #expect(outcome.lightPass)

        // A second pass the same morning has nothing left to do.
        let again = try await f.runner(model).runIfDue()
        #expect(again.daysCurated.isEmpty)
        #expect(!again.lightPass)
        #expect(model.requests.count == 3)
    }

    @Test("catch-up stops at the first day still being described, and picks it up later")
    func catchUpStopsAtPendingDay() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try AppStateStore(f.db).set(CuratorRunner.lastCuratedKey, "2026-12-10")
        try f.frames("2026-12-11", minutes: 20, none: true)
        try f.frames("2026-12-12", minutes: 20, none: true)
        try f.frames("2026-12-12", hour: 15, minutes: 1, status: .pending)
        try f.frames("2026-12-13", minutes: 20, none: true)
        let model = FakeCuratorModel()

        let outcome = try await f.runner(model).runIfDue()
        #expect(outcome.daysCurated == ["2026-12-11"])
        #expect(outcome.waitingOn == "2026-12-12")
        #expect(!outcome.lightPass)
        #expect(try AppStateStore(f.db).get(CuratorRunner.lastCuratedKey) == "2026-12-11")
        #expect(model.requests.count == 1)
    }

    @Test("a first run curates yesterday only")
    func firstRunIsYesterday() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        #expect(try f.runner(FakeCuratorModel()).dueDays() == ["2026-12-13"])
    }

    // MARK: Plans

    @Test("no curator without a Claude or ChatGPT plan: no call, no write, no state; the learner creates nothing")
    func noCuratorWithoutPlan() async throws {
        var gemini = Config.defaults()
        gemini.geminiAPIKey = "test-key"
        gemini.summaryProviders = [.gemini]
        #expect(!CuratorModels.canRun(gemini))
        #expect(CuratorModels.make(config: gemini) == nil)
        #expect(ProjectCatalog.learnMode(gemini) == .aliasesOnly)

        var claude = Config.defaults()
        claude.summaryProviders = [.claude, .gemini]
        #expect(CuratorModels.canRun(claude))
        #expect(CuratorModels.make(config: claude)?.provider == "claude")
        #expect(ProjectCatalog.learnMode(claude) == nil)
        var codex = Config.defaults()
        codex.summaryProviders = [.codex]
        #expect(CuratorModels.make(config: codex)?.provider == "codex")

        let f = try fixture { taxonomy in
            taxonomy.catalogRules = [CatalogRule(
                kind: .keyword, match: "harbor", target: .project("acme"), createdBy: .curator,
                createdAt: "2026-12-01T00:00:00Z"
            )]
        }
        defer { f.cleanUp() }
        for _ in 0..<20 { try RuleVoteStore(f.db).record(ruleID: f.taxonomy.catalogRuleList[0].id, day: "2026-12-12", agreed: false) }
        try f.frames("2026-12-13", minutes: 20, none: true)
        let runner = CuratorRunner(db: f.db, taxonomy: f.store, config: gemini, timeZone: Self.utc, now: { Self.now })
        #expect(!runner.canRun)
        let outcome = try await runner.runIfDue()
        #expect(!outcome.ran)
        #expect(try f.curatorCalls() == 0)
        #expect(try AppStateStore(f.db).get(CuratorRunner.lastCuratedKey) == nil)
        #expect(f.taxonomy.catalogRuleList.count == 1)
    }

    @Test("without a plan the learner adds spellings but no project")
    func learnerAliasesOnly() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try f.frames("2026-12-12", minutes: 3, hint: "Lighthouse")
        try f.frames("2026-12-13", minutes: 3, hint: "Lighthouse")
        let catalog = ProjectCatalog(db: f.db, taxonomy: f.store, timeZone: Self.utc)
        #expect(try catalog.preview(upTo: "2026-12-13").addedProjects.map(\.key) == ["lighthouse"])
        let aliasesOnly = try catalog.preview(upTo: "2026-12-13", mode: .aliasesOnly)
        #expect(aliasesOnly.addedProjects.isEmpty)
        #expect(aliasesOnly.suggestedMerges.isEmpty)
    }

    // MARK: Rules

    @Test("a rule the describer overruled is dropped by the runner, logged, and its votes cleared")
    func overruledRuleDropped() async throws {
        let rule = CatalogRule(
            kind: .title, match: "harbor", target: .project("acme"), createdBy: .curator, createdAt: "2026-12-01T00:00:00Z"
        )
        let kept = CatalogRule(
            kind: .keyword, match: "daytrace", target: .project("daytrace"), createdBy: .curator,
            createdAt: "2026-12-01T00:00:00Z"
        )
        let f = try fixture { $0.catalogRules = [rule, kept] }
        defer { f.cleanUp() }
        let votes = RuleVoteStore(f.db)
        for index in 0..<14 { try votes.record(ruleID: rule.id, day: "2026-12-12", agreed: index < 2) }
        for _ in 0..<14 { try votes.record(ruleID: kept.id, day: "2026-12-12", agreed: true) }

        let model = FakeCuratorModel()
        let outcome = try await f.runner(model).curate(days: ["2026-12-13"])
        #expect(outcome.rulesDropped == 1)
        #expect(f.taxonomy.catalogRuleList.map(\.id) == [kept.id])
        let line = try #require(try CatalogChangeStore(f.db).recent(limit: 5).first)
        #expect(line.action == .dropRule)
        #expect(line.actor == .curator)
        #expect(try votes.totals()[rule.id] == nil)
        #expect(try votes.totals()[kept.id]?.agreed == 14)
        // No work left for the model, so no call was made for it.
        #expect(model.requests.isEmpty)
    }

    @Test("a rule you wrote stays however often the describer overrules it")
    func yourOverruledRuleStays() async throws {
        let rule = CatalogRule(
            kind: .title, match: "harbor", target: .project("acme"), createdBy: .user, createdAt: "2026-12-01T00:00:00Z"
        )
        let f = try fixture { $0.catalogRules = [rule] }
        defer { f.cleanUp() }
        let votes = RuleVoteStore(f.db)
        for _ in 0..<20 { try votes.record(ruleID: rule.id, day: "2026-12-12", agreed: false) }
        let outcome = try await f.runner(FakeCuratorModel()).curate(days: ["2026-12-13"])
        #expect(outcome.rulesDropped == 0)
        #expect(f.taxonomy.catalogRuleList.map(\.id) == [rule.id])
    }

    // MARK: Guardrails

    @Test("the write cap stops a run, and a dry run plans every write and saves nothing")
    func writeCapAndDryRun() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try f.frames("2026-12-13", minutes: 20, none: true)
        for repo in ["lighthouse", "harbor", "beacon"] {
            try f.frames("2026-12-13", hour: 12, minutes: 1, projectKey: "acme", title: "me/\(repo) - zsh")
        }
        let creates = try reply([
            ("create_project", ["name": "Lighthouse", "repo": "me/lighthouse"]),
            ("create_project", ["name": "Harbor", "repo": "me/harbor"]),
            ("create_project", ["name": "Beacon", "repo": "me/beacon"]),
        ], done: false)

        let capped = try await f.runner(FakeCuratorModel(replies: [creates]), settings: .init(writeCap: 2))
            .curate(days: ["2026-12-13"])
        #expect(capped.writes == 2)
        #expect(capped.capReached)
        #expect(capped.refused == 1)
        #expect(capped.rounds == 1)
        #expect(Set(f.taxonomy.projectList.map(\.key)).isSuperset(of: ["lighthouse", "harbor"]))
        #expect(!f.taxonomy.projectList.contains { $0.key == "beacon" })

        let g = try fixture()
        defer { g.cleanUp() }
        try g.frames("2026-12-13", minutes: 20, none: true)
        for repo in ["lighthouse", "harbor", "beacon"] {
            try g.frames("2026-12-13", hour: 12, minutes: 1, projectKey: "acme", title: "me/\(repo) - zsh")
        }
        let model = FakeCuratorModel(replies: [creates])
        let before = g.taxonomy
        let dry = try await g.runner(model, settings: .init(dryRun: true)).runIfDue()
        #expect(dry.writes == 3)
        #expect(dry.runs.flatMap(\.changes).allSatisfy { $0.id == 0 })
        #expect(g.taxonomy.projectList == before.projectList)
        #expect(try CatalogChangeStore(g.db).recent(limit: 5).isEmpty)
        #expect(try AppStateStore(g.db).get(CuratorRunner.lastCuratedKey) == nil)
        // The results went back to the model in the next round.
        #expect(model.requests.count == 2)
        #expect(model.requests[1].userPrompt.contains("dry run: Created project Lighthouse"))
    }

    @Test("assign files an unknown stretch, but never over time you filed yourself")
    func assignNeverOverUser() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try f.frames("2026-12-13", minutes: 30, none: true)
        try f.frames("2026-12-13", hour: 14, minutes: 30, none: true)
        let morning = (Self.day("2026-12-13").addingTimeInterval(9 * 3600), Self.day("2026-12-13").addingTimeInterval(9.5 * 3600))
        let afternoon = (Self.day("2026-12-13").addingTimeInterval(14 * 3600), Self.day("2026-12-13").addingTimeInterval(14.5 * 3600))
        // You filed part of the afternoon yourself.
        try ProjectAssignmentStore(f.db).insert(
            from: afternoon.0.addingTimeInterval(600), to: afternoon.0.addingTimeInterval(1200), projectKey: "acme",
            createdAt: Self.now, createdBy: .user
        )
        let tools = f.tools(days: ["2026-12-13"], stretches: ["S1": morning, "S2": afternoon])

        let refused = try tools.run(CuratorCall(.assign, CuratorArgs(project: "daytrace", stretch: "S2")))
        #expect(!refused.ok)
        #expect(refused.text.contains("yourself"))

        let outside = try tools.run(CuratorCall(.assign, CuratorArgs(
            project: "daytrace", from: "2026-12-12T09:00:00Z", to: "2026-12-12T10:00:00Z"
        )))
        #expect(!outside.ok)

        let filed = try tools.run(CuratorCall(.assign, CuratorArgs(project: "daytrace", stretch: "S1")))
        #expect(filed.ok, "\(filed.text)")
        let rows = try ProjectAssignmentStore(f.db).all()
        #expect(rows.count == 2)
        #expect(rows.contains { $0.createdBy == .curator && $0.projectKey == "daytrace" && $0.from == morning.0 })
        #expect(rows.filter { $0.createdBy == .user }.count == 1)
    }

    // MARK: Prompt

    @Test("the prompt carries the describer's text and never a window title or a URL")
    func promptPrivacy() async throws {
        let f = try fixture {
            $0.entities = [
                CatalogEntity(key: "org:globex", kind: .organisation, name: "Globex", lastSeen: "2026-12-13"),
                // Not met on the curated day: left out.
                CatalogEntity(key: "org:initech", kind: .organisation, name: "Initech", lastSeen: "2026-11-02"),
            ]
        }
        defer { f.cleanUp() }
        try f.frames("2026-12-13", minutes: 20, hint: "Lighthouse", summary: "Drafts the Lighthouse pitch.")
        let model = FakeCuratorModel()
        _ = try await f.runner(model).curate(days: ["2026-12-13"])
        let prompt = try #require(model.requests.first?.userPrompt)
        #expect(prompt.contains("Drafts the Lighthouse pitch."))
        #expect(prompt.contains("\"Lighthouse\": 20 min"))
        #expect(prompt.contains("S1:"))
        #expect(prompt.contains("org:globex: Globex"))
        #expect(!prompt.contains("Initech"))
        #expect(!prompt.contains("Secret window title"))
        #expect(!prompt.contains("secret.example"))
        // Nothing personal in the fixed half, which may sit in argv.
        #expect(!CuratorPrompt.systemInstruction.contains("Lighthouse"))
        #expect(!ClaudeDescriber.compactJSON(CuratorPrompt.schema).contains("Lighthouse"))
    }

    @Test("the work list reads a revival with the runner's PROJECT_* thresholds and clock (#52)")
    func workListUsesLifecycleSettings() async throws {
        // 25 quiet days before the run: dormant by default, cooling when cooling lasts 30.
        let f = try fixture {
            $0.projects?.append(ProjectEntry(
                key: "beacon", name: "Beacon", group: ProjectGroup.sideKey, status: .dormant,
                revivedOn: "2026-11-19"
            ))
        }
        defer { f.cleanUp() }
        try f.frames("2026-12-13", minutes: 20, hint: "Lighthouse", summary: "Drafts the Lighthouse pitch.")
        let strict = FakeCuratorModel()
        _ = try await f.runner(strict).curate(days: ["2026-12-13"])
        let before = try #require(strict.requests.first?.userPrompt)
        #expect(!before.contains("beacon: Beacon"))
        let g = try fixture {
            $0.projects?.append(ProjectEntry(
                key: "beacon", name: "Beacon", group: ProjectGroup.sideKey, status: .dormant,
                revivedOn: "2026-11-19"
            ))
        }
        defer { g.cleanUp() }
        try g.frames("2026-12-13", minutes: 20, hint: "Lighthouse", summary: "Drafts the Lighthouse pitch.")
        let patient = FakeCuratorModel()
        _ = try await g.runner(patient, lifecycle: LifecycleSettings(coolingQuietDays: 30)).curate(days: ["2026-12-13"])
        let after = try #require(patient.requests.first?.userPrompt)
        #expect(after.contains("beacon: Beacon [side, cooling]"))
    }

    @Test("an answer decodes tolerantly: fences, nulls and unknown tools")
    func replyDecoding() throws {
        let text = """
            Here you go:
            ```json
            {"calls":[{"tool":"rename","args":{"project":"acme","name":"Acme Corp","group":null}},{"tool":"fly","args":{}}],"done":true}
            ```
            """
        let reply = try CuratorReply.decode(text)
        #expect(reply.calls == [CuratorCall(.rename, CuratorArgs(project: "acme", name: "Acme Corp"))])
        #expect(reply.unknownTools == 1)
        #expect(reply.done)
        #expect(throws: LLMError.self) { try CuratorReply.decode("no json here") }
    }

    @Test("update_entity writes the line and adds spellings, and never the notes")
    func updateEntity() throws {
        let f = try fixture {
            $0.entities = [CatalogEntity(key: "person:ana", kind: .person, name: "Ana", spellings: ["Ana M"], notes: "Mine")]
        }
        defer { f.cleanUp() }
        let result = try f.tools(days: ["2026-12-13"]).run(CuratorCall(.updateEntity, CuratorArgs(
            entity: "person:ana", whoToYou: "your editor", spellings: ["Ana Maria"]
        )))
        #expect(result.ok)
        let ana = try #require(f.taxonomy.entity(key: "person:ana"))
        #expect(ana.whoToYou == "your editor")
        #expect(ana.whoToYouBy == .curator)
        #expect(ana.spellings == ["Ana M", "Ana Maria"])
        #expect(ana.notes == "Mine")
    }

    @Test("near-duplicate names are found")
    func nearDuplicates() {
        #expect(CuratorWorkList.looksAlike("Daytrace", "Day trace"))
        #expect(CuratorWorkList.looksAlike("Riverbend Capital", "Riverbend Capital Group"))
        #expect(CuratorWorkList.looksAlike("Lighthouse", "Lighthose"))
        #expect(!CuratorWorkList.looksAlike("Acme", "Apex"))
        #expect(!CuratorWorkList.looksAlike("Harbor", "Beacon"))
    }

    // MARK: Review fixes

    @Test("an anchor clears the bar only when it ties to the project and to what you did")
    func anchorsMustTie() throws {
        let f = try fixture { taxonomy in
            taxonomy.entities = [
                CatalogEntity(key: "org:globex", kind: .organisation, name: "Globex"),
                CatalogEntity(key: "org:zephyr", kind: .organisation, name: "Zephyr Labs", spellings: ["Zephyr"]),
            ]
            taxonomy.catalogRules = [
                CatalogRule(kind: .keyword, match: "harbor", target: .project("acme"), createdBy: .curator,
                            createdAt: "2026-12-01T00:00:00Z"),
                CatalogRule(kind: .keyword, match: "quill", target: .project("acme"), createdBy: .curator,
                            createdAt: "2026-12-01T00:00:00Z"),
            ]
        }
        defer { f.cleanUp() }
        try f.frames("2026-12-13", minutes: 5, projectKey: "acme", url: "https://www.figma.com/file/abc")
        let ruleIDs = f.taxonomy.catalogRuleList.map(\.id)
        let tools = f.tools(days: ["2026-12-13"], rules: ["R1": ruleIDs[0], "R2": ruleIDs[1]])

        // An entity with another name, a repo and a domain never on screen, a rule for another name.
        let unrelated = try tools.run(CuratorCall(.createProject, CuratorArgs(name: "Zephyr Initiative", entity: "org:globex")))
        #expect(!unrelated.ok)
        #expect(unrelated.text.contains("named otherwise"))
        let madeUpRepo = try tools.run(CuratorCall(.createProject, CuratorArgs(name: "Zephyr Initiative", repo: "me/zephyr")))
        #expect(!madeUpRepo.ok)
        #expect(madeUpRepo.text.contains("not on screen"))
        let madeUpDomain = try tools.run(CuratorCall(.createProject, CuratorArgs(name: "Zephyr Initiative", domain: "zephyr.io")))
        #expect(!madeUpDomain.ok)
        let otherRule = try tools.run(CuratorCall(.createProject, CuratorArgs(name: "Zephyr Initiative", ruleId: "R1")))
        #expect(!otherRule.ok)
        #expect(f.taxonomy.projectList.count == 2)
        #expect(try CatalogChangeStore(f.db).recent(limit: 5).isEmpty)

        // Each ties when it names the project or was on screen.
        let named = try tools.run(CuratorCall(.createProject, CuratorArgs(name: "Zephyr", entity: "org:zephyr")))
        #expect(named.ok, "\(named.text)")
        let seen = try tools.run(CuratorCall(.createProject, CuratorArgs(name: "Figma rebrand", domain: "figma.com")))
        #expect(seen.ok, "\(seen.text)")
        // A raw rule id is never taken, only a handle the work list showed.
        let rawID = try tools.run(CuratorCall(.createProject, CuratorArgs(name: "Quill", ruleId: ruleIDs[1])))
        #expect(!rawID.ok)
        #expect(rawID.text.contains("R number"))
        let ruled = try tools.run(CuratorCall(.createProject, CuratorArgs(name: "Quill", ruleId: "R2")))
        #expect(ruled.ok, "\(ruled.text)")
    }

    @Test("create_group never passes the write cap, and a dry run counts every line it would write")
    func createGroupWithinCap() async throws {
        let f = try fixture { taxonomy in
            for name in ["Alpha", "Bravo", "Charlie", "Delta"] {
                taxonomy.projects?.append(ProjectEntry(key: name.lowercased(), name: name, status: .active))
            }
        }
        defer { f.cleanUp() }
        try f.frames("2026-12-13", minutes: 20, none: true)
        let group = try reply([("create_group", ["name": "Phonetics", "projects": ["alpha", "bravo", "charlie", "delta"]])])

        let capped = try await f.runner(FakeCuratorModel(replies: [group]), settings: .init(writeCap: 1))
            .curate(days: ["2026-12-13"])
        #expect(capped.writes == 0)
        #expect(capped.refused == 1)
        #expect(!f.taxonomy.groupList.contains { $0.name == "Phonetics" })

        let dry = try await f.runner(FakeCuratorModel(replies: [group]), settings: .init(dryRun: true))
            .curate(days: ["2026-12-13"])
        #expect(dry.writes == 5)
        #expect(!f.taxonomy.groupList.contains { $0.name == "Phonetics" })

        let real = try await f.runner(FakeCuratorModel(replies: [group]), settings: .init(writeCap: 5))
            .curate(days: ["2026-12-13"])
        #expect(real.writes == 5)
        #expect(real.capReached)
        #expect(f.taxonomy.projectList.filter { $0.group == "phonetics" }.count == 4)
    }

    @Test("a stretch ends at a frame filed under a project and at midnight, so assign files only unknown time")
    func stretchesStayUnknownAndInTheirDay() throws {
        let f = try fixture()
        defer { f.cleanUp() }
        // Unknown, then four minutes the describer filed under Acme, then unknown again.
        try f.frames("2026-12-13", hour: 9, minutes: 10, none: true)
        try f.frames("2026-12-13", hour: 9 + 10.0 / 60, minutes: 4, projectKey: "acme")
        try f.frames("2026-12-13", hour: 9 + 14.0 / 60, minutes: 10, none: true)
        // The last half hour of the day, on the half minute: the last frame ends after midnight.
        try f.frames("2026-12-13", hour: 23.5 + 0.5 / 60, minutes: 30, none: true)

        let runner = f.runner(FakeCuratorModel())
        let list = try #require(try runner.workList(days: ["2026-12-13"]))
        #expect(list.stretches.count == 3)
        let midnight = Self.day("2026-12-14")
        #expect(list.stretches.allSatisfy { $0.to <= midnight })
        let acmeStart = Self.day("2026-12-13").addingTimeInterval(9 * 3600 + 600)
        #expect(!list.stretches.contains { $0.from < acmeStart.addingTimeInterval(240) && acmeStart < $0.to })

        let tools = f.tools(
            days: ["2026-12-13"],
            stretches: Dictionary(uniqueKeysWithValues: list.stretches.map { ($0.id, (from: $0.from, to: $0.to)) })
        )
        let late = try tools.run(CuratorCall(.assign, CuratorArgs(project: "daytrace", stretch: "S3")))
        #expect(late.ok, "\(late.text)")
    }

    @Test("a signed-out plan hands over to the next one, and both calls are in the ledger")
    func chainFallsThrough() async throws {
        struct Failing: CuratorModel {
            let provider = "claude"
            let model = "claude-test"
            let error: Error
            func complete(_ request: CuratorRequest) async throws -> DescribeResponse { throw error }
        }
        let f = try fixture()
        defer { f.cleanUp() }
        try f.frames("2026-12-13", minutes: 20, none: true)
        let chain = CuratorModelChain([Failing(error: SubscriptionError.signedOut(.claude)), FakeCuratorModel()])
        let outcome = try await f.runner(chain).curate(days: ["2026-12-13"])
        #expect(outcome.rounds == 1)
        let rows: [(provider: String, error: String?)] = try await f.db.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT provider, error FROM llm_calls WHERE purpose = 'curator' ORDER BY rowid")
                .map { ($0["provider"], $0["error"]) }
        }
        #expect(rows.count == 2)
        #expect(rows.first?.provider == "claude")
        #expect(rows.first?.error != nil)
        #expect(rows.last?.provider == "fake")
        #expect(rows.last?.error == nil)

        // A failure about the answer itself is not retried on the next plan.
        let strict = CuratorModelChain([Failing(error: SubscriptionError.failed(.claude, status: 1)), FakeCuratorModel()])
        await #expect(throws: SubscriptionError.self) {
            _ = try await f.runner(strict).curate(days: ["2026-12-13"])
        }
    }

    @Test("look-alike pairs and entities offered once are not sent again for a week")
    func offeredItemsRest() async throws {
        let f = try fixture { taxonomy in
            taxonomy.projects?.append(ProjectEntry(key: "day trace", name: "Day trace", status: .active))
        }
        defer { f.cleanUp() }
        let model = FakeCuratorModel()
        _ = try await f.runner(model).curate(days: ["2026-12-13"])
        #expect(model.requests.count == 1)
        #expect(model.requests[0].userPrompt.contains("Names that look like duplicates"))
        _ = try await f.runner(model).curate(days: ["2026-12-13"])
        #expect(model.requests.count == 1)
        let later = Self.now.addingTimeInterval(8 * 86400)
        _ = try await f.runner(model, now: later).curate(days: ["2026-12-21"])
        #expect(model.requests.count == 2)
    }

    @Test("a weak rule is shown with its kind, target and maker, and never a URL")
    func weakRuleRendering() throws {
        let title = CatalogRule(kind: .title, match: "harbor", target: .project("acme"), createdBy: .learner,
                                createdAt: "2026-12-01T00:00:00Z")
        let url = CatalogRule(kind: .url, match: "secret.example/path", target: .project("acme"), createdBy: .curator,
                              createdAt: "2026-12-01T00:00:00Z")
        let f = try fixture { $0.catalogRules = [title, url] }
        defer { f.cleanUp() }
        let taxonomy = f.taxonomy
        var list = CuratorWorkList(days: ["2026-12-13"])
        list.weakRules = [
            .init(id: title.id, agreed: 2, disagreed: 3, handle: "R1"), .init(id: url.id, agreed: 1, disagreed: 3, handle: "R2"),
        ]
        let text = list.render(taxonomy: taxonomy, timeZone: Self.utc)
        // The id holds the match, so the prompt names each rule by its handle.
        #expect(text.contains("- R2: 1 / 3; url rule"))
        #expect(text.contains("title rule \"harbor\" to project:acme (Acme), made by learner"))
        #expect(text.contains("url rule to project:acme (Acme), made by curator"))
        #expect(!text.contains("secret.example"))

        // drop_rule takes the handle back to the rule.
        let tools = CuratorTools(
            db: f.db, taxonomy: f.store, scope: .init(days: ["2026-12-13"], rules: ["R2": url.id]),
            timeZone: Self.utc, tick: 60, now: { Self.now }
        )
        let dropped = try tools.run(CuratorCall(.dropRule, CuratorArgs(ruleId: "R2")))
        #expect(dropped.ok, "\(dropped.text)")
        #expect(f.taxonomy.catalogRuleList.map(\.id) == [title.id])
    }

    // MARK: Second review fixes

    @Test("drop_rule refuses a rule you wrote, a never-again rule an undo left, and a raw rule id")
    func dropRuleKeepsYourRules() async throws {
        let stamp = "2026-12-01T00:00:00Z"
        let yours = CatalogRule(kind: .title, match: "q3 plan", target: .project("acme"), createdBy: .user, createdAt: stamp)
        let neverAgain = CatalogRule(
            kind: .keyword, match: "habit tracker", target: .project("daytrace"), negative: true,
            createdBy: .agent("claude"), createdAt: stamp
        )
        let learned = CatalogRule(kind: .title, match: "harbor", target: .project("acme"), createdBy: .learner, createdAt: stamp)
        let f = try fixture { $0.catalogRules = [yours, neverAgain, learned] }
        defer { f.cleanUp() }
        let votes = RuleVoteStore(f.db)
        for index in 0..<10 {
            for rule in [yours, learned] { try votes.record(ruleID: rule.id, day: "2026-12-12", agreed: index < 5) }
        }
        // Weak, but only the learner's rule is offered.
        let weak = CuratorWorkList.weakRules(f.taxonomy.catalogRuleList, votes: try votes.totals())
        #expect(weak.map(\.id) == [learned.id])

        // Even if a handle reached one of yours, or the model named a rule by its id.
        let tools = f.tools(days: ["2026-12-13"], rules: ["R1": yours.id, "R2": neverAgain.id, "R3": learned.id])
        let refusedYours = try tools.run(CuratorCall(.dropRule, CuratorArgs(ruleId: "R1")))
        #expect(!refusedYours.ok)
        #expect(refusedYours.text.contains("wrote"))
        let refusedUndo = try tools.run(CuratorCall(.dropRule, CuratorArgs(ruleId: "R2")))
        #expect(!refusedUndo.ok)
        let rawID = try f.tools(days: ["2026-12-13"]).run(CuratorCall(.dropRule, CuratorArgs(ruleId: neverAgain.id)))
        #expect(!rawID.ok)
        #expect(Set(f.taxonomy.catalogRuleList.map(\.id)) == [yours.id, neverAgain.id, learned.id])
        #expect(try votes.totals()[yours.id]?.total == 10)
        #expect(try CatalogChangeStore(f.db).recent(limit: 5).isEmpty)

        let dropped = try tools.run(CuratorCall(.dropRule, CuratorArgs(ruleId: "R3")))
        #expect(dropped.ok, "\(dropped.text)")
        #expect(Set(f.taxonomy.catalogRuleList.map(\.id)) == [yours.id, neverAgain.id])

        // The runner keeps the never-again rule however often the describer overrules it.
        for _ in 0..<20 { try votes.record(ruleID: neverAgain.id, day: "2026-12-12", agreed: false) }
        let outcome = try await f.runner(FakeCuratorModel()).curate(days: ["2026-12-13"])
        #expect(outcome.rulesDropped == 0)
        #expect(f.taxonomy.catalogRuleList.contains { $0.id == neverAgain.id })
    }

    @Test("an anchor the curator made in the same run does not clear the bar")
    func sameRunAnchorRefused() throws {
        let f = try fixture { $0.entities = [CatalogEntity(key: "org:globex", kind: .organisation, name: "Globex")] }
        defer { f.cleanUp() }
        let tools = f.tools(days: ["2026-12-13"])
        let spelled = try tools.run(CuratorCall(.updateEntity, CuratorArgs(entity: "org:globex", spellings: ["Lighthouse Plan"])))
        #expect(spelled.ok, "\(spelled.text)")
        let viaEntity = try tools.run(CuratorCall(.createProject, CuratorArgs(name: "Lighthouse Plan", entity: "org:globex")))
        #expect(!viaEntity.ok)
        #expect(viaEntity.text.contains("named otherwise"))

        let ruled = try tools.run(CuratorCall(.addRule, CuratorArgs(
            project: "acme", ruleKind: "keyword", match: "Lighthouse Plan"
        )))
        #expect(ruled.ok, "\(ruled.text)")
        let ruleID = try #require(f.taxonomy.catalogRuleList.first?.id)
        let viaRule = try tools.run(CuratorCall(.createProject, CuratorArgs(name: "Lighthouse Plan", ruleId: ruleID)))
        #expect(!viaRule.ok)
        #expect(!f.taxonomy.projectList.contains { $0.name == "Lighthouse Plan" })
    }

    @Test("an entity named only in also_about reaches the list of entities with no line")
    func alsoAboutEntityListed() throws {
        let f = try fixture {
            $0.entities = [
                // Last seen long before the curated day, so only also_about can bring it in.
                CatalogEntity(key: "org:globex", kind: .organisation, name: "Globex", lastSeen: "2026-11-02"),
                CatalogEntity(key: "org:initech", kind: .organisation, name: "Initech", lastSeen: "2026-11-02"),
            ]
        }
        defer { f.cleanUp() }
        try f.frames("2026-12-13", minutes: 5, projectKey: "acme", alsoAbout: ["entity:org:globex"])
        let runner = f.runner(FakeCuratorModel())
        let list = try #require(try runner.workList(days: ["2026-12-13"]))
        #expect(list.entitiesWithoutLine == ["org:globex"])
    }

    @Test("rule drops count toward the write cap")
    func dropsCountTowardCap() async throws {
        let stamp = "2026-12-01T00:00:00Z"
        let rules = ["harbor", "beacon", "quill"].map {
            CatalogRule(kind: .title, match: $0, target: .project("acme"), createdBy: .curator, createdAt: stamp)
        }
        let f = try fixture { $0.catalogRules = rules }
        defer { f.cleanUp() }
        try f.frames("2026-12-13", minutes: 20, none: true)
        for rule in rules {
            for _ in 0..<20 { try RuleVoteStore(f.db).record(ruleID: rule.id, day: "2026-12-12", agreed: false) }
        }
        let model = FakeCuratorModel()
        let full = try await f.runner(model, settings: .init(writeCap: 2)).curate(days: ["2026-12-13"])
        #expect(full.rulesDropped == 2)
        #expect(full.writes == 2)
        #expect(full.capReached)
        #expect(model.requests.isEmpty)

        let next = try await f.runner(model, settings: .init(writeCap: 3)).curate(days: ["2026-12-13"])
        #expect(next.rulesDropped == 1)
        #expect(next.writes == 1)
        #expect(model.requests.first?.userPrompt.contains("You may make 2 more changes") == true)
    }

    @Test("a sensitive frame's hint stays out of the prompt like its summary")
    func sensitiveHintsStayOut() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try f.frames("2026-12-13", minutes: 10, hint: "Lighthouse", none: true)
        try f.frames(
            "2026-12-13", hour: 9 + 10.0 / 60, minutes: 10, hint: "Dr Silva lab results", none: true,
            summary: "Reads lab results.", sensitive: true
        )
        let model = FakeCuratorModel()
        _ = try await f.runner(model).curate(days: ["2026-12-13"])
        let prompt = try #require(model.requests.first?.userPrompt)
        #expect(prompt.contains("Lighthouse"))
        #expect(!prompt.contains("Dr Silva"))
        #expect(!prompt.contains("lab results"))
    }

    @Test("assign previews as the curator, so a negative rule over the stretch means no time moves")
    func assignPreviewMeetsNegatives() throws {
        let match = try #require(CatalogRuleMatcher.normalized("Secret window title", kind: .title))
        let f = try fixture {
            $0.catalogRules = [CatalogRule(
                kind: .title, match: match, target: .project("daytrace"), negative: true, createdBy: .user,
                createdAt: "2026-12-01T00:00:00Z"
            )]
        }
        defer { f.cleanUp() }
        try f.frames("2026-12-13", minutes: 30, none: true)
        let morning = (Self.day("2026-12-13").addingTimeInterval(9 * 3600), Self.day("2026-12-13").addingTimeInterval(9.5 * 3600))
        let tools = f.tools(days: ["2026-12-13"], stretches: ["S1": morning])
        let refused = try tools.run(CuratorCall(.assign, CuratorArgs(project: "daytrace", stretch: "S1")))
        #expect(!refused.ok)
        #expect(refused.text.contains("no time"))
        #expect(try ProjectAssignmentStore(f.db).all().isEmpty)
        #expect(try CatalogChangeStore(f.db).recent(limit: 5).isEmpty)
        // Acme is not ruled out there, so filing under it goes through.
        let filed = try tools.run(CuratorCall(.assign, CuratorArgs(project: "acme", stretch: "S1")))
        #expect(filed.ok, "\(filed.text)")
    }
}
