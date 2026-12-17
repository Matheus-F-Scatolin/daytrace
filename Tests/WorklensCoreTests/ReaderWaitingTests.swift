import Foundation
import Testing
@testable import WorklensCore

/// E4: the waiting line under Today's title, and the per-day counts it is built from.
@Suite("Reader waiting line")
struct ReaderWaitingTests {
    private let nine = DayBoundaries.range(day: "2026-09-09", timeZone: .current)!
        .start.addingTimeInterval(9 * 3600)

    private func capture(
        _ db: Database, _ at: Date, _ status: DescribeStatus, reason: SkipReason? = nil
    ) throws {
        try CaptureStore(db).insert(Capture(
            capturedAt: at, appBundleId: "com.microsoft.VSCode", appName: "Code",
            skipReason: reason, describeStatus: status
        ))
    }

    @Test("the day counts waiting and on hold apart from skipped and failed")
    func dayIndexCounts() throws {
        let db = try Database.inMemory()
        try capture(db, nine, .described)
        try capture(db, nine.addingTimeInterval(60), .pending)
        try capture(db, nine.addingTimeInterval(120), .pending)
        try capture(db, nine.addingTimeInterval(180), .skipped, reason: .unchanged)
        try capture(db, nine.addingTimeInterval(240), .skipped, reason: .budget)
        try capture(db, nine.addingTimeInterval(300), .failed)

        let entry = try #require(try DayIndex(db).entries(limit: 10).first)
        #expect(entry.frames == 6)
        #expect(entry.described == 1)
        // frames - described would say 5: the skipped and failed ones are not waiting.
        #expect(entry.pending == 2)
        #expect(entry.onHold == 1)
        // MCP's answer is unchanged by the two new counts.
        #expect(entry.mcpDay == MCPDay(day: entry.day, frames: 6, described: 1, headline: entry.mcpDay.headline))
    }

    private func entry(pending: Int, onHold: Int = 0) -> DayIndexEntry {
        DayIndexEntry(day: "2026-09-09", frames: 100, described: 50, pending: pending, onHold: onHold)
    }

    private func waiting(
        pending: Int = 14, onHold: Int = 0, isToday: Bool = true, setUp: Bool = true,
        health: DescribeHealth = .ok, notices: [Notice] = [], overBudget: Bool = false,
        anythingSummarizes: Bool = true
    ) -> ReaderWaiting? {
        ReaderWaiting.of(
            entry: entry(pending: pending, onHold: onHold), isToday: isToday,
            summariesSetUp: setUp, health: health, notices: notices, overBudget: overBudget,
            anythingSummarizes: anythingSummarizes
        )
    }

    @Test("nothing waiting and nothing on hold is no line at all")
    func nothingToSay() {
        #expect(waiting(pending: 0) == nil)
        #expect(ReaderWaiting.of(
            entry: nil, isToday: true, summariesSetUp: true, health: .ok, notices: [], overBudget: false
        ) == nil)
    }

    @Test("a backlog with nothing in the way is the count alone")
    func countAlone() throws {
        let line = try #require(waiting())
        #expect(line.cause == nil)
        #expect(line.waitingLine == "14 screenshots waiting for a summary")
        #expect(waiting(pending: 1)?.waitingLine == "1 screenshot waiting for a summary")
    }

    @Test("on hold is its own line, and only on today")
    func onHoldToday() {
        #expect(waiting(pending: 0, onHold: 6)?.onHoldLine
            == "6 screenshots on hold until the budget allows them")
        #expect(waiting(pending: 0, onHold: 6, isToday: false) == nil)
        #expect(waiting(pending: 3, onHold: 6, isToday: false)?.onHoldLine == nil)
    }

    @Test("nothing set up to summarize points at Connections")
    func nothingSetUp() throws {
        let cause = try #require(waiting(setUp: false)?.cause)
        #expect(cause.link == .connections)
        #expect(cause.link.section == .connections)
        #expect(cause.isProblem)
    }

    @Test("a refused key is named before anything else that summarizes")
    func keyRejected() throws {
        let cause = try #require(waiting(
            health: .failing(message: "rejected", httpStatus: 401),
            notices: [Notice(.subscriptionLimit)]
        )?.cause)
        #expect(cause.text == ReaderWaiting.Copy.keyRejected)
        #expect(cause.link == .connections)
    }

    @Test("a plan at its limit says it in the words its notice was raised with")
    func planLimit() throws {
        let sentence = SummaryNotices.limitMessage(.claude, summarizing: nil, until: nil)
        let cause = try #require(waiting(
            notices: [Notice(.subscriptionLimit, message: sentence)]
        )?.cause)
        #expect(cause.text == sentence)
        #expect(cause.link == .connections)
        #expect(!cause.isProblem)
    }

    @Test("a plan at its limit with nothing after it is summarizing stopped")
    func planLimitWithNothingAfter() throws {
        let sentence = SummaryNotices.limitMessage(.claude, summarizing: nil, until: nil)
        let cause = try #require(waiting(
            notices: [Notice(.subscriptionLimit, message: sentence)], anythingSummarizes: false
        )?.cause)
        #expect(cause.text == sentence)
        #expect(cause.isProblem)
    }

    @Test("a failing queue with no notice still says summarizing stopped")
    func failing() throws {
        let cause = try #require(waiting(health: .failing(message: "server error", httpStatus: 500))?.cause)
        #expect(cause.text == ReaderWaiting.Copy.notWorking)
        #expect(cause.isProblem)
    }

    @Test("a hold that clears itself is not named")
    func holding() {
        #expect(waiting(health: .holding(until: Date().addingTimeInterval(60), reason: "offline"))?.cause == nil)
    }

    @Test("the spent budget points at Usage")
    func budget() throws {
        let cause = try #require(waiting(overBudget: true)?.cause)
        #expect(cause.link == .usage)
        #expect(cause.link.section == .usage)
        #expect(!cause.isProblem)
    }

    @Test("an on-hold count alone names no cause")
    func onHoldNoCause() {
        #expect(waiting(pending: 0, onHold: 4, overBudget: true)?.cause == nil)
    }
}
