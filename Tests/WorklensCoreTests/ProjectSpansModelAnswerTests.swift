import Foundation
import Testing
@testable import WorklensCore

// #51: the screenshot model's answer, assignments by hand, `none`, groups, also_about and
// negative rules, in the pure allocator.

private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

private func at(_ minute: Double) -> Date { t0.addingTimeInterval(minute * 60) }

private func covered(_ from: Double, _ to: Double, _ bucket: DayAccounting.Bucket = .screen) -> DayAccounting.Span {
    DayAccounting.Span(start: at(from), end: at(to), bucket: bucket)
}

private func frame(_ minute: Int, none: Bool = false, group: String? = nil, activity: String? = nil,
                   alsoAbout: [String] = []) -> ProjectSpans.Frame {
    ProjectSpans.Frame(
        id: "f\(minute)", at: at(Double(minute)), interval: 60, projectNone: none, group: group,
        activity: activity, alsoAbout: alsoAbout
    )
}

private func on(_ minute: Int, _ project: String, _ rule: ProjectSpan.Rule) -> ProjectSpans.Evidence {
    ProjectSpans.Evidence(scope: .frame("f\(minute)"), project: project, name: project, rule: rule)
}

private func stretch(
    _ from: Double, _ to: Double, _ project: String?, _ rule: ProjectSpan.Rule
) -> ProjectSpans.Evidence {
    ProjectSpans.Evidence(scope: .stretch(start: at(from), end: at(to)), project: project, name: project, rule: rule)
}

@Suite("Project spans: the model's answer, by hand, none and groups (#51)")
struct ProjectSpansModelAnswerTests {
    @Test("the model's answer beats every rule on the same frame")
    func modelBeatsRule() {
        for rule in [ProjectSpan.Rule.ruleUrlPrefix, .ruleRepo, .ruleDomain, .ruleTitle, .ruleKeyword, .ruleApp] {
            let spans = ProjectSpans.build(ProjectSpans.Input(
                accounting: [covered(0, 1)], frames: [frame(0)],
                evidence: [on(0, "ruled", rule), on(0, "model", .projectKey)]
            ))
            #expect(spans.map(\.project) == ["model"], "\(rule)")
            #expect(spans.first?.rule == .projectKey)
            #expect(spans.first?.overridden == ["ruled"])
        }
    }

    @Test("your assignment beats the model and a newer curator assignment; the curator's beats the model")
    func userBeatsCuratorBeatsModel() {
        var input = ProjectSpans.Input(
            accounting: [covered(0, 4)], frames: (0..<4).map { frame($0) },
            evidence: (0..<4).map { on($0, "model", .projectKey) }
        )
        input.assignments = [
            ProjectSpans.Assignment(start: at(0), end: at(2), project: "yours", order: 0, byUser: true),
            ProjectSpans.Assignment(start: at(1), end: at(3), project: "curated", order: 5, byUser: false),
        ]
        let spans = ProjectSpans.build(input)
        #expect(spans.map(\.project) == ["yours", "curated", "model"])
        #expect(spans.map(\.rule) == [.assignment, .curatorAssignment, .projectKey])
        #expect(spans.map(\.seconds) == [120, 60, 60])
    }

    @Test("two curator assignments: the newest wins, as two of yours do")
    func curatorNewestWins() {
        var input = ProjectSpans.Input(accounting: [covered(0, 2)], frames: [frame(0), frame(1)], evidence: [])
        input.assignments = [
            ProjectSpans.Assignment(start: at(0), end: at(2), project: "old", order: 0, byUser: false),
            ProjectSpans.Assignment(start: at(1), end: at(2), project: "new", order: 1, byUser: false),
        ]
        #expect(ProjectSpans.build(input).map(\.project) == ["old", "new"])
    }

    @Test("none blocks the frame's rules, resource claim and hint, but not a meeting's company or an agent's repo")
    func noneBlocksRulesNotMeetings() {
        let blocked: [ProjectSpan.Rule] = [
            .ruleUrlPrefix, .ruleRepo, .ruleDomain, .ruleTitle, .ruleKeyword, .ruleApp, .resourceKey, .projectHint,
        ]
        for rule in blocked {
            let spans = ProjectSpans.build(ProjectSpans.Input(
                accounting: [covered(0, 1)], frames: [frame(0, none: true)], evidence: [on(0, "ruled", rule)]
            ))
            #expect(spans.map(\.project) == [nil], "\(rule)")
            #expect(spans.first?.unattributed == .noEvidence)
        }

        let meeting = ProjectSpans.build(ProjectSpans.Input(
            accounting: [covered(0, 2, .meeting)], frames: [frame(0, none: true), frame(1, none: true)],
            evidence: [stretch(0, 2, "acme", .meetingCompany), on(0, "ruled", .ruleUrlPrefix)]
        ))
        #expect(meeting.map(\.project) == ["acme"])
        #expect(meeting.first?.rule == .meetingCompany)

        let agent = ProjectSpans.build(ProjectSpans.Input(
            accounting: [covered(0, 1)], frames: [frame(0, none: true)],
            evidence: [stretch(0, 1, "repo", .agentRepo), on(0, "ruled", .ruleUrlPrefix)]
        ))
        #expect(agent.map(\.project) == ["repo"])
    }

    @Test("none with a group lands on the group's general time; a group never shows as overridden")
    func noneWithGroup() {
        let spans = ProjectSpans.build(ProjectSpans.Input(
            accounting: [covered(0, 2)], frames: [frame(0, none: true, group: "work"), frame(1, group: "work")],
            evidence: [
                on(0, "group:work", .group), on(0, "ruled", .ruleTitle),
                on(1, "group:work", .group), on(1, "model", .projectKey),
            ]
        ))
        #expect(spans.map(\.project) == ["group:work", "model"])
        #expect(spans.map(\.rule) == [.group, .projectKey])
        #expect(spans.map(\.group) == ["work", "work"])
        #expect(spans[1].overridden == nil)
    }

    @Test("a span carries its project's group, else its frames', its main activity and also_about without minutes")
    func facets() {
        var input = ProjectSpans.Input(
            accounting: [covered(0, 3)],
            frames: [
                frame(0, group: "side", activity: "coding", alsoAbout: ["entity:bob", "project:acme"]),
                frame(1, group: "side", activity: "coding", alsoAbout: ["project:beta"]),
                frame(2, group: "side", activity: "writing", alsoAbout: ["entity:bob"]),
            ],
            evidence: (0..<3).map { on($0, "acme", .projectKey) }
        )
        let unfiled = ProjectSpans.build(input)
        #expect(unfiled.map(\.group) == ["side"])
        #expect(unfiled.map(\.activity) == ["coding"])
        #expect(unfiled.first?.alsoAbout == ["entity:bob", "project:beta"])
        #expect(unfiled.first?.secondsByRule == ["project_key": 180])

        input.projectGroups = ["acme": "work"]
        #expect(ProjectSpans.build(input).map(\.group) == ["work"])

        let json = String(decoding: try! JSONEncoder().encode(unfiled[0]), as: UTF8.self)
        #expect(json.contains(#""alsoAbout":["entity:bob","project:beta"]"#))
        let decoded = try! JSONDecoder().decode(ProjectSpan.self, from: Data(json.utf8))
        #expect(decoded.alsoAbout == ["entity:bob", "project:beta"])
        #expect(decoded.activity == "coding")
    }

    @Test("a span with nothing from d7 encodes as before")
    func oldSpansUnchanged() throws {
        let spans = ProjectSpans.build(ProjectSpans.Input(
            accounting: [covered(0, 1)], frames: [ProjectSpans.Frame(id: "f0", at: at(0), interval: 60)],
            evidence: [on(0, "acme", .projectHint)]
        ))
        let json = String(decoding: try JSONEncoder().encode(spans[0]), as: UTF8.self)
        #expect(!json.contains("group"))
        #expect(!json.contains("activity"))
        #expect(!json.contains("alsoAbout"))
    }

    @Test("a negative rule takes its target out of a frame; a negative stretch takes it out of its time")
    func negativeRuleSuppresses() {
        var input = ProjectSpans.Input(
            accounting: [covered(0, 2)], frames: [frame(0), frame(1)],
            evidence: [on(0, "acme", .ruleUrlPrefix), on(0, "beta", .projectHint), on(1, "acme", .projectKey)],
            suppressions: [ProjectSpans.Suppression(scope: .frame("f0"), project: "acme")]
        )
        #expect(ProjectSpans.build(input).map(\.project) == ["beta", "acme"])

        input.suppressions = [ProjectSpans.Suppression(scope: .stretch(start: at(0), end: at(2)), project: "acme")]
        #expect(ProjectSpans.build(input).map(\.project) == ["beta", nil])

        let meeting = ProjectSpans.build(ProjectSpans.Input(
            accounting: [covered(0, 2, .meeting)], frames: [],
            evidence: [stretch(0, 2, "acme", .meetingCompany)],
            suppressions: [ProjectSpans.Suppression(scope: .stretch(start: at(1), end: at(2)), project: "acme")]
        ))
        #expect(meeting.map(\.project) == ["acme", nil])
    }

    @Test("a negative stretch keeps the curator's assignment off its time, never yours, and smoothing off it too")
    func negativeStretchAndAssignments() {
        let suppressed = [ProjectSpans.Suppression(scope: .stretch(start: at(1), end: at(2)), project: "acme")]
        var input = ProjectSpans.Input(
            accounting: [covered(0, 3)], frames: (0..<3).map { frame($0) }, evidence: [], suppressions: suppressed
        )
        input.assignments = [ProjectSpans.Assignment(start: at(0), end: at(3), project: "acme", byUser: false)]
        #expect(ProjectSpans.build(input).map(\.project) == ["acme", nil, "acme"])
        input.assignments[0].byUser = true
        #expect(ProjectSpans.build(input).map(\.project) == ["acme"])

        let detour = ProjectSpans.build(ProjectSpans.Input(
            accounting: [covered(0, 5)], frames: (0..<5).map { frame($0) },
            evidence: [0, 1, 3, 4].map { on($0, "acme", .projectHint) } + [on(2, "beta", .projectHint)],
            suppressions: [ProjectSpans.Suppression(scope: .frame("f2"), project: "acme")]
        ))
        #expect(detour.map(\.project) == ["acme", "beta", "acme"])
    }
}
