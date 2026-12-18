import Foundation

/// Runs the curator (#51): the agent on your Claude or ChatGPT plan that keeps the project list
/// right without asking you anything.
///
/// **When.** A catch-up job, like `ProjectCatalog.learnIfDue`: on each housekeeping pass, every
/// ended local day after the last one curated is curated in order, once its describe backlog is
/// done; the pass stops at the first day still being described and picks it up next time. A day
/// with nothing captured is passed over without a call. Once caught up, a light pass every
/// `lightInterval` looks at today's unknowns. A first run curates yesterday only, and a long gap
/// is caught up over at most `maxCatchUpDays` days.
///
/// **Without a plan** (`CuratorModels.canRun` false) nothing runs: no call, no write, no state.
///
/// **One run** first drops the rules the describer overruled (`RuleVoteStore.Totals.isOverruled`)
/// through the editor, no model needed, and clears their votes. Then, when the work list is not
/// empty, up to `roundLimit` rounds: the model answers `{calls, done}`, the tools run, and the
/// results go back in the next round's prompt. Writes stop at `writeCap`; a dry run checks and
/// plans every write and saves nothing, the curated day included. Each round is one row in
/// `llm_calls` with purpose `curator`. The prompt carries the describer's text, names, minutes
/// and days, never a picture, a window title or a URL; the log carries counts.
public struct CuratorRunner: Sendable {
    /// The `app_state` key holding the last local day curated (`YYYY-MM-DD`).
    public static let lastCuratedKey = "curator_curated_day"
    /// The `app_state` key holding the instant of the last light pass, ISO 8601.
    public static let lastLightPassKey = "curator_light_pass"
    /// The `app_state` key holding the instant before which a failed run is not tried again.
    public static let backoffKey = "curator_backoff_until"
    public static let lightInterval: TimeInterval = 4 * 60 * 60
    public static let backoffInterval: TimeInterval = 60 * 60
    public static let maxCatchUpDays = 7

    public struct Settings: Sendable, Equatable {
        public var roundLimit: Int
        public var writeCap: Int
        /// Calls read from one answer; the rest are ignored.
        public var callsPerRound: Int
        public var dryRun: Bool

        public init(roundLimit: Int = 4, writeCap: Int = 20, callsPerRound: Int = 25, dryRun: Bool = false) {
            self.roundLimit = roundLimit
            self.writeCap = writeCap
            self.callsPerRound = callsPerRound
            self.dryRun = dryRun
        }
    }

    /// What one run did: counts, and the change lines for tests and the CLI. In a dry run the
    /// writes and lines are the planned ones (each line with id 0).
    public struct RunOutcome: Sendable, Equatable {
        public var days: [String]
        public var rounds = 0
        public var calls = 0
        public var writes = 0
        public var refused = 0
        public var rulesDropped = 0
        public var capReached = false
        public var changes: [CatalogChange] = []

        public init(days: [String]) { self.days = days }
    }

    /// What one `runIfDue` did.
    public struct Outcome: Sendable, Equatable {
        public var ran = false
        /// The ended days curated this pass, in order.
        public var daysCurated: [String] = []
        /// The first ended day left because it is still being described.
        public var waitingOn: String?
        public var lightPass = false
        public var runs: [RunOutcome] = []

        public init() {}

        public var writes: Int { runs.reduce(0) { $0 + $1.writes } }
        public var rounds: Int { runs.reduce(0) { $0 + $1.rounds } }
        public var rulesDropped: Int { runs.reduce(0) { $0 + $1.rulesDropped } }
    }

    private let db: Database
    private let taxonomy: TaxonomyStore
    private let model: (any CuratorModel)?
    private let settings: Settings
    private let timeZone: TimeZone
    private let tick: TimeInterval
    private let now: @Sendable () -> Date

    public init(
        db: Database, taxonomy: TaxonomyStore, model: (any CuratorModel)?, settings: Settings = Settings(),
        timeZone: TimeZone = .current, tick: TimeInterval = TimeInterval(DayAccounting.BaseIntervals.shipped.capture),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.db = db
        self.taxonomy = taxonomy
        self.model = model
        self.settings = settings
        self.timeZone = timeZone
        self.tick = tick
        self.now = now
    }

    /// The runner for this configuration: on the first plan connected, or one that never runs.
    public init(
        db: Database, taxonomy: TaxonomyStore, config: Config, cli: any SubscriptionCLI = SubscriptionCLIRunner(),
        timeZone: TimeZone = .current, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.init(
            db: db, taxonomy: taxonomy, model: CuratorModels.make(config: config, cli: cli, now: now),
            timeZone: timeZone, tick: TimeInterval(config.captureIntervalSeconds), now: now
        )
    }

    /// Whether a plan is connected to run on.
    public var canRun: Bool { model != nil }

    private var evidence: CuratorEvidence { CuratorEvidence(db: db, timeZone: timeZone, tick: tick) }

    // MARK: Schedule

    /// The ended local days not yet curated, oldest first.
    public func dueDays() throws -> [String] {
        let today = DayBoundaries.dayString(now(), timeZone: timeZone)
        guard let yesterday = DayBoundaries.shift(day: today, by: -1, timeZone: timeZone),
              let earliest = DayBoundaries.shift(day: today, by: -Self.maxCatchUpDays, timeZone: timeZone)
        else { return [] }
        var day = yesterday
        if let last = try AppStateStore(db).get(Self.lastCuratedKey),
           let next = DayBoundaries.shift(day: last, by: 1, timeZone: timeZone) {
            day = max(next, earliest)
        }
        var days: [String] = []
        while day <= yesterday {
            days.append(day)
            guard let next = DayBoundaries.shift(day: day, by: 1, timeZone: timeZone) else { break }
            day = next
        }
        return days
    }

    /// Catches up, then the light pass when due. Nothing without a plan, or while a failed run's
    /// backoff lasts. A model failure stores the backoff and is thrown; the days curated before it
    /// stay curated.
    @discardableResult
    public func runIfDue() async throws -> Outcome {
        var outcome = Outcome()
        guard model != nil else { return outcome }
        let state = AppStateStore(db)
        if let until = try state.getDate(Self.backoffKey), until > now() { return outcome }
        outcome.ran = true
        do {
            for day in try dueDays() {
                if try evidence.pendingFrames(day: day) > 0 {
                    outcome.waitingOn = day
                    break
                }
                outcome.runs.append(try await curate(days: [day]))
                outcome.daysCurated.append(day)
                if !settings.dryRun { try state.set(Self.lastCuratedKey, day) }
            }
            if outcome.waitingOn == nil, try lightPassDue() {
                let today = DayBoundaries.dayString(now(), timeZone: timeZone)
                outcome.runs.append(try await curate(days: [today]))
                outcome.lightPass = true
                if !settings.dryRun { try state.setDate(Self.lastLightPassKey, now()) }
            }
        } catch {
            if !settings.dryRun { try? state.setDate(Self.backoffKey, now().addingTimeInterval(Self.backoffInterval)) }
            throw error
        }
        Log.curator.info(
            "curator: \(outcome.daysCurated.count) days, light pass \(outcome.lightPass), \(outcome.rounds) rounds, "
                + "\(outcome.writes) writes, \(outcome.rulesDropped) rules dropped"
        )
        return outcome
    }

    func lightPassDue() throws -> Bool {
        guard let last = try AppStateStore(db).getDate(Self.lastLightPassKey) else { return true }
        return now().timeIntervalSince(last) >= Self.lightInterval
    }

    // MARK: One run

    /// Curates `days` now, whether due or not: overruled rules first, then the model's rounds.
    public func curate(days: [String]) async throws -> RunOutcome {
        var outcome = RunOutcome(days: days)
        guard let model else { return outcome }
        let dropped = try dropOverruledRules()
        outcome.rulesDropped = dropped.count
        outcome.changes += dropped
        outcome.writes += dropped.count

        guard let built = try workList(days: days), !built.isEmpty else { return outcome }
        let scope = CuratorTools.Scope(
            days: days,
            stretches: Dictionary(uniqueKeysWithValues: built.stretches.map { ($0.id, (from: $0.from, to: $0.to)) }),
            dryRun: settings.dryRun
        )
        let tools = CuratorTools(db: db, taxonomy: taxonomy, scope: scope, timeZone: timeZone, tick: tick, now: now)
        let ledger = LLMCallStore(db)
        var transcript: [String] = []
        var writes = 0

        for round in 1...max(1, settings.roundLimit) {
            let prompt = Self.prompt(
                workList: built.render(taxonomy: taxonomy.current, timeZone: timeZone), transcript: transcript,
                round: round, rounds: settings.roundLimit, writesLeft: settings.writeCap - writes
            )
            let request = CuratorRequest(
                systemInstruction: CuratorPrompt.systemInstruction, userPrompt: prompt, schema: CuratorPrompt.schema
            )
            let response: DescribeResponse
            do {
                response = try await model.complete(request)
            } catch {
                try? ledger.insert(LLMCall(
                    provider: model.provider, model: model.model, purpose: .curator,
                    error: ClaudeDescriber.errorClass(error), createdAt: now()
                ))
                throw error
            }
            try ledger.insert(LLMCall(
                provider: response.provider ?? model.provider, model: response.model, purpose: .curator,
                promptTokens: response.usage.promptTokens, outputTokens: response.usage.outputTokens,
                thoughtTokens: response.usage.thoughtTokens, cachedTokens: response.usage.cachedTokens,
                costUsd: response.costUSD, latencyMs: response.latencyMs, httpStatus: 200, frames: 0, createdAt: now()
            ))
            outcome.rounds += 1

            let reply: CuratorReply
            do {
                reply = try CuratorReply.decode(response.json)
            } catch {
                Log.curator.warn("curator answer did not decode; stopping this run")
                break
            }
            guard !reply.calls.isEmpty else { break }

            var results: [String] = []
            for (index, call) in reply.calls.prefix(settings.callsPerRound).enumerated() {
                outcome.calls += 1
                let result: CuratorToolResult
                if call.tool.writes, writes >= settings.writeCap {
                    outcome.capReached = true
                    result = .refused("this run's write cap is reached")
                } else {
                    result = try tools.run(call)
                    if call.tool.writes, result.ok {
                        writes += result.changes.count
                        outcome.changes += result.changes
                    }
                }
                if !result.ok { outcome.refused += 1 }
                results.append("\(index + 1). \(call.tool.rawValue): \(result.text)")
            }
            if reply.unknownTools > 0 { results.append("\(reply.unknownTools) calls named no known tool and were skipped.") }
            transcript.append("Round \(round) results:\n" + results.joined(separator: "\n"))
            if reply.done || outcome.capReached { break }
        }
        outcome.writes += writes
        Log.curator.debug("curator run: \(outcome.rounds) rounds, \(outcome.calls) calls, \(writes) writes, \(outcome.refused) refused")
        return outcome
    }

    /// The work list for `days`, or nil when none of them can be read.
    func workList(days: [String]) throws -> CuratorWorkList? {
        let ranges = days.compactMap { DayBoundaries.range(day: $0, timeZone: timeZone) }
        guard let start = ranges.map(\.start).min(), let end = ranges.map(\.end).max(), let last = days.max(),
              let windowFirst = DayBoundaries.shift(day: last, by: -(CuratorWorkList.hintWindowDays - 1), timeZone: timeZone),
              let windowStart = DayBoundaries.range(day: windowFirst, timeZone: timeZone)?.start
        else { return nil }
        let frames = try evidence.frames(from: start, to: min(end, now()))
        let tallies = try evidence.hintTallies(from: windowStart, to: end)
        return CuratorWorkList.build(
            days: days, frames: frames, tallies: tallies, taxonomy: taxonomy.current,
            assignments: try ProjectAssignmentStore(db).overlapping(from: start, to: end),
            votes: try RuleVoteStore(db).totals(), now: now(), timeZone: timeZone
        )
    }

    /// Drops every rule the describer overruled over enough answers, through the editor (one
    /// change line each), and clears its votes. In a dry run, plans the drops and keeps the votes.
    func dropOverruledRules() throws -> [CatalogChange] {
        let votes = try RuleVoteStore(db).totals()
        guard !votes.isEmpty else { return [] }
        let editor = CatalogEditor(db: db, taxonomy: taxonomy, timeZone: timeZone, now: now)
        var changes: [CatalogChange] = []
        for rule in taxonomy.current.catalogRuleList where votes[rule.id]?.isOverruled() == true {
            do {
                changes.append(try editor.apply(.dropRule(id: rule.id), actor: .curator, dryRun: settings.dryRun))
                if !settings.dryRun { try RuleVoteStore(db).clear(ruleID: rule.id) }
            } catch let error as CatalogEditorError {
                Log.curator.debug("could not drop an overruled rule: \(error)")
            }
        }
        if !changes.isEmpty { Log.curator.info("curator: dropped \(changes.count) overruled rules") }
        return changes
    }

    static func prompt(workList: String, transcript: [String], round: Int, rounds: Int, writesLeft: Int) -> String {
        var parts = [workList]
        parts += transcript
        parts.append(
            "This is round \(round) of \(rounds). You may make \(max(0, writesLeft)) more changes in this run. "
                + "Answer with the JSON object only."
        )
        return parts.joined(separator: "\n\n")
    }
}
