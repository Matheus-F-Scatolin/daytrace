import Foundation
import Testing
@testable import WorklensCore

private let created = "2026-09-01T00:00:00Z"

private func rule(
    _ kind: CatalogRuleKind, _ match: String, _ target: CatalogRef, negative: Bool = false
) -> CatalogRule {
    CatalogRule(kind: kind, match: match, target: target, negative: negative, createdBy: .user, createdAt: created)
}

private func taxonomy(
    projects: [ProjectEntry] = [], entities: [CatalogEntity] = [], rules: [CatalogRule] = []
) -> Taxonomy {
    Taxonomy(version: 1, apps: [], universalTasks: [], projects: projects, entities: entities, catalogRules: rules)
}

@Suite("DescribeHints (#51)")
struct DescribeHintsTests {
    private let habit = ProjectEntry(key: "habit", name: "Habit Tracker", group: "side", status: .archived)
    private let acme = ProjectEntry(key: "acme", name: "Acme", group: "work", status: .active)

    @Test("an archived project a title rule names is a hint, with its key, status and rule")
    func archivedByTitleRule() {
        let titleRule = rule(.title, "habit tracker", .project("habit"))
        let hinter = DescribeHinter(taxonomy: taxonomy(projects: [habit, acme], rules: [titleRule]))
        let hints = hinter.hints(.init(title: "Habit Tracker — ContentView.swift"))
        #expect(hints.lines == ["likely Habit Tracker (key \"habit\", archived, title rule)"])
        #expect(hints.ruleHits == [.init(ruleID: titleRule.id, target: .project("habit"))])
        #expect(hints.projectKeys == ["habit"])
        #expect(hinter.hints(.init(title: "Something else")).isEmpty)
    }

    @Test("a negative rule suppresses its target's hint and is kept to vote")
    func negativeSuppresses() {
        let positive = rule(.domain, "acme.com", .project("acme"))
        let negative = rule(.title, "careers", .project("acme"), negative: true)
        let hinter = DescribeHinter(taxonomy: taxonomy(projects: [acme], rules: [positive, negative]))
        let hints = hinter.hints(.init(title: "Careers at Acme", url: "https://jobs.acme.com/careers"))
        #expect(hints.lines.isEmpty)
        #expect(hints.ruleHits == [.init(ruleID: negative.id, target: .project("acme"), negative: true)])
        // Without the title, the domain rule hints.
        let plain = hinter.hints(.init(title: "Pricing", url: "https://acme.com/pricing"))
        #expect(plain.lines == ["likely Acme (key \"acme\", domain rule)"])
    }

    @Test("an entity named on screen comes with the line on who it is to you")
    func entityLine() {
        let entity = CatalogEntity(
            key: "org:acme", kind: .organisation, name: "Acme", spellings: ["Acme Inc"],
            domains: ["acme.com"], whoToYou: "a company you're evaluating", notes: "private notes"
        )
        let hinter = DescribeHinter(taxonomy: taxonomy(entities: [entity]))
        let byName = hinter.hints(.init(title: "Call with Acme Inc"))
        #expect(byName.lines == [
            "organisation Acme (entity:org:acme, name on screen): \"a company you're evaluating\"",
        ])
        #expect(byName.entityKeys == ["org:acme"])
        #expect(!byName.lines.joined().contains("private notes"))
        #expect(hinter.hints(.init(url: "https://app.acme.com/x")).entityKeys == ["org:acme"])
        // Whole words only.
        #expect(hinter.hints(.init(title: "Acmeville tickets")).isEmpty)
    }

    @Test("the older per-project rules hint too: a repo read off a GitHub URL")
    func legacyRepoRule() {
        var tracker = habit
        tracker.rules = ProjectRules(repos: ["matheus/habit-tracker"])
        let hinter = DescribeHinter(taxonomy: taxonomy(projects: [tracker]))
        let hints = hinter.hints(.init(url: "https://github.com/Matheus/habit-tracker/blob/main/README.md"))
        #expect(hints.lines == ["likely Habit Tracker (key \"habit\", archived, repo rule)"])
        #expect(hints.ruleHits.isEmpty)
    }

    @Test("votes: agree on the target, disagree on another project, none votes, no answer does not")
    func votes() {
        let hints = DescribeHints(ruleHits: [
            .init(ruleID: "p", target: .project("habit")),
            .init(ruleID: "g", target: .group("side")),
            .init(ruleID: "n", target: .project("acme"), negative: true),
            .init(ruleID: "e", target: .entity("org:acme")),
        ])
        func frame(project: String?, none: Bool = false, group: String? = nil) -> FrameDescription {
            FrameDescription(appKey: "x", taskKey: "y", summary: "z", projectKey: project, groupKey: group, projectNone: none)
        }
        let agreed = hints.votes(for: frame(project: "habit"), projectGroup: "side")
        #expect(agreed.map(\.ruleID) == ["p", "g", "n"])
        #expect(agreed.map(\.agreed) == [true, true, true])
        let overruled = hints.votes(for: frame(project: "acme"), projectGroup: "work")
        #expect(overruled.map(\.agreed) == [false, false, false])
        let none = hints.votes(for: frame(project: nil, none: true, group: "side"))
        #expect(none.map(\.agreed) == [false, true, true])
        #expect(hints.votes(for: frame(project: nil)).isEmpty)
    }

    @Test("a rule whose target got no line and is not listed casts no vote: the seventh archived hit")
    func pastTheCapNoVote() {
        let words = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf"]
        let projects = words.map { ProjectEntry(key: $0, name: $0.capitalized + " App", group: "side", status: .archived) }
        let rules = words.map { rule(.title, $0, .project($0)) }
        let hinter = DescribeHinter(taxonomy: taxonomy(projects: projects, rules: rules))
        let hints = hinter.hints(.init(title: words.joined(separator: " ")))
        #expect(hints.lines.count == DescribeHinter.lineLimit)
        #expect(hints.ruleHits.count == 7)
        let dropped = hints.ruleHits.filter { !hints.projectKeys.contains($0.target.key) }
        #expect(dropped.count == 1)
        #expect(dropped.allSatisfy { !$0.offered })
        let votes = hints.votes(for: FrameDescription(appKey: "x", taskKey: "y", summary: "z", projectNone: true))
        #expect(votes.count == 6)
        #expect(!votes.map(\.ruleID).contains(dropped.first?.ruleID ?? ""))
    }

    @Test("a listed project past the cap still votes: the schema offers it anyway")
    func listedPastTheCapVotes() {
        let words = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf"]
        let projects = words.map { ProjectEntry(key: $0, name: $0.capitalized + " App", group: "side", status: .active) }
        let rules = words.map { rule(.title, $0, .project($0)) }
        let hints = DescribeHinter(taxonomy: taxonomy(projects: projects, rules: rules))
            .hints(.init(title: words.joined(separator: " ")))
        #expect(hints.lines.count == DescribeHinter.lineLimit)
        #expect(hints.ruleHits.allSatisfy { $0.offered })
        #expect(hints.votes(for: FrameDescription(appKey: "x", taskKey: "y", summary: "z", projectNone: true)).count == 7)
    }

    @Test("a rule on a disabled group prints no line and casts no vote")
    func disabledGroup() {
        // Research is a preset that starts off; Side projects starts on.
        let off = rule(.title, "thesis", .group("research"))
        let on = rule(.title, "thesis", .group("side"))
        let hints = DescribeHinter(taxonomy: taxonomy(rules: [off, on])).hints(.init(title: "Thesis draft"))
        #expect(hints.lines == ["likely group Side projects (group \"side\", title rule)"])
        #expect(hints.ruleHits.first { $0.ruleID == off.id }?.offered == false)
        let votes = hints.votes(for: FrameDescription(appKey: "x", taskKey: "y", summary: "z", projectNone: true))
        #expect(votes.map(\.ruleID) == [on.id])
    }

    @Test("a keyword rule fires on the window text alone, and the text never reaches a line")
    func keywordOnWindowText() {
        let keyword = rule(.keyword, "standup notes", .project("acme"))
        let hinter = DescribeHinter(taxonomy: taxonomy(projects: [acme], rules: [keyword]))
        #expect(hinter.hints(.init(title: "Notes")).isEmpty)
        let hints = hinter.hints(.init(title: "Notes", text: ["[AXStaticText] Standup notes for Tuesday"]))
        #expect(hints.lines == ["likely Acme (key \"acme\", keyword rule)"])
        #expect(hints.ruleHits.map(\.ruleID) == [keyword.id])
        #expect(!hints.lines.joined().contains("Tuesday"))
    }
}

@Suite("DescribeWorker.clamped (#51)")
struct DescribeClampTests {
    @Test("group, project, activity and also_about are held to what the catalog knows")
    func clamps() {
        var catalog = taxonomy(
            projects: [
                ProjectEntry(key: "acme", name: "Acme", aliases: ["acme labs"]),
                ProjectEntry(key: "old", name: "Old", status: .archived),
            ],
            entities: [CatalogEntity(key: "org:acme", kind: .organisation, name: "Acme")]
        )
        catalog.groups = ProjectGroup.presets
        var frame = FrameDescription(
            appKey: "github", taskKey: "reading_code", summary: "Reads.", projectHint: "Acme",
            projectKey: "acme labs", groupKey: "career", activity: "nope",
            alsoAbout: ["project:old", "project:old", "project:acme", "entity:org:acme", "entity:org:x",
                        "project:a", "project:b", "x"]
        )
        var clamped = DescribeWorker.clamped(frame, taxonomy: catalog)
        #expect(clamped.groupKey == nil)
        #expect(clamped.projectKey == "acme")
        #expect(clamped.activity == "reviewing_code")
        #expect(clamped.alsoAbout == ["project:old", "entity:org:acme"])

        frame.groupKey = "side"
        frame.projectKey = "gone"
        frame.activity = "writing"
        clamped = DescribeWorker.clamped(frame, taxonomy: catalog)
        #expect(clamped.groupKey == "side")
        #expect(clamped.projectKey == nil)
        #expect(clamped.projectHint == "Acme")
        #expect(clamped.activity == "writing")

        // At most five refs survive.
        let many = (0..<8).map { ProjectEntry(key: "p\($0)", name: "P\($0)") }
        let big = taxonomy(projects: many)
        frame.alsoAbout = many.map { "project:\($0.key)" }
        #expect(DescribeWorker.clamped(frame, taxonomy: big).alsoAbout.count == 5)
    }

    @Test("a project the catalog does not know reads as none, its name kept as the hint")
    func unknownProjectBecomesHint() {
        let catalog = taxonomy(projects: [ProjectEntry(key: "acme", name: "Acme")])
        // Claude's schema has no enum, so it can answer a free-text name instead of none.
        let frame = FrameDescription(appKey: "chrome", taskKey: "reading", summary: "Reads.", projectKey: "Stripe")
        let clamped = DescribeWorker.clamped(frame, taxonomy: catalog)
        #expect(clamped.projectKey == nil)
        #expect(clamped.projectNone)
        #expect(clamped.projectHint == "Stripe")

        // A hint the model gave stays; the unknown name does not replace it.
        var hinted = frame
        hinted.projectHint = "Stripe Atlas"
        #expect(DescribeWorker.clamped(hinted, taxonomy: catalog).projectHint == "Stripe Atlas")

        // So a rule that pointed elsewhere gets its disagree vote.
        let hints = DescribeHints(ruleHits: [.init(ruleID: "r1", target: .project("acme"))], projectKeys: ["acme"])
        let votes = hints.votes(for: clamped)
        #expect(votes.count == 1)
        #expect(votes.first?.agreed == false)
    }
}

@Suite("d7 schema through the summarizers (#51)")
struct D7SchemaSummarizerTests {
    private func schema() throws -> JSONValue {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("worklens-d7-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaxonomyStore(dataDir: dir)
        var current = store.current
        current.projects = [ProjectEntry(key: "acme-private", name: "Acme Private")]
        current.groups = ProjectGroup.presets + [ProjectGroup(key: "secret-club", name: "Secret Club", enabled: true)]
        try store.save(current)
        let hints = DescribeHints(projectKeys: ["hidden-archived"])
        let item = DescribePrompt.BatchItem(
            id: "c1", resolved: nil, input: DescribePrompt.Input(at: Date()), imageJPEG: nil, hints: hints
        )
        return DescribePrompt.batchSchema(items: [item, item], taxonomy: store.current)
    }

    @Test("argvSafe strips the project, group and also_about enums, keeps the activity one")
    func argvSafe() throws {
        let schema = try schema()
        let full = ClaudeDescriber.compactJSON(schema)
        #expect(full.contains("acme-private") && full.contains("secret-club") && full.contains("hidden-archived"))
        let safe = ClaudeDescriber.compactJSON(ClaudeDescriber.argvSafe(schema))
        #expect(!safe.contains("acme-private"))
        #expect(!safe.contains("secret-club"))
        #expect(!safe.contains("hidden-archived"))
        #expect(safe.contains("\"project\""))
        #expect(safe.contains("\"group\""))
        #expect(safe.contains("reviewing_code"))
    }

    @Test("Codex's strict schema: every property required, the optional ones nullable")
    func codexStrict() throws {
        let strict = CodexDescriber.strictSchema(try schema())
        let entry = try #require(strict["properties"]?["screenshots"]?["items"])
        let required = Set(entry["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        let properties = Set(entry["properties"]?.objectValue?.keys.map { $0 } ?? [])
        #expect(required == properties)
        #expect(required.isSuperset(of: ["group", "project", "activity", "also_about", "hint"]))
        #expect(entry["properties"]?["hint"]?["type"] == .array([.string("string"), .string("null")]))
        #expect(entry["properties"]?["project"]?["type"] == .string("string"))
        #expect(entry["properties"]?["group"]?["enum"]?.arrayValue?.contains(.null) == true)
    }
}
