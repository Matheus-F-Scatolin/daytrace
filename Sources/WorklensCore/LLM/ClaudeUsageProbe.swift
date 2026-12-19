import Foundation

/// Reads how full the Claude plan is without summarizing anything: `claude -p /usage`.
///
/// Every summary through the plan brings a reading (`rate_limit_event`), but once a window is at
/// the threshold Daytrace stops summarizing through it (`PlanHeadroom`), so the card would freeze
/// at its last number until that window resets, and say "No reading" after a reset while you are
/// away. `/usage` is answered by the CLI itself, with no model call and no tokens (verified on
/// `claude` 2.1.326 on 2026-12-19: the answer's model is `<synthetic>`, its cost 0, about two
/// seconds), so it can run whenever the summaries are not bringing readings in.
///
/// The flags are `ClaudeDescriber.arguments`' isolation minus `--disable-slash-commands`, which
/// would turn `/usage` off ("/usage isn't available in this environment"). If a later CLI ever
/// sends `/usage` to a model instead of answering it, `read` returns nothing and the probe stops
/// asking for the rest of the launch (`refused`).
public final class ClaudeUsageProbe: @unchecked Sendable {
    /// How long a reading is fresh: no probe while summaries are bringing readings in.
    public static let freshFor: TimeInterval = 10 * 60
    /// How often the app asks whether a probe is due.
    public static let checkEvery: TimeInterval = 5 * 60
    /// `/usage` answers in about two seconds; anything past this is stuck.
    public static let timeout: TimeInterval = 30
    /// The model the CLI's answer names when it answered on its own.
    static let localModel = "<synthetic>"

    private let cli: any SubscriptionCLI
    private let workspace: SubscriptionWorkspace
    private let now: @Sendable () -> Date
    private let state = LockedBox(false)

    public init(cli: any SubscriptionCLI, workspace: SubscriptionWorkspace, now: @escaping @Sendable () -> Date = { Date() }) {
        self.cli = cli
        self.workspace = workspace
        self.now = now
    }

    /// True once the CLI answered `/usage` through a model; no probe runs again this launch.
    public var refused: Bool { state.withLock { $0 } }

    /// Whether a probe is worth running: no reading yet, or the last one is older than `freshFor`.
    public static func isDue(_ reading: ClaudePlanReading?, now: Date) -> Bool {
        guard let reading else { return true }
        return now.timeIntervalSince(reading.observedAt) >= freshFor
    }

    /// Everything after `claude`. `haiku` and the one-word instruction only matter if a CLI ever
    /// hands `/usage` to a model, so that mistake costs as little as it can, once.
    public static let arguments: [String] = [
        "-p", "/usage",
        "--output-format", "stream-json",
        "--verbose",
        "--model", "haiku",
        "--system-prompt", "Answer with one word.",
        "--max-turns", "1",
        "--tools", "",
        "--strict-mcp-config",
        "--setting-sources", "",
        "--settings", #"{"autoMemoryEnabled":false}"#,
        "--no-session-persistence",
    ]

    /// The plan as `/usage` reports it, or nil when the CLI is missing, signed out, or answered
    /// with something this cannot read.
    public func read() async -> ClaudePlanReading? {
        guard !refused, let executable = cli.locate(.claude) else { return nil }
        do {
            try workspace.prepare()
            let output = try await cli.run(CLIInvocation(
                executable: executable, arguments: Self.arguments,
                workingDirectory: workspace.emptyDirectory, timeout: Self.timeout
            ))
            let answer = Self.answer(in: output.stdoutText)
            if let model = answer.model, model != Self.localModel {
                state.withLock { $0 = true }
                Log.describe.warn("claude answered /usage through a model; not asking again until relaunch")
                return nil
            }
            guard output.status == 0, let text = answer.text else { return nil }
            let instant = now()
            return Self.parse(text, now: instant)
        } catch {
            Log.describe.debug("claude /usage did not answer: \(ClaudeDescriber.errorClass(error))")
            return nil
        }
    }

    /// The model the answer names and the answer's text, from the stream-json events.
    static func answer(in stream: String) -> (model: String?, text: String?) {
        var model: String?
        var text: String?
        for line in stream.split(whereSeparator: \.isNewline) {
            guard let event = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)) else { continue }
            switch event["type"]?.stringValue {
            case "assistant":
                if model == nil || model == localModel { model = event["message"]?["model"]?.stringValue ?? model }
            case "result":
                text = event["result"]?.stringValue
            default:
                continue
            }
        }
        return (model, text)
    }

    // MARK: - Reading the text

    /// The windows in `/usage`'s text, as `claude` 2.1.326 wrote them on 2026-12-19:
    ///
    ///     Current session: 3% used · resets Dec 19 at 2:10pm (America/Sao_Paulo)
    ///     Current week (all models): 89% used · resets Dec 22 at 6pm (America/Sao_Paulo)
    ///     Current week (Fable): 36% used · resets Dec 22 at 6pm (America/Sao_Paulo)
    ///
    /// `Current session` is the five-hour window, `all models` the weekly one, and a named model
    /// its own weekly cap (`seven_day_fable`). Lines it does not know are left out; nil when no
    /// line could be read.
    public static func parse(_ text: String, now: Date, timeZone: TimeZone = .current) -> ClaudePlanReading? {
        var windows: [ClaudePlanReading.Window] = []
        for line in text.split(whereSeparator: \.isNewline) {
            guard let match = line.wholeMatch(of: lineRegex) else { continue }
            let label = String(match.1)
            let name: String
            if label == "Current session" {
                name = "five_hour"
            } else if let model = match.2.map(String.init) {
                name = model.lowercased() == "all models" ? "seven_day" : ClaudePlanReading.modelWindow(model)
            } else {
                continue
            }
            guard let percent = Double(match.3), !windows.contains(where: { $0.name == name }) else { continue }
            let resetsAt = match.4.flatMap { resetDate(String($0), now: now, timeZone: timeZone) }
            windows.append(.init(name: name, utilization: percent / 100, resetsAt: resetsAt))
        }
        guard !windows.isEmpty else { return nil }
        return ClaudePlanReading(windows: windows, observedAt: now)
    }

    nonisolated(unsafe) private static let lineRegex =
        #/\s*(Current session|Current week(?: \(([^)]+)\))?)\s*:\s*(\d+(?:\.\d+)?)%\s*used(?:\s*·\s*resets\s+(.+?))?\s*/#

    nonisolated(unsafe) private static let resetRegex =
        #/(?:([A-Za-z]{3})[a-z]*\.? (\d{1,2})(?:,? (\d{4}))?,? at )?(\d{1,2})(?::(\d{2}))?\s*([ap]m)(?:\s*\(([^)]+)\))?/#
        .ignoresCase()

    /// `Dec 19 at 2:10pm (America/Sao_Paulo)`, `6pm (Europe/London)`: in the zone it names (the
    /// Mac's when it names none). With no year, the next such day; with no day, the next such
    /// clock.
    static func resetDate(_ text: String, now: Date, timeZone: TimeZone) -> Date? {
        guard let match = text.wholeMatch(of: resetRegex), var hour = Int(match.4) else { return nil }
        let minute = match.5.flatMap { Int($0) } ?? 0
        let pm = match.6.lowercased() == "pm"
        guard (1...12).contains(hour), (0...59).contains(minute) else { return nil }
        if hour == 12 { hour = 0 }
        if pm { hour += 12 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = match.7.flatMap { TimeZone(identifier: String($0)) } ?? timeZone
        var parts = calendar.dateComponents([.year, .month, .day], from: now)
        parts.hour = hour
        parts.minute = minute
        if let month = match.1 {
            guard let index = months.firstIndex(of: month.lowercased()), let day = match.2.flatMap({ Int($0) }) else { return nil }
            parts.month = index + 1
            parts.day = day
            if let year = match.3.flatMap({ Int($0) }) {
                parts.year = year
                return calendar.date(from: parts)
            }
            guard var date = calendar.date(from: parts) else { return nil }
            if date < now.addingTimeInterval(-86_400) {
                parts.year = (parts.year ?? 0) + 1
                date = calendar.date(from: parts) ?? date
            }
            return date
        }
        guard var date = calendar.date(from: parts) else { return nil }
        if date < now.addingTimeInterval(-60) { date = calendar.date(byAdding: .day, value: 1, to: date) ?? date }
        return date
    }

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
}
