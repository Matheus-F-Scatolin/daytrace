import Foundation
import Testing
@testable import WorklensCore

/// A3: every problem the menu can show has its own two lines, written for the menu.
@Suite("Menu lines written for the menu (A3)")
struct MenuLinesTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let now = Date(timeIntervalSince1970: 1_757_000_000)  // 2025-09-04 15:33 UTC

    /// What a written line may never contain: a config key, a docs path, an HTTP code.
    private func isClean(_ line: MenuLine) -> Bool {
        let words = line.title + " " + (line.subtitle ?? "")
        return !words.contains("DATA_DIR") && !words.contains("docs/") && !words.contains("HTTP")
            && !words.contains("_KEY") && !words.contains(".md")
    }

    @Test("every condition has a title of 40 characters or fewer that stands alone")
    func everyIssueFits() {
        for issue in SetupIssue.allCases {
            let line = issue.menuLine
            #expect(line.title.count <= MenuLine.titleLimit, "\(issue): \(line.title)")
            #expect(!line.title.hasSuffix("…"), "\(issue): a title never promises a window")
            #expect(!line.title.hasSuffix("."))
            #expect(isClean(line), "\(issue)")
            if let subtitle = line.subtitle {
                #expect(subtitle.count <= MenuLine.fallbackLimit, "\(issue): \(subtitle)")
            }
        }
    }

    @Test("a subtitle ends in … only when the click opens a window")
    func ellipsisMeansAWindow() {
        // The row's click is the issue's action; these lead to a window, so they say so.
        #expect(SetupIssue.noSummarizer.menuLine.subtitle == "Connect Claude, ChatGPT or Gemini…")
        #expect(SetupIssue.mcpDisconnected.menuLine.subtitle == "Reconnect…")
        #expect(SetupIssue.googleReconnect.menuLine.subtitle == "Reconnect Google…")
        // A consequence, not an action: no ellipsis.
        #expect(SetupIssue.dataDirNotLocal.menuLine
            == MenuLine(title: "Data folder is in a synced folder", subtitle: "Capture is off to protect it"))
    }

    @Test("a condition notice uses the condition's lines even with a caller's own sentence")
    func noticeUsesIssueLine() {
        let notice = Notice(.dataDirNotLocal, message: "DATA_DIR is in iCloud Drive: capture is off.")
        #expect(notice.menuLine.title == "Data folder is in a synced folder")
        let written = Notice(.claudeSignedOut, menu: MenuLine(title: "Claude sign-in stopped", subtitle: "x"))
        #expect(written.menuLine.subtitle == "x")
    }

    @Test("the plan notices name who took over and until when")
    func planLines() {
        let until = now.addingTimeInterval(3600)
        #expect(SummaryNotices.signedOutMenu(.claude, summarizing: .codex)
            == MenuLine(title: "Claude sign-in stopped", subtitle: "ChatGPT is summarizing for now"))
        #expect(SummaryNotices.signedOutMenu(.codex, summarizing: nil)
            == MenuLine(title: "ChatGPT sign-in stopped", subtitle: "Nothing is summarizing"))
        #expect(SummaryNotices.limitMenu(.claude, summarizing: .codex, until: until, now: now, timeZone: utc)
            == MenuLine(title: "Claude plan at its limit", subtitle: "ChatGPT takes over until 16:33"))
        #expect(SummaryNotices.limitMenu(.claude, summarizing: nil, until: nil, timeZone: utc)
            == MenuLine(title: "Claude plan at its limit", subtitle: "Summaries return when it resets"))
        let friday = now.addingTimeInterval(2 * 86_400)
        let weekday = Format.weekday(friday, timeZone: utc, locale: Format.fixed)
        #expect(SummaryNotices.limitMenu(.claude, summarizing: .codex, until: friday, now: now, timeZone: utc).subtitle
            == "ChatGPT takes over until \(weekday) 15:33")
        #expect(SummaryNotices.limitMenu(.claude, summarizing: nil, until: friday, waiting: 1, now: now, timeZone: utc).subtitle
            == "Summaries return \(weekday) 15:33 (1 screenshot waiting)")
        #expect(SummaryNotices.limitMenu(.claude, summarizing: nil, until: until, waiting: 38, now: now, timeZone: utc)
            == MenuLine(
                title: "Claude plan at its limit", subtitle: "Summaries return at 16:33 (38 screenshots waiting)"))
        let headroom = SummaryNotices.headroomMenu(.claude, summarizing: nil, until: until, now: now, timeZone: utc)
        #expect(headroom.title.count <= MenuLine.titleLimit)
        #expect(headroom.subtitle == "Summaries return at 16:33")
        #expect(SummaryNotices.backlogMenu(waiting: 120)
            == MenuLine(title: "120 screenshots waiting", subtitle: "Open Connections…"))
        #expect(SummaryNotices.backlogMenu(waiting: 3) == nil)
    }

    @Test("derive hands the menu's lines beside each sentence")
    func deriveWords() {
        let skips = [SummaryNotices.Skip(
            provider: .claude, until: now.addingTimeInterval(3600), kind: .usageLimit(resetsAt: now.addingTimeInterval(3600)))]
        let words = SummaryNotices.deriveWords(order: [.claude, .codex], skips: skips, now: now, timeZone: utc)
        let limit = words[.subscriptionLimit]
        #expect(limit?.menu == MenuLine(title: "Claude plan at its limit", subtitle: "ChatGPT takes over until 16:33"))
        #expect(limit?.message == SummaryNotices.derive(
            order: [.claude, .codex], skips: skips, now: now, timeZone: utc)[.subscriptionLimit])
    }

    @Test("a describe failure is two plain lines, with no HTTP code and no class name")
    func describeHealthLines() {
        let rejected = DescribeHealth.failing(message: "Gemini rejected the key", httpStatus: 403)
        #expect(rejected.menuLine(now: now, timeZone: utc)
            == MenuLine(title: "Gemini rejected your key", subtitle: "Open Connections…"))

        let trouble = DescribeHealth.failing(message: "Gemini is having trouble", httpStatus: 503)
        #expect(trouble.menuLine(now: now, timeZone: utc)
            == MenuLine(title: "Summaries stopped", subtitle: "Gemini is having trouble"))

        let schema = DescribeHealth.failing(
            message: DescribeHealth.schemaFailure(provider: "gemini").reason, httpStatus: nil)
        #expect(schema.menuLine(now: now, timeZone: utc)?.subtitle == "Gemini's answers could not be used")

        let failed = DescribeHealth.holding(
            until: now.addingTimeInterval(120), reason: DescribeHealth.classify(SubscriptionError.failed(.claude, status: 1)).reason)
        #expect(failed.menuLine(now: now, timeZone: utc)
            == MenuLine(title: "Summaries stopped", subtitle: "Claude Code failed, retrying at 15:35"))

        let missingKey = DescribeHealth.failing(message: "GEMINI_API_KEY is not set", httpStatus: nil)
        #expect(missingKey.menuLine(now: now, timeZone: utc)?.subtitle == "No key is set")
        #expect(DescribeHealth.ok.menuLine(now: now) == nil)
    }

    @Test("every subscription failure fits the subtitle whole, retry clock included")
    func everyReasonFitsWithItsClock() {
        let later = now.addingTimeInterval(600)
        var errors: [SubscriptionError] = []
        for tool in [SubscriptionTool.claude, .codex] {
            errors += [
                .notInstalled(tool), .signedOut(tool), .notSubscription(tool),
                .usageLimit(tool, resetsAt: later), .headroom(tool, resetsAt: later),
                .timedOut(tool), .unreachable(tool), .failed(tool, status: 1),
            ]
        }
        var reasons = errors.map { DescribeHealth.classify($0).reason }
        reasons += ["gemini", "claude", "openai"].map { DescribeHealth.schemaFailure(provider: $0).reason }
        for reason in reasons {
            for health in [
                DescribeHealth.holding(until: later, reason: reason),
                DescribeHealth.failing(message: reason, httpStatus: nil),
            ] {
                let line = health.menuLine(now: now, timeZone: utc)
                let subtitle = line?.subtitle ?? ""
                #expect(!subtitle.contains("…"), "cut in half: \(reason) → \(subtitle)")
                #expect(isClean(line!), "\(reason)")
            }
        }
        #expect(DescribeHealth.menuReason("your Claude plan's usage limit is reached") == "Claude plan is at its limit")
    }

    @Test("the menu model hands the two lines to every attention row")
    func menuModel() {
        let health = MenuModel(
            state: MenuState(scheduler: .running, describeHealth: .failing(message: "Gemini is having trouble", httpStatus: 503)),
            now: now, timeZone: utc)
        #expect(health.describeHealthMenu?.title == "Summaries stopped")

        var state = MenuState(scheduler: .running)
        state.notices = [Notice(.mcpDisconnected)]
        let mcp = MenuModel(state: state, now: now, timeZone: utc)
        #expect(mcp.problemMenu == MenuLine(title: "An assistant lost its link", subtitle: "Reconnect…"))

        #expect(MenuModel.integrationAttentionMenu(["Granola"])
            == MenuLine(title: "Granola needs attention", subtitle: "Reconnect in Settings…"))
        #expect(MenuModel.integrationAttentionMenu([]) == nil)
    }
}
