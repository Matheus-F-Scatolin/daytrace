import Foundation
import Testing
@testable import WorklensCore

/// A4: the menu lists what needs you worst first, counts the rest, and says a covered limit
/// calmly.
@Suite("Menu needs")
struct MenuNeedsTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private var claudeFailed: DescribeHealth {
        .failing(message: "Claude Code stopped with an error", httpStatus: nil)
    }

    private var covered: Notice {
        Notice(
            .subscriptionLimit,
            message: "Your Claude plan hit its limit; ChatGPT is summarizing until 15:40.",
            menu: MenuLine(title: "Claude plan at its limit", subtitle: "ChatGPT takes over until 15:40"),
            covered: true, at: now.addingTimeInterval(-60))
    }

    private var sweep: Notice {
        Notice(
            kind: .problem, message: "Couldn't free disk space: macOS refused access to the folder",
            at: now.addingTimeInterval(-30),
            menu: MenuLine(title: "Couldn't free disk space", subtitle: "macOS refused access to the folder"))
    }

    private func model(_ state: MenuState) -> MenuModel {
        MenuModel(state: state, now: now, timeZone: utc)
    }

    @Test("a failing summary queue is the first row even with older problems open")
    func failingFirst() {
        var state = MenuState(scheduler: .running, describeHealth: claudeFailed)
        state.notices = [Notice(.mcpDisconnected, at: now.addingTimeInterval(-600)), sweep, covered]
        let menu = model(state)
        #expect(menu.icon == .attention)
        #expect(menu.needs.first?.source == .summaries)
        #expect(menu.needs.first?.line.title == "Summaries stopped\u{2026}")
        #expect(menu.needs.count == 3)
        #expect(menu.moreCount == 2)
        #expect(menu.moreLine == "2 more need you\u{2026}")
    }

    @Test("a limit another way covers is a calm line, not a need, and no !")
    func coveredIsCalm() {
        var state = MenuState(scheduler: .running)
        state.notices = [covered]
        let menu = model(state)
        #expect(menu.needs.isEmpty)
        #expect(menu.calm == [MenuLine(title: "Claude plan at its limit", subtitle: "ChatGPT takes over until 15:40")])
        #expect(menu.icon != .attention)
        #expect(menu.moreLine == nil)
    }

    @Test("a limit nothing covers is still a need")
    func uncoveredLimitNeedsYou() {
        var state = MenuState(scheduler: .running)
        state.notices = [Notice(.subscriptionLimit, at: now)]
        let menu = model(state)
        #expect(menu.needs.count == 1)
        #expect(menu.calm.isEmpty)
    }

    @Test("what stops work goes ahead of what does not, whatever its age")
    func blockingFirst() {
        var state = MenuState(scheduler: .running)
        state.notices = [sweep, Notice(.mcpDisconnected, at: now), Notice(.noSummarizer, at: now.addingTimeInterval(-3600))]
        let menu = model(state)
        #expect(menu.needs.first?.notice?.issue == .noSummarizer)
        #expect(menu.needs.first?.blocksWork == true)
        #expect(menu.needs.count == 3)
        #expect(menu.needs.dropFirst().allSatisfy { !$0.blocksWork })
    }

    @Test("sources come after the problems, and one more reads in the singular")
    func sourcesLast() {
        let sweep = sweep
        var state = MenuState(scheduler: .running)
        state.notices = [sweep]
        state.integrationsNeedingAttention = ["Granola"]
        let menu = model(state)
        #expect(menu.needs.map(\.source) == [.notice(sweep), .integrations])
        #expect(menu.moreLine == "1 more needs you\u{2026}")
    }

    @Test("the grant row is the denied notice too, so it counts once")
    func grantCountsOnce() {
        var state = MenuState(scheduler: .permissionMissing)
        state.notices = [Notice(.screenRecordingDenied, at: now)]
        let menu = model(state)
        #expect(menu.needs.count == 1)
        #expect(menu.needs.first?.source == .screenRecording)
    }

    @Test("a degraded menu lists no needs")
    func degraded() {
        var state = MenuState(scheduler: .running, describeHealth: claudeFailed)
        state.configError = "CAPTURE_INTERVAL_SECONDS: expected an integer"
        state.notices = [sweep]
        #expect(model(state).needs.isEmpty)
    }

    @Test("more need you opens General with See all expanded")
    func allNeedsTarget() {
        #expect(SettingsTarget.allNeeds.section == .general)
        #expect(SettingsTarget.allNeeds.showsAllNeeds)
        #expect(!SettingsTarget(.status).showsAllNeeds)
    }

    @Test("an old notice log without the covered field still decodes")
    func decodesOldNotice() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"problem","message":"x","at":0}"#
        let notice = try JSONDecoder().decode(Notice.self, from: Data(json.utf8))
        #expect(!notice.isCovered)
    }

    @Test("the plan limit says it is covered while something else summarizes")
    func wordsCovered() {
        let skip = SummaryNotices.Skip(
            provider: .claude, until: now.addingTimeInterval(3600), kind: .usageLimit(resetsAt: nil))
        let withFallback = SummaryNotices.deriveWords(order: [.claude, .codex], skips: [skip], now: now)
        #expect(withFallback[.subscriptionLimit]?.covered == true)
        let alone = SummaryNotices.deriveWords(order: [.claude], skips: [skip], now: now)
        #expect(alone[.subscriptionLimit]?.covered == false)
    }
}
