import Foundation
import Testing
@testable import WorklensCore

@Suite("Claude plan through /usage")
struct ClaudeUsageProbeTests {
    private let saoPaulo = TimeZone(identifier: "America/Sao_Paulo")!
    /// Saturday 19 December 2026, 12:00 in São Paulo (15:00 UTC).
    private let now = Date(timeIntervalSince1970: 1_797_692_400)

    /// The answer `claude` 2.1.326 gave on 2026-12-19, trimmed after the windows.
    private let usage = """
    You are currently using your subscription to power your Claude Code usage

    Current session: 3% used · resets Dec 19 at 2:10pm (America/Sao_Paulo)
    Current week (all models): 89% used · resets Dec 22 at 6pm (America/Sao_Paulo)
    Current week (Fable): 36% used · resets Dec 22 at 6pm (America/Sao_Paulo)

    What's contributing to your usage?
    Last 24h · 4035 requests · 10 sessions
      59%  Start fresh when you switch tasks · run /clear
    """

    private func date(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        return formatter.date(from: text)!
    }

    private func stream(model: String, result: String) -> String {
        let escaped = result.replacingOccurrences(of: "\n", with: "\\n")
        return """
        {"type":"system","subtype":"init","model":"claude-haiku-5-5"}
        {"type":"assistant","message":{"model":"\(model)","role":"assistant","content":[{"type":"text","text":"\(escaped)"}]}}
        {"type":"result","subtype":"success","is_error":false,"result":"\(escaped)","total_cost_usd":0}
        """
    }

    private func workspace() -> SubscriptionWorkspace {
        SubscriptionWorkspace(dataDir: FileManager.default.temporaryDirectory
            .appendingPathComponent("usage-probe-\(UUID().uuidString)"))
    }

    @Test("reads the session, the week and a model's week, with their resets")
    func parse() throws {
        let reading = try #require(ClaudeUsageProbe.parse(usage, now: now, timeZone: .gmt))
        #expect(reading.windows.map(\.name) == ["five_hour", "seven_day", "seven_day_fable"])
        #expect(reading.windows.map(\.utilization) == [0.03, 0.89, 0.36])
        #expect(reading.windows[0].resetsAt == date("2026-12-19T17:10:00Z"))
        #expect(reading.windows[1].resetsAt == date("2026-12-22T21:00:00Z"))
        #expect(reading.observedAt == now)
    }

    @Test("a reset with no day is the next such clock; one with no zone is the Mac's")
    func resetShapes() {
        #expect(ClaudeUsageProbe.resetDate("2:10pm (America/Sao_Paulo)", now: now, timeZone: .gmt)
            == date("2026-12-19T17:10:00Z"))
        #expect(ClaudeUsageProbe.resetDate("11am", now: now, timeZone: saoPaulo)
            == date("2026-12-20T14:00:00Z"))
        #expect(ClaudeUsageProbe.resetDate("12am", now: now, timeZone: saoPaulo)
            == date("2026-12-20T03:00:00Z"))
        #expect(ClaudeUsageProbe.resetDate("Jan 2 at 9:30am", now: now, timeZone: saoPaulo)
            == date("2027-01-02T12:30:00Z"))
        #expect(ClaudeUsageProbe.resetDate("in a while", now: now, timeZone: saoPaulo) == nil)
    }

    @Test("a line without a reset still reads; text with no window reads as nothing")
    func partial() throws {
        let reading = try #require(ClaudeUsageProbe.parse("Current session: 0% used", now: now))
        #expect(reading.windows == [.init(name: "five_hour", utilization: 0, resetsAt: nil)])
        #expect(ClaudeUsageProbe.parse("/usage isn't available in this environment.", now: now) == nil)
    }

    @Test("model windows are named after the model and never pause Daytrace")
    func modelWindows() throws {
        #expect(ClaudePlanReading.modelWindow("Fable") == "seven_day_fable")
        #expect(ClaudePlanReading.modelWindow("Sonnet only") == "seven_day_sonnet")
        #expect(ClaudePlanReading.model(ofWindow: "seven_day_fable") == "Fable")
        #expect(ClaudePlanReading.model(ofWindow: "seven_day") == nil)
        let full = ClaudePlanReading(
            windows: [.init(name: "seven_day_fable", utilization: 0.95, resetsAt: now.addingTimeInterval(86_400))],
            observedAt: now
        )
        #expect(PlanHeadroom.hold(full.rateLimits, observedAt: now, stops: PlanStops(), now: now) == nil)
        let meter = try #require(PlanMeter.claude(
            full, model: "fable", stops: PlanStops(), now: now, timeZone: .gmt))
        #expect(meter.windows[0].label == "This week, Fable")
        #expect(!meter.windows[0].atStop)
        #expect(meter.windows[0].stop == nil && meter.windows[0].stopLine == nil)
    }

    @Test("a summary's reading keeps the model windows only /usage reports, until they reset")
    func carryingOver() {
        let probed = ClaudeUsageProbe.parse(usage, now: now, timeZone: .gmt)
        let later = now.addingTimeInterval(600)
        let summary = ClaudePlanReading(
            windows: [.init(name: "five_hour", utilization: 0.05, resetsAt: nil),
                      .init(name: "seven_day", utilization: 0.9, resetsAt: nil)],
            observedAt: later
        )
        let merged = summary.carrying(over: probed)
        #expect(merged.windows.map(\.name) == ["five_hour", "seven_day", "seven_day_fable"])
        #expect(merged.windows[1].utilization == 0.9)
        #expect(merged.observedAt == later)
        let afterReset = ClaudePlanReading(windows: summary.windows, observedAt: date("2026-12-23T00:00:00Z"))
        #expect(afterReset.carrying(over: probed).windows.count == 2)
    }

    @Test("a probe is due with no reading or a reading ten minutes old")
    func due() {
        #expect(ClaudeUsageProbe.isDue(nil, now: now))
        let reading = ClaudePlanReading(windows: [], observedAt: now)
        #expect(!ClaudeUsageProbe.isDue(reading, now: now.addingTimeInterval(9 * 60)))
        #expect(ClaudeUsageProbe.isDue(reading, now: now.addingTimeInterval(10 * 60)))
    }

    @Test("runs /usage isolated, with slash commands left on")
    func invocation() async throws {
        let text = "Current session: 3% used · resets Dec 19 at 2:10pm (America/Sao_Paulo)"
        let cli = FakeSubscriptionCLI { _ in CLIOutput(status: 0, stdout: Data(stream(model: "<synthetic>", result: text).utf8)) }
        let instant = now
        let probe = ClaudeUsageProbe(cli: cli, workspace: workspace(), now: { instant })
        let reading = try #require(await probe.read())
        #expect(reading.windows.map(\.name) == ["five_hour"])
        let arguments = try #require(cli.invocations.first?.arguments)
        #expect(arguments.starts(with: ["-p", "/usage"]))
        #expect(arguments.contains("--strict-mcp-config"))
        #expect(arguments.contains("--no-session-persistence"))
        #expect(!arguments.contains("--disable-slash-commands"))
        #expect(!probe.refused)
    }

    @Test("an answer from a model is never read, and the probe stops asking")
    func modelAnswer() async {
        let text = "Current session: 3% used"
        let cli = FakeSubscriptionCLI { _ in CLIOutput(status: 0, stdout: Data(stream(model: "claude-haiku-5-5", result: text).utf8)) }
        let probe = ClaudeUsageProbe(cli: cli, workspace: workspace())
        #expect(await probe.read() == nil)
        #expect(probe.refused)
        #expect(await probe.read() == nil)
        #expect(cli.invocations.count == 1)
    }

    @Test("no claude on this Mac, no call")
    func notInstalled() async {
        let cli = FakeSubscriptionCLI(installed: false) { _ in CLIOutput(status: 0) }
        let probe = ClaudeUsageProbe(cli: cli, workspace: workspace())
        #expect(await probe.read() == nil)
        #expect(cli.invocations.isEmpty)
    }
}
