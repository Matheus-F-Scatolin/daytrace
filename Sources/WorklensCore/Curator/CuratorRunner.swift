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
    /// The `app_state` key holding the look-alike pairs and entities already offered to the
    /// model (item id → local day), so the same ones are not sent again every run.
    public static let offeredKey = "curator_offered"
    /// The `app_state` key holding the project keys a first grouping pass is due for (#52): the
    /// migration writes it when a plan is connected, each run offers up to
    /// `CuratorWorkList.maxGroupingReview` of them and takes off those it saw through, and the last takes the key away.
    public static let groupingDueKey = "curator_grouping_due"
    /// How long an offered item the model passed on is left out.
    public static let reofferDays = 7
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
    /// The PROJECT_* thresholds (#52): the curator's search, work list and statuses read projects
    /// by the same rule Settings and the MCP tools do.
    private let lifecycle: LifecycleSettings
    private let now: @Sendable () -> Date

    public init(
        db: Database, taxonomy: TaxonomyStore, model: (any CuratorModel)?, settings: Settings = Settings(),
        timeZone: TimeZone = .current, tick: TimeInterval = TimeInterval(DayAccounting.BaseIntervals.shipped.capture),
        lifecycle: LifecycleSettings = .default, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.db = db
        self.taxonomy = taxonomy
        self.model = model
        self.settings = settings
        self.timeZone = timeZone
        self.tick = tick
        self.lifecycle = lifecycle
        self.now = now
    }

    /// The runner for this configuration: on the plans connected, in order, or one that never runs.
    public init(
        db: Database, taxonomy: TaxonomyStore, config: Config, cli: any SubscriptionCLI = SubscriptionCLIRunner(),
        timeZone: TimeZone = .current, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.init(
            db: db, taxonomy: taxonomy, model: CuratorModels.make(config: config, cli: cli, now: now),
            timeZone: timeZone, tick: TimeInterval(config.captureIntervalSeconds),
            lifecycle: LifecycleSettings(config: config), now: now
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
        let dropped = try dropOverruledRules(limit: settings.writeCap)
        outcome.rulesDropped = dropped.count
        outcome.changes += dropped
        // The drops count toward the run's cap like the model's own writes.
        outcome.writes = dropped.count
        if dropped.count >= settings.writeCap {
            outcome.capReached = true
            return outcome
        }

        let offered = try recentlyOffered()
        guard let built = try workList(days: days)?.excluding(Set(offered.keys)), !built.isEmpty else { return outcome }
        let scope = CuratorTools.Scope(
            days: days,
            stretches: Dictionary(uniqueKeysWithValues: built.stretches.map { ($0.id, (from: $0.from, to: $0.to)) }),
            rules: Dictionary(uniqueKeysWithValues: built.weakRules.map { ($0.handle, $0.id) }),
            dryRun: settings.dryRun
        )
        let tools = CuratorTools(db: db, taxonomy: taxonomy, scope: scope, timeZone: timeZone, tick: tick, now: now,
            lifecycle: lifecycle
        )
        let ledger = LLMCallStore(db)
        var transcript: [String] = []
        var writes = dropped.count

        // #52: where the projects up for a grouping check sat before the run, and whether the
        // model got to the end of the list, so only the ones it saw through come off it.
        let groupsBefore = groups(of: built.groupingReview)
        var finished = false
        let today = DayBoundaries.dayString(now(), timeZone: timeZone)
        for round in 1...max(1, settings.roundLimit) {
            let prompt = Self.prompt(
                workList: built.render(
                    taxonomy: taxonomy.current, timeZone: timeZone, today: today, settings: lifecycle
                ), transcript: transcript,
                round: round, rounds: settings.roundLimit, writesLeft: settings.writeCap - writes
            )
            let request = CuratorRequest(
                systemInstruction: CuratorPrompt.systemInstruction, userPrompt: prompt, schema: CuratorPrompt.schema
            )
            let response: DescribeResponse
            do {
                response = try await model.complete(request)
            } catch {
                var failed = model.takeFailedAttempts()
                if failed.isEmpty {
                    failed = [CuratorModelFailure(
                        provider: model.provider, model: model.model, error: ClaudeDescriber.errorClass(error)
                    )]
                }
                for attempt in failed { try? recordFailure(attempt, in: ledger) }
                throw error
            }
            // A plan passed over on the way to this answer is one row of its own.
            for attempt in model.takeFailedAttempts() { try recordFailure(attempt, in: ledger) }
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
            guard !reply.calls.isEmpty else {
                finished = true
                break
            }

            var results: [String] = []
            for (index, call) in reply.calls.prefix(settings.callsPerRound).enumerated() {
                outcome.calls += 1
                // A call that needs more lines than are left (a group with its projects) is
                // refused whole by the tools, so the cap is never passed.
                let result = try tools.run(call, writesLeft: settings.writeCap - writes)
                if call.tool.writes, result.ok {
                    writes += result.changes.count
                    outcome.changes += result.changes
                }
                if writes >= settings.writeCap { outcome.capReached = true }
                if !result.ok { outcome.refused += 1 }
                results.append("\(index + 1). \(call.tool.rawValue): \(result.text)")
            }
            if reply.unknownTools > 0 { results.append("\(reply.unknownTools) calls named no known tool and were skipped.") }
            transcript.append("Round \(round) results:\n" + results.joined(separator: "\n"))
            if reply.done { finished = true }
            if reply.done || outcome.capReached { break }
        }
        outcome.writes = writes
        if !settings.dryRun, outcome.rounds > 0 {
            try remember(offered: offered, adding: built.offeredItems)
            try groupingReviewed(built.groupingReview, finished: finished, groupsBefore: groupsBefore)
        }
        Log.curator.debug("curator run: \(outcome.rounds) rounds, \(outcome.calls) calls, \(writes) writes, \(outcome.refused) refused")
        return outcome
    }

    private func recordFailure(_ attempt: CuratorModelFailure, in ledger: LLMCallStore) throws {
        try ledger.insert(LLMCall(
            provider: attempt.provider, model: attempt.model, purpose: .curator, error: attempt.error, createdAt: now()
        ))
    }

    /// Whether a failed run's backoff still holds: the learner may stand in meanwhile.
    public static func isBackingOff(db: Database, now: Date = Date()) -> Bool {
        guard let until = try? AppStateStore(db).getDate(backoffKey) else { return false }
        return until > now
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
        var list = CuratorWorkList.build(
            days: days, frames: frames, tallies: tallies, taxonomy: taxonomy.current,
            assignments: try ProjectAssignmentStore(db).overlapping(from: start, to: end),
            votes: try RuleVoteStore(db).totals(), now: now(), timeZone: timeZone
        )
        let known = Set(taxonomy.current.projectList.map(\.key))
        list.groupingReview = Array(try groupingDue().filter(known.contains).prefix(CuratorWorkList.maxGroupingReview))
        return list
    }

    /// The project keys a first grouping pass is still due for (#52), in the migration's order.
    func groupingDue() throws -> [String] {
        try AppStateStore(db).getCodable(Self.groupingDueKey) ?? []
    }

    /// Each project's group now, by key.
    private func groups(of keys: [String]) -> [String: String] {
        let wanted = Set(keys)
        var result: [String: String] = [:]
        for entry in taxonomy.current.projectList where wanted.contains(entry.key) {
            result[entry.key] = entry.group ?? ""
        }
        return result
    }

    /// Takes the projects one run offered off the grouping list, with any the catalog no longer
    /// has; the key goes when nothing is left. Only a run that ended on its own (the model said
    /// done, or asked for nothing more) takes every offered project off: one that hit the write
    /// cap or got an answer it could not read takes off only those the model moved, and the rest
    /// wait for the next run.
    private func groupingReviewed(_ offered: [String], finished: Bool, groupsBefore: [String: String]) throws {
        let due = try groupingDue()
        guard !due.isEmpty else { return }
        let known = Set(taxonomy.current.projectList.map(\.key))
        let groupsAfter = groups(of: offered)
        let reviewed = finished ? Set(offered) : Set(offered.filter { groupsAfter[$0] != groupsBefore[$0] })
        let left = due.filter { !reviewed.contains($0) && known.contains($0) }
        let state = AppStateStore(db)
        if left.isEmpty {
            try state.delete(Self.groupingDueKey)
        } else if left != due {
            try state.setCodable(Self.groupingDueKey, left)
        }
    }

    /// The items offered within the last `reofferDays` days.
    func recentlyOffered() throws -> [String: String] {
        let stored: [String: String] = try AppStateStore(db).getCodable(Self.offeredKey) ?? [:]
        let today = DayBoundaries.dayString(now(), timeZone: timeZone)
        guard let cutoff = DayBoundaries.shift(day: today, by: -Self.reofferDays, timeZone: timeZone) else { return stored }
        return stored.filter { $0.value > cutoff }
    }

    private func remember(offered: [String: String], adding items: [String]) throws {
        guard !items.isEmpty else { return }
        var next = offered
        let today = DayBoundaries.dayString(now(), timeZone: timeZone)
        for item in items { next[item] = today }
        try AppStateStore(db).setCodable(Self.offeredKey, next)
    }

    /// Drops every rule the describer overruled over enough answers, through the editor (one
    /// change line each), and clears its votes. In a dry run, plans the drops and keeps the votes.
    func dropOverruledRules(limit: Int = .max) throws -> [CatalogChange] {
        let votes = try RuleVoteStore(db).totals()
        guard !votes.isEmpty else { return [] }
        let editor = CatalogEditor(db: db, taxonomy: taxonomy, timeZone: timeZone, now: now)
        var changes: [CatalogChange] = []
        // A rule you wrote stays whatever the describer says: your word wins, as an assignment does.
        // So does the "never again" rule an undo leaves.
        for rule in taxonomy.current.catalogRuleList
        where CuratorTools.mayDrop(rule) && votes[rule.id]?.isOverruled() == true {
            guard changes.count < limit else { break }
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
