import Foundation

/// What each way of summarizing looks like to the person: the welcome window's three cards and
/// Settings → Connections' three rows, built from one list rather than a hard-coded "Gemini".
///
/// Everything here is a pure function of the configuration and of what `claude auth status` or
/// `codex login status` last said, so the four states of a card, the order sentence and the
/// edits Connect, Disconnect and the arrows make to `SUMMARY_PROVIDERS` are all testable without
/// a window. Daytrace never signs either command in or out: Connect adds a name to the list once
/// the command says it is signed in with a plan, and Disconnect takes the name out again.
public struct SummaryConnection: Sendable, Equatable, Identifiable {
    /// Where a provider stands, in the order a person moves through them.
    public enum State: Sendable, Equatable {
        /// The status command has not answered yet.
        case checking
        /// The command is not on this Mac.
        case notInstalled
        /// Installed, not signed in (or the sign-in ran out).
        case signedOut
        /// Signed in some other way than a plan: an API key, a cloud console.
        case notSubscription
        /// Gemini without a key.
        case needsKey
        /// Ready to connect: signed in with a plan, or Gemini with a key it is not using.
        case ready(plan: String?)
        /// In `SUMMARY_PROVIDERS` and usable: Daytrace summarizes with it.
        case connected(plan: String?)
    }

    public let provider: SummaryProvider
    public let state: State
    /// Whether the provider is in the list Daytrace tries, usable or not. A connected Claude whose
    /// sign-in ran out is still listed: its row keeps Disconnect and says what went wrong.
    public let listed: Bool
    /// When the sign-in runs out. Only `claude` reports one.
    public let loginExpiresAt: Date?

    public var id: String { provider.rawValue }

    public var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    public init(provider: SummaryProvider, state: State, listed: Bool, loginExpiresAt: Date? = nil) {
        self.provider = provider
        self.state = state
        self.listed = listed
        self.loginExpiresAt = loginExpiresAt
    }

    /// One provider's card. `status` is nil until the command has been asked, and is ignored for
    /// Gemini, whose only question is whether a key is saved.
    public static func make(
        _ provider: SummaryProvider, config: Config, status: SubscriptionStatus?, now: Date = Date()
    ) -> SummaryConnection {
        guard let tool = provider.tool else {
            let hasKey = !(config.geminiAPIKey ?? "").isEmpty
            let listed = SummaryProviders.effective(config).contains(.gemini)
            let state: State = !hasKey ? .needsKey : listed ? .connected(plan: nil) : .ready(plan: nil)
            return SummaryConnection(provider: provider, state: state, listed: listed)
        }
        let listed = config.summaryProviders.contains(provider)
        guard let status, status.tool == tool else {
            return SummaryConnection(provider: provider, state: .checking, listed: listed)
        }
        let state: State
        switch status.login {
        case .notInstalled: state = .notInstalled
        case .signedOut: state = .signedOut
        case .notSubscription: state = .notSubscription
        case .subscription:
            if !status.isUsable(now: now) {
                state = .signedOut
            } else {
                state = listed ? .connected(plan: status.plan) : .ready(plan: status.plan)
            }
        }
        return SummaryConnection(
            provider: provider, state: state, listed: listed, loginExpiresAt: status.loginExpiresAt
        )
    }

    /// The three, in the order the welcome window and Settings show them.
    public static func all(
        config: Config, statuses: [SubscriptionTool: SubscriptionStatus], now: Date = Date()
    ) -> [SummaryConnection] {
        SummaryProviders.defaultOrder.map { provider in
            make(provider, config: config, status: provider.tool.flatMap { statuses[$0] }, now: now)
        }
    }

    // MARK: - Words

    /// The card's heading.
    public var title: String {
        switch provider {
        case .claude: L10n.string("Claude subscription")
        case .codex: L10n.string("ChatGPT subscription")
        case .gemini: L10n.string("Gemini API key")
        }
    }

    /// The one line under the heading: what it costs and through what.
    public var subtitle: String {
        switch provider {
        case .claude: L10n.string("Uses your Claude plan through Claude Code")
        case .codex: L10n.string("Uses your ChatGPT plan through Codex")
        case .gemini: L10n.string("Pay Google per screenshot, about $3 a month")
        }
    }

    /// The name the order sentence and the notices use: "Claude", "ChatGPT", "Gemini".
    public static func name(_ provider: SummaryProvider) -> String {
        switch provider {
        case .claude: "Claude"
        case .codex: "ChatGPT"
        case .gemini: "Gemini"
        }
    }

    /// `max` → `Max`, `team` → `Team`. The command's own word, capitalised, never translated.
    public static func planLabel(_ plan: String?) -> String? {
        guard let plan = plan?.trimmingCharacters(in: .whitespaces), let first = plan.first else { return nil }
        return first.uppercased() + plan.dropFirst()
    }

    /// The sentence that says where this provider stands.
    public var stateLine: String {
        guard let tool = provider.tool else {
            switch state {
            case .ready:
                return L10n.string("Your key is saved, but Daytrace is not using it.")
            case .connected:
                return L10n.string("Connected. Daytrace summarizes with your Gemini key.")
            default:
                return L10n.string("Paste a key from a billing-enabled Gemini project.")
            }
        }
        switch state {
        case .checking, .needsKey:
            return L10n.string("Checking\u{2026}")
        case .notInstalled:
            return L10n.format("%@ is not installed on this Mac.", DescribeHealth.commandName(tool))
        case .signedOut:
            return L10n.format(
                "%@ is installed but not signed in. Sign in with this command in Terminal, then come back.",
                DescribeHealth.commandName(tool))
        case .notSubscription:
            return L10n.format(
                "%@ is signed in with an API key, not your %@ plan. Sign in with your plan with this command in Terminal.",
                DescribeHealth.commandName(tool), DescribeHealth.planName(tool))
        case let .ready(plan):
            return Self.planSentence(tool, plan: plan, connected: false)
        case let .connected(plan):
            return Self.planSentence(tool, plan: plan, connected: true)
        }
    }

    static func planSentence(_ tool: SubscriptionTool, plan: String?, connected: Bool) -> String {
        let planName = DescribeHealth.planName(tool)
        if let label = planLabel(plan) {
            return connected
                ? L10n.format("Connected. Daytrace summarizes with your %@ %@ plan.", planName, label)
                : L10n.format("Signed in with your %@ %@ plan.", planName, label)
        }
        return connected
            ? L10n.format("Connected. Daytrace summarizes with your %@ plan.", planName)
            : L10n.format("Signed in with your %@ plan.", planName)
    }

    /// Settings → Connections' one fact (B4): about forty characters beside a pill that already
    /// says the state, so it never repeats "Connected". The welcome window keeps `stateLine`, which
    /// is written to be read on its own.
    ///
    /// A connected row says what it summarizes with and, once it has, when it last did:
    /// `Claude Max plan · last summary 15:40`, `Your Gemini key · last summary 12 Dec`.
    public func shortStateLine(
        lastSummary: Date? = nil, now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = Format.fixed
    ) -> String {
        guard let tool = provider.tool else {
            switch state {
            case .ready:
                return L10n.string("Your key is saved, not in use")
            case .connected:
                return Self.withLastSummary(
                    L10n.string("Your Gemini key"), lastSummary, now: now, timeZone: timeZone, locale: locale)
            default:
                return L10n.string("Pay per screenshot, about $3 a month")
            }
        }
        let command = DescribeHealth.commandName(tool)
        let planName = DescribeHealth.planName(tool)
        switch state {
        case .checking, .needsKey:
            return L10n.string("Checking\u{2026}")
        case .notInstalled:
            return L10n.format("%@ is not on this Mac", command)
        case .signedOut:
            return L10n.format("Sign in to %@ in Terminal, then come back", command)
        case .notSubscription:
            return L10n.format("%@ uses an API key, not your plan", command)
        case let .ready(plan):
            if let label = Self.planLabel(plan) {
                return L10n.format("Signed in with your %@ %@ plan", planName, label)
            }
            return L10n.format("Signed in with your %@ plan", planName)
        case let .connected(plan):
            let fact = Self.planLabel(plan).map { L10n.format("%@ %@ plan", planName, $0) }
                ?? L10n.format("%@ plan", planName)
            return Self.withLastSummary(fact, lastSummary, now: now, timeZone: timeZone, locale: locale)
        }
    }

    private static func withLastSummary(
        _ fact: String, _ at: Date?, now: Date, timeZone: TimeZone, locale: Locale
    ) -> String {
        guard let at else { return fact }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let when = calendar.isDate(at, inSameDayAs: now)
            ? Format.clock(at, timeZone: timeZone, locale: locale)
            : Format.shortDate(at, timeZone: timeZone, locale: locale)
        return L10n.format("%@ \u{00B7} last summary %@", fact, when)
    }

    /// How close a sign-in's end has to be before the row says so (B4): a week.
    public static let expiryWarningWindow: TimeInterval = 7 * 24 * 3600

    /// What the row says while the command is asked again (D4), as when you come back from
    /// signing in in Terminal: the old line is about to be replaced, so the row says it is looking
    /// rather than going on telling you to sign in. Only for the two states a sign-in fixes; a
    /// connected row re-checks every time the app comes forward and says nothing about it.
    public var recheckLine: String? {
        guard let tool = provider.tool else { return nil }
        switch state {
        case .signedOut, .notSubscription:
            return L10n.format("Looking for your %@ sign-in\u{2026}", DescribeHealth.commandName(tool))
        default:
            return nil
        }
    }

    /// The line under a row whose Connect came back without connecting (D4). The row's own line
    /// has already changed to say why; this one says the click was heard.
    public static var refusedLine: String { L10n.string("Connect did not go through.") }

    /// `Your sign-in ends 17 Dec`, only inside the last week of a sign-in that has not ended yet
    /// (one that has is `signedOut`, and the row says that instead). Nil the rest of the time: a
    /// date months away is not worth a line.
    public func expiryWarning(
        now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = Format.fixed
    ) -> String? {
        guard let loginExpiresAt, loginExpiresAt > now,
              loginExpiresAt.timeIntervalSince(now) <= Self.expiryWarningWindow
        else { return nil }
        return L10n.format(
            "Your sign-in ends %@", Format.shortDate(loginExpiresAt, timeZone: timeZone, locale: locale)
        )
    }

    /// The colour of the state line: green once connected, amber when a sign-in needs the
    /// person, plain otherwise.
    public var level: StatusLevel {
        switch state {
        case .connected: .ok
        case .signedOut, .notSubscription: listed ? .problem : .attention
        case .checking, .notInstalled, .needsKey, .ready: .neutral
        }
    }

    /// When the sign-in runs out, for Claude: `Your sign-in lasts until 17 Dec 2026.`
    public func expiryLine(timeZone: TimeZone = .current, locale: Locale = Format.fixed) -> String? {
        guard let loginExpiresAt else { return nil }
        return L10n.format(
            "Your sign-in lasts until %@.", Format.dateWithYear(loginExpiresAt, timeZone: timeZone, locale: locale)
        )
    }

    /// The command a person runs to sign in, shown with a Copy button. Nil for Gemini.
    public var loginCommand: String? { provider.tool?.loginCommand }

    /// Whether the card should show the sign-in command.
    public var needsSignIn: Bool {
        guard provider.tool != nil else { return false }
        switch state {
        case .signedOut, .notSubscription: return true
        default: return false
        }
    }

    /// `Last summary today at 15:40`, or nil before this provider has written one.
    public static func lastSummaryLine(
        _ at: Date?, now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = Format.fixed
    ) -> String? {
        guard let at else { return nil }
        let clock = Format.clock(at, timeZone: timeZone, locale: locale)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if calendar.isDate(at, inSameDayAs: now) {
            return L10n.format("Last summary today at %@", clock)
        }
        return L10n.format(
            "Last summary on %@ at %@", Format.shortDate(at, timeZone: timeZone, locale: locale), clock
        )
    }
}

// MARK: - Editing SUMMARY_PROVIDERS

extension SummaryProviders {
    /// The list as the person sees it: what is written, or Gemini alone when nothing is written
    /// and a key is saved (the install from before `SUMMARY_PROVIDERS`), or nothing.
    public static func listed(_ config: Config) -> [SummaryProvider] {
        if !config.summaryProviders.isEmpty { return config.summaryProviders }
        return effective(config)
    }

    /// The list after Connect. A list still in the default order keeps it (Claude, then
    /// ChatGPT, then Gemini), so connecting Claude to a Gemini install tries Claude first; a list
    /// the person has reordered gets the new provider at the end, so their order stands.
    public static func connecting(_ provider: SummaryProvider, config: Config) -> [SummaryProvider] {
        let current = listed(config)
        guard !current.contains(provider) else { return current }
        if isInDefaultOrder(current) {
            return defaultOrder.filter { current.contains($0) || $0 == provider }
        }
        return current + [provider]
    }

    /// The list after Disconnect: the name taken out, and nothing else changed. The command
    /// stays signed in; Daytrace only stops using it.
    public static func disconnecting(_ provider: SummaryProvider, config: Config) -> [SummaryProvider] {
        listed(config).filter { $0 != provider }
    }

    /// The list after an arrow: one place earlier (`by: -1`) or later (`by: 1`). Unchanged at
    /// either end, or for a provider that is not listed.
    public static func moving(_ provider: SummaryProvider, by offset: Int, config: Config) -> [SummaryProvider] {
        var list = listed(config)
        guard let here = list.firstIndex(of: provider) else { return list }
        let there = here + offset
        guard list.indices.contains(there) else { return list }
        list.swapAt(here, there)
        return list
    }

    /// The list after a drag (B1): the provider taken out and put back at `index`, counted in the
    /// list as it reads afterwards. Unchanged for a provider that is not listed; an index past
    /// either end lands at that end.
    public static func reordered(_ provider: SummaryProvider, to index: Int, config: Config) -> [SummaryProvider] {
        var list = listed(config)
        guard let here = list.firstIndex(of: provider) else { return list }
        list.remove(at: here)
        list.insert(provider, at: min(max(index, 0), list.count))
        return list
    }

    /// The list after Undo on a Disconnect (B4): the provider back at the place it had, so the
    /// order the person chose stands. `connecting` would append it to a reordered list. A list
    /// that got shorter meanwhile takes it at its end; one that already has it is left alone.
    public static func reinserting(_ provider: SummaryProvider, at index: Int, config: Config) -> [SummaryProvider] {
        var list = listed(config)
        guard !list.contains(provider) else { return list }
        list.insert(provider, at: min(max(index, 0), list.count))
        return list
    }

    /// What `SUMMARY_PROVIDERS` is written as.
    public static func value(_ list: [SummaryProvider]) -> String {
        list.map(\.rawValue).joined(separator: ",")
    }

    static func isInDefaultOrder(_ list: [SummaryProvider]) -> Bool {
        let positions = list.compactMap { defaultOrder.firstIndex(of: $0) }
        return positions == positions.sorted()
    }

    /// The ready page's sentence when two or more are connected: `Daytrace tries Claude first,
    /// then ChatGPT. Settings → Connections changes the order.` Nil for one or none.
    public static func orderSentence(_ order: [SummaryProvider]) -> String? {
        let names = order.map(SummaryConnection.name)
        switch names.count {
        case 2:
            return L10n.format(
                "Daytrace tries %@ first, then %@. Settings \u{2192} Connections changes the order.",
                names[0], names[1])
        case 3...:
            return L10n.format(
                "Daytrace tries %@ first, then %@, then %@. Settings \u{2192} Connections changes the order.",
                names[0], names[1], names[2])
        default:
            return nil
        }
    }
}

// MARK: - Notices

/// The notices about summarizing that come from what the chain has learned, re-derived every
/// time they are asked for so a notice can never outlive its cause.
public enum SummaryNotices {
    /// One provider the chain is skipping, and why.
    public struct Skip: Sendable, Equatable {
        public let provider: SummaryProvider
        public let until: Date
        public let kind: DescribeHealth.Failure.Kind

        public init(provider: SummaryProvider, until: Date, kind: DescribeHealth.Failure.Kind) {
            self.provider = provider
            self.until = until
            self.kind = kind
        }
    }

    /// "N screenshots are waiting" waits for this many.
    public static let backlogThreshold = 100
    /// A screenshot younger than this is waiting for its turn, not stuck: a batch that is not due
    /// yet is not a problem, so it is never counted.
    public static let pastDueAfter: TimeInterval = 60 * 60

    /// The issues `derive` decides. Any of them not in its answer is cleared.
    public static let derivedIssues: [SetupIssue] = [.claudeSignedOut, .codexSignedOut, .subscriptionLimit]

    /// Whether a skip means the provider cannot be used until the person acts or the plan resets.
    /// A sign-in that stopped working stays a problem after its quarter hour runs out: only a
    /// call that works, or a status check that says it is signed in again, clears it.
    static func blocks(_ skip: Skip, now: Date) -> Bool {
        switch skip.kind {
        case .signedOut, .notSubscription, .notInstalled: true
        default: skip.until > now
        }
    }

    /// The way to summarize that takes over while `provider` is left alone; nil when no other
    /// can, and the screenshots wait.
    public static func next(
        after provider: SummaryProvider, order: [SummaryProvider], skips: [Skip], now: Date
    ) -> SummaryProvider? {
        order.first { other in
            other != provider && !skips.contains { $0.provider == other && blocks($0, now: now) }
        }
    }

    /// One issue's words: the sentence Settings shows and the two lines the menu shows (A3).
    public struct Words: Sendable, Equatable {
        public let message: String
        public let menu: MenuLine
        /// A4: another way is summarizing while this one waits, so nothing has stopped: the menu
        /// says it as a calm line and does not count it among what needs you.
        public let covered: Bool

        public init(message: String, menu: MenuLine, covered: Bool = false) {
            self.message = message
            self.menu = menu
            self.covered = covered
        }
    }

    /// Which issues are open, with their sentence. `order` is the effective order
    /// (`SummaryProviders.effective`); a skip for a provider not in it says nothing.
    public static func derive(
        order: [SummaryProvider], skips: [Skip], now: Date = Date(),
        timeZone: TimeZone = .current, locale: Locale = Format.fixed
    ) -> [SetupIssue: String] {
        deriveWords(order: order, skips: skips, now: now, timeZone: timeZone, locale: locale)
            .mapValues(\.message)
    }

    /// A plan's limit, or the room left in it for your own work, that has stopped summarizing:
    /// nothing else in the order can take over.
    public struct Stop: Sendable, Equatable {
        public let tool: SubscriptionTool
        /// When summaries return, or nil when the command gave no reset time.
        public let until: Date?
        /// Daytrace stopped by itself at the headroom setting; the plan is not at its limit.
        public let isHeadroom: Bool
    }

    /// What stopped summarizing, or nil while something still summarizes or when the reason is
    /// not a plan's limit. With two plans stopped it is the one that comes back first, so the
    /// time it carries is when summaries return.
    public static func stopped(
        order: [SummaryProvider], skips: [Skip], signedOut: Set<SubscriptionTool> = [], now: Date
    ) -> Stop? {
        guard SummaryAlerts.summarizing(order: order, skips: skips, signedOut: signedOut, now: now) == nil
        else { return nil }
        let stops = order.compactMap { provider -> Stop? in
            guard let tool = provider.tool, !signedOut.contains(tool),
                  let skip = skips.first(where: { $0.provider == provider }), skip.until > now
            else { return nil }
            switch skip.kind {
            case let .usageLimit(resetsAt):
                return Stop(tool: tool, until: resetsAt == nil ? nil : skip.until, isHeadroom: false)
            case .headroom:
                return Stop(tool: tool, until: skip.until, isHeadroom: true)
            default:
                return nil
            }
        }
        return stops.min { ($0.until ?? .distantFuture) < ($1.until ?? .distantFuture) }
    }

    /// `derive`, with the menu's two lines beside each sentence. `waiting` is every screenshot
    /// still waiting for a summary, which the menu counts while a plan's limit has stopped them.
    public static func deriveWords(
        order: [SummaryProvider], skips: [Skip], signedOut: Set<SubscriptionTool> = [], waiting: Int = 0,
        now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = Format.fixed
    ) -> [SetupIssue: Words] {
        let relevant = order.compactMap { provider in skips.first { $0.provider == provider } }
        let summarizing = SummaryAlerts.summarizing(order: order, skips: skips, signedOut: signedOut, now: now)
        var issues: [SetupIssue: Words] = [:]

        for skip in relevant {
            guard let tool = skip.provider.tool else { continue }
            switch skip.kind {
            case .signedOut, .notSubscription:
                let issue: SetupIssue = tool == .claude ? .claudeSignedOut : .codexSignedOut
                issues[issue] = Words(
                    message: signedOutMessage(tool, summarizing: summarizing),
                    menu: signedOutMenu(tool, summarizing: summarizing))
            case let .usageLimit(resetsAt):
                guard skip.until > now, let summarizing, issues[.subscriptionLimit] == nil else { continue }
                let until = resetsAt == nil ? nil : skip.until
                issues[.subscriptionLimit] = Words(
                    message: limitMessage(
                        tool, summarizing: summarizing, until: until, now: now, timeZone: timeZone, locale: locale),
                    menu: limitMenu(
                        tool, summarizing: summarizing, until: until, now: now, timeZone: timeZone, locale: locale),
                    covered: true)
            default:
                // Headroom is only a notice when nothing else is summarizing (below): the plan is
                // being looked after, not failing, and the row in Settings says so either way.
                continue
            }
        }
        if let stop = stopped(order: order, skips: skips, signedOut: signedOut, now: now) {
            if stop.isHeadroom, let until = stop.until {
                issues[.subscriptionLimit] = Words(
                    message: headroomMessage(
                        stop.tool, summarizing: nil, until: until, now: now, timeZone: timeZone, locale: locale),
                    menu: headroomMenu(
                        stop.tool, summarizing: nil, until: until, waiting: waiting, now: now,
                        timeZone: timeZone, locale: locale))
            } else {
                issues[.subscriptionLimit] = Words(
                    message: limitMessage(
                        stop.tool, summarizing: nil, until: stop.until, now: now, timeZone: timeZone, locale: locale),
                    menu: limitMenu(
                        stop.tool, summarizing: nil, until: stop.until, waiting: waiting, now: now,
                        timeZone: timeZone, locale: locale))
            }
        }
        return issues
    }

    /// `Daytrace is leaving the rest of your Claude plan for your own work; ChatGPT is
    /// summarizing until 15:40.` (`PlanStops`)
    public static func headroomMessage(
        _ tool: SubscriptionTool, summarizing: SummaryProvider?, until: Date, now: Date = Date(),
        timeZone: TimeZone = .current, locale: Locale = Format.fixed
    ) -> String {
        let plan = DescribeHealth.planName(tool)
        let when = Format.clockOrDay(until, now: now, timeZone: timeZone, locale: locale)
        if let summarizing {
            return L10n.format(
                "Daytrace is leaving the rest of your %@ plan for your own work; %@ is summarizing until %@.",
                plan, SummaryConnection.name(summarizing), when)
        }
        return L10n.format(
            "Daytrace is leaving the rest of your %@ plan for your own work; nothing is summarized until %@.",
            plan, when)
    }

    /// `Your Claude sign-in stopped working: run claude auth login in Terminal. ChatGPT is
    /// summarizing for now.`
    public static func signedOutMessage(_ tool: SubscriptionTool, summarizing: SummaryProvider?) -> String {
        let plan = DescribeHealth.planName(tool)
        if let summarizing {
            return L10n.format(
                "Your %@ sign-in stopped working: run %@ in Terminal. %@ is summarizing for now.",
                plan, tool.loginCommand, SummaryConnection.name(summarizing))
        }
        return L10n.format(
            "Your %@ sign-in stopped working: run %@ in Terminal. Nothing is summarized until you do.",
            plan, tool.loginCommand)
    }

    /// `Your Claude plan hit its limit; ChatGPT is summarizing until 15:40.`, or with nothing to
    /// take over `Claude plan at its limit. Daytrace keeps recording, and summaries return at
    /// 15:40.` The weekday joins the clock when the reset is on another day.
    public static func limitMessage(
        _ tool: SubscriptionTool, summarizing: SummaryProvider?, until: Date?, now: Date = Date(),
        timeZone: TimeZone = .current, locale: Locale = Format.fixed
    ) -> String {
        let plan = DescribeHealth.planName(tool)
        guard let until else {
            if let summarizing {
                return L10n.format(
                    "Your %@ plan hit its limit; %@ is summarizing for now.", plan, SummaryConnection.name(summarizing))
            }
            return L10n.format(
                "%@ plan at its limit. Daytrace keeps recording, and summaries return when it resets.", plan)
        }
        let when = Format.clockOrDay(until, now: now, timeZone: timeZone, locale: locale)
        if let summarizing {
            return L10n.format(
                "Your %@ plan hit its limit; %@ is summarizing until %@.", plan, SummaryConnection.name(summarizing), when)
        }
        return Format.isSameDay(until, now, timeZone: timeZone)
            ? L10n.format("%@ plan at its limit. Daytrace keeps recording, and summaries return at %@.", plan, when)
            : L10n.format("%@ plan at its limit. Daytrace keeps recording, and summaries return %@.", plan, when)
    }

    /// `Summaries return at 15:40 (38 screenshots waiting)`, `Summaries return Friday 07:00`.
    static func returnLine(
        until: Date?, waiting: Int, now: Date, timeZone: TimeZone, locale: Locale
    ) -> String {
        let back: String
        if let until {
            let when = Format.clockOrDay(until, now: now, timeZone: timeZone, locale: locale)
            back = Format.isSameDay(until, now, timeZone: timeZone)
                ? L10n.format("Summaries return at %@", when)
                : L10n.format("Summaries return %@", when)
        } else {
            back = L10n.string("Summaries return when it resets")
        }
        guard waiting > 0 else { return back }
        let count = L10n.plural(
            count: waiting, one: "%lld screenshot waiting", other: "%lld screenshots waiting")
        return "\(back) (\(count))"
    }

    // MARK: The menu's words (A3)

    /// `Claude sign-in stopped` / `ChatGPT is summarizing for now`.
    public static func signedOutMenu(_ tool: SubscriptionTool, summarizing: SummaryProvider?) -> MenuLine {
        MenuLine(
            title: L10n.format("%@ sign-in stopped", DescribeHealth.planName(tool)),
            subtitle: summarizing.map { L10n.format("%@ is summarizing for now", SummaryConnection.name($0)) }
                ?? L10n.string("Nothing is summarizing"))
    }

    /// `Claude plan at its limit` / `ChatGPT takes over until 15:40`, or with nothing to take
    /// over `Summaries return at 15:40 (38 screenshots waiting)`.
    public static func limitMenu(
        _ tool: SubscriptionTool, summarizing: SummaryProvider?, until: Date?, waiting: Int = 0,
        now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = Format.fixed
    ) -> MenuLine {
        let title = L10n.format("%@ plan at its limit", DescribeHealth.planName(tool))
        guard let summarizing else {
            return MenuLine(title: title, subtitle: returnLine(
                until: until, waiting: waiting, now: now, timeZone: timeZone, locale: locale))
        }
        let name = SummaryConnection.name(summarizing)
        guard let until else {
            return MenuLine(title: title, subtitle: L10n.format("%@ is summarizing for now", name))
        }
        let when = Format.clockOrDay(until, now: now, timeZone: timeZone, locale: locale)
        return MenuLine(title: title, subtitle: L10n.format("%@ takes over until %@", name, when))
    }

    /// `Claude plan left for your own work` / `Summaries return at 15:40 (38 screenshots waiting)`.
    public static func headroomMenu(
        _ tool: SubscriptionTool, summarizing: SummaryProvider?, until: Date, waiting: Int = 0, now: Date = Date(),
        timeZone: TimeZone = .current, locale: Locale = Format.fixed
    ) -> MenuLine {
        let when = Format.clockOrDay(until, now: now, timeZone: timeZone, locale: locale)
        return MenuLine(
            title: L10n.format("%@ plan left for your own work", DescribeHealth.planName(tool)),
            subtitle: summarizing.map {
                L10n.format("%@ is summarizing until %@", SummaryConnection.name($0), when)
            } ?? returnLine(until: until, waiting: waiting, now: now, timeZone: timeZone, locale: locale))
    }

    /// `120 screenshots waiting` / `Open Connections…`, or nil below the threshold.
    public static func backlogMenu(waiting: Int, locale: Locale = Format.fixed) -> MenuLine? {
        guard waiting >= backlogThreshold else { return nil }
        return MenuLine(
            title: L10n.format("%@ screenshots waiting", Format.count(waiting, locale: locale)),
            subtitle: NoticeAction.openAccountSettings.label)
    }

    /// What went wrong the last time a provider was tried, for its row in Settings →
    /// Connections, and the troubleshooting section that explains it. Nil when the chain is not
    /// skipping it, or when its skip has run out and was only about a slow or failed call.
    public static func rowProblem(
        _ provider: SummaryProvider, order: [SummaryProvider], skips: [Skip], now: Date = Date(),
        timeZone: TimeZone = .current, locale: Locale = Format.fixed
    ) -> (text: String, help: HelpLink?)? {
        guard let skip = skips.first(where: { $0.provider == provider }) else { return nil }
        let others = order.filter { other in
            other != provider && !skips.contains { $0.provider == other && blocks($0, now: now) }
        }
        let summarizing = others.first
        guard let tool = provider.tool else {
            guard skip.until > now else { return nil }
            return (L10n.string("Google did not take the last summary request. Daytrace tries again in a few minutes."), nil)
        }
        switch skip.kind {
        case .signedOut, .notSubscription:
            return (signedOutMessage(tool, summarizing: summarizing), .signInStopped)
        case .notInstalled:
            return (L10n.format("%@ is not installed on this Mac.", DescribeHealth.commandName(tool)), nil)
        case let .usageLimit(resetsAt):
            guard skip.until > now else { return nil }
            return (
                limitMessage(
                    tool, summarizing: summarizing, until: resetsAt == nil ? nil : skip.until,
                    now: now, timeZone: timeZone, locale: locale),
                .planLimit
            )
        case .headroom:
            guard skip.until > now else { return nil }
            return (
                headroomMessage(
                    tool, summarizing: summarizing, until: skip.until, now: now, timeZone: timeZone, locale: locale),
                .planHeadroom
            )
        case .timedOut, .general:
            guard skip.until > now else { return nil }
            return (
                L10n.format(
                    "The last summary through %@ did not work. Daytrace tries again in a few minutes.",
                    DescribeHealth.commandName(tool)),
                nil
            )
        }
    }

    /// `120 screenshots are waiting to be summarized.`, or nil below the threshold.
    public static func backlogMessage(waiting: Int, locale: Locale = Format.fixed) -> String? {
        guard waiting >= backlogThreshold else { return nil }
        return L10n.format(
            "%@ screenshots are waiting to be summarized: Settings \u{2192} Connections shows what each way of summarizing is doing.",
            Format.count(waiting, locale: locale))
    }
}
