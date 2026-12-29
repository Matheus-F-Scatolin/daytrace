import Foundation
import Testing
@testable import WorklensCore

@Suite("How Daytrace summarizes: cards, order and notices")
struct SummaryConnectionsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let utc = TimeZone(identifier: "UTC")!

    func status(_ tool: SubscriptionTool, _ login: SubscriptionStatus.Login, plan: String? = nil, expires: Date? = nil) -> SubscriptionStatus {
        SubscriptionStatus(tool: tool, executable: "/usr/local/bin/\(tool.rawValue)", login: login, plan: plan, loginExpiresAt: expires)
    }

    func config(_ providers: [SummaryProvider] = [], key: String? = nil) -> Config {
        var config = Config.defaults()
        config.summaryProviders = providers
        config.geminiAPIKey = key
        return config
    }

    // MARK: Cards

    @Test("a subscription card moves from checking to connected")
    func subscriptionStates() {
        let empty = config()
        #expect(SummaryConnection.make(.claude, config: empty, status: nil, now: now).state == .checking)
        #expect(SummaryConnection.make(.claude, config: empty, status: status(.claude, .notInstalled), now: now).state == .notInstalled)
        let signedOut = SummaryConnection.make(.claude, config: empty, status: status(.claude, .signedOut), now: now)
        #expect(signedOut.state == .signedOut)
        #expect(signedOut.needsSignIn)
        #expect(signedOut.loginCommand == SubscriptionTool.claude.loginCommand)
        #expect(signedOut.level == .attention)
        let apiKey = SummaryConnection.make(.codex, config: empty, status: status(.codex, .notSubscription(method: "api_key")), now: now)
        #expect(apiKey.state == .notSubscription)
        #expect(apiKey.needsSignIn)
        let ready = SummaryConnection.make(.claude, config: empty, status: status(.claude, .subscription, plan: "max"), now: now)
        #expect(ready.state == .ready(plan: "max"))
        #expect(!ready.isConnected)
        #expect(ready.level == .neutral)
        #expect(ready.stateLine == "Signed in with your Claude Max plan.")
        let connected = SummaryConnection.make(.claude, config: config([.claude]), status: status(.claude, .subscription, plan: "max"), now: now)
        #expect(connected.isConnected)
        #expect(connected.level == .ok)
        #expect(connected.stateLine == "Connected. Daytrace summarizes with your Claude Max plan.")
        #expect(!connected.needsSignIn)
    }

    @Test("a sign-in that ran out reads as signed out, and a listed one is a problem")
    func expired() {
        let card = SummaryConnection.make(
            .claude, config: config([.claude]),
            status: status(.claude, .subscription, expires: now.addingTimeInterval(-60)), now: now)
        #expect(card.state == .signedOut)
        #expect(card.listed)
        #expect(card.level == .problem)
        #expect(card.expiryLine(timeZone: utc) != nil)
        #expect(SummaryConnection.make(.codex, config: config(), status: status(.codex, .subscription), now: now).expiryLine() == nil)
    }

    @Test("Gemini asks only for a key")
    func gemini() {
        #expect(SummaryConnection.make(.gemini, config: config(), status: nil).state == .needsKey)
        #expect(SummaryConnection.make(.gemini, config: config(key: "k"), status: nil).isConnected, "a key alone is the install from before")
        #expect(SummaryConnection.make(.gemini, config: config([.claude], key: "k"), status: nil).state == .ready(plan: nil))
        #expect(SummaryConnection.make(.gemini, config: config([.claude, .gemini], key: "k"), status: nil).isConnected)
        #expect(!SummaryConnection.make(.gemini, config: config([.gemini]), status: nil).needsSignIn)
    }

    @Test("a Settings row's one fact never repeats the pill (B4)")
    func shortStateLine() {
        let connected = SummaryConnection.make(.claude, config: config([.claude]), status: status(.claude, .subscription, plan: "max"), now: now)
        #expect(connected.shortStateLine(now: now, timeZone: utc) == "Claude Max plan")
        #expect(connected.shortStateLine(lastSummary: now.addingTimeInterval(-60), now: now, timeZone: utc)
            == "Claude Max plan \u{00B7} last summary \(Format.clock(now.addingTimeInterval(-60), timeZone: utc))")
        let older = now.addingTimeInterval(-3 * 86_400)
        #expect(connected.shortStateLine(lastSummary: older, now: now, timeZone: utc)
            == "Claude Max plan \u{00B7} last summary \(Format.shortDate(older, timeZone: utc))")
        let ready = SummaryConnection.make(.claude, config: config(), status: status(.claude, .subscription, plan: "max"), now: now)
        #expect(ready.shortStateLine(now: now) == "Signed in with your Claude Max plan")
        let signedOut = SummaryConnection.make(.codex, config: config(), status: status(.codex, .signedOut), now: now)
        #expect(signedOut.shortStateLine(now: now) == "Sign in to Codex in Terminal, then come back")
        #expect(SummaryConnection.make(.gemini, config: config(), status: nil).shortStateLine() == "Pay per screenshot, about $3 a month")
        #expect(SummaryConnection.make(.gemini, config: config(key: "k"), status: nil).shortStateLine() == "Your Gemini key")
        let all = [connected, ready, signedOut] + SummaryConnection.all(config: config(), statuses: [:], now: now)
        for card in all {
            let line = card.shortStateLine(lastSummary: now, now: now, timeZone: utc)
            #expect(!line.contains("Connected"), "the pill says that: \(line)")
            #expect(!line.hasSuffix("."), "one clause, no full stop: \(line)")
            #expect(line.count <= 48, "about forty characters: \(line)")
        }
    }

    @Test("a sign-in's end is mentioned only inside its last week (B4)")
    func expiryWarning() {
        func card(expiring at: Date) -> SummaryConnection {
            SummaryConnection.make(.claude, config: config([.claude]), status: status(.claude, .subscription, expires: at), now: now)
        }
        #expect(card(expiring: now.addingTimeInterval(30 * 86_400)).expiryWarning(now: now) == nil, "a month away")
        let soon = now.addingTimeInterval(3 * 86_400)
        #expect(card(expiring: soon).expiryWarning(now: now, timeZone: utc) == "Your sign-in ends \(Format.shortDate(soon, timeZone: utc))")
        #expect(card(expiring: now.addingTimeInterval(-60)).expiryWarning(now: now) == nil, "already over: signed out says it")
    }

    @Test("the three cards come in the welcome window's order")
    func all() {
        let cards = SummaryConnection.all(config: config(), statuses: [:], now: now)
        #expect(cards.map(\.provider) == [.claude, .codex, .gemini])
    }

    // MARK: Order

    @Test("Connect keeps the default order until the person reorders")
    func connecting() {
        #expect(SummaryProviders.connecting(.claude, config: config()) == [.claude])
        #expect(SummaryProviders.connecting(.claude, config: config(key: "k")) == [.claude, .gemini],
                "connecting Claude to a Gemini install tries Claude first")
        #expect(SummaryProviders.connecting(.codex, config: config([.claude, .gemini])) == [.claude, .codex, .gemini])
        #expect(SummaryProviders.connecting(.claude, config: config([.gemini, .codex])) == [.gemini, .codex, .claude])
        #expect(SummaryProviders.connecting(.claude, config: config([.claude])) == [.claude])
    }

    @Test("Disconnect only takes the name out; the arrows swap neighbours")
    func disconnectingAndMoving() {
        let three = config([.claude, .codex, .gemini], key: "k")
        #expect(SummaryProviders.disconnecting(.codex, config: three) == [.claude, .gemini])
        #expect(SummaryProviders.disconnecting(.gemini, config: config(key: "k")).isEmpty)
        #expect(SummaryProviders.moving(.codex, by: -1, config: three) == [.codex, .claude, .gemini])
        #expect(SummaryProviders.moving(.codex, by: 1, config: three) == [.claude, .gemini, .codex])
        #expect(SummaryProviders.moving(.claude, by: -1, config: three) == [.claude, .codex, .gemini])
        #expect(SummaryProviders.moving(.gemini, by: 1, config: config([.claude])) == [.claude])
        #expect(SummaryProviders.value([.codex, .gemini]) == "codex,gemini")
    }

    @Test("A drag puts the provider at the place it was dropped on (B1)")
    func reordered() {
        let three = config([.claude, .codex, .gemini], key: "k")
        #expect(SummaryProviders.reordered(.gemini, to: 0, config: three) == [.gemini, .claude, .codex])
        #expect(SummaryProviders.reordered(.claude, to: 2, config: three) == [.codex, .gemini, .claude])
        #expect(SummaryProviders.reordered(.codex, to: 1, config: three) == [.claude, .codex, .gemini])
        #expect(SummaryProviders.reordered(.claude, to: 9, config: three) == [.codex, .gemini, .claude])
        #expect(SummaryProviders.reordered(.claude, to: -3, config: three) == [.claude, .codex, .gemini])
        #expect(SummaryProviders.reordered(.codex, to: 0, config: config([.claude])) == [.claude],
                "a provider that is not listed is not added by a drag")
    }

    @Test("Undo puts a disconnected provider back where it was (B4)")
    func reinserting() {
        // The person put Gemini first, then disconnected ChatGPT from the middle.
        let after = config([.gemini, .claude], key: "k")
        #expect(SummaryProviders.reinserting(.codex, at: 1, config: after) == [.gemini, .codex, .claude])
        #expect(SummaryProviders.connecting(.codex, config: after) == [.gemini, .claude, .codex],
                "a plain reconnect would have changed the order")
        #expect(SummaryProviders.reinserting(.codex, at: 5, config: config([.claude])) == [.claude, .codex])
        #expect(SummaryProviders.reinserting(.claude, at: 0, config: config([.claude, .codex])) == [.claude, .codex])
        #expect(SummaryProviders.reinserting(.claude, at: 0, config: config()) == [.claude])
    }

    @Test("the ready page names the order only for two or more")
    func orderSentence() {
        #expect(SummaryProviders.orderSentence([.claude]) == nil)
        #expect(SummaryProviders.orderSentence([]) == nil)
        #expect(SummaryProviders.orderSentence([.claude, .codex])
            == "Daytrace tries Claude first, then ChatGPT. Settings \u{2192} Connections changes the order.")
        #expect(SummaryProviders.orderSentence([.codex, .gemini, .claude])
            == "Daytrace tries ChatGPT first, then Gemini, then Claude. Settings \u{2192} Connections changes the order.")
    }

    // MARK: Notices

    @Test("a signed-out Claude names the one summarizing instead")
    func signedOut() {
        let skip = SummaryNotices.Skip(provider: .claude, until: now.addingTimeInterval(-1), kind: .signedOut)
        let open = SummaryNotices.derive(order: [.claude, .codex], skips: [skip], now: now)
        #expect(open[.claudeSignedOut]
            == "Your Claude sign-in stopped working: run \(SubscriptionTool.claude.loginCommand) in Terminal. ChatGPT is summarizing for now.",
            "a sign-in that stopped working stays a problem after its quarter hour")
        #expect(open[.codexSignedOut] == nil)
        let alone = SummaryNotices.derive(order: [.claude], skips: [skip], now: now)
        #expect(alone[.claudeSignedOut]?.hasSuffix("Nothing is summarized until you do.") == true)
        #expect(SummaryNotices.derive(order: [.codex], skips: [skip], now: now).isEmpty, "a provider not in the order says nothing")
        #expect(SummaryNotices.derive(order: [.claude, .codex], skips: [], now: now).isEmpty)
    }

    @Test("a plan limit shows only until it resets")
    func limit() {
        let reset = now.addingTimeInterval(3600)
        let skip = SummaryNotices.Skip(provider: .codex, until: reset, kind: .usageLimit(resetsAt: reset))
        let open = SummaryNotices.derive(order: [.codex, .gemini], skips: [skip], now: now, timeZone: utc)
        let clock = Format.clock(reset, timeZone: utc, locale: Format.fixed)
        #expect(open[.subscriptionLimit] == "Your ChatGPT plan hit its limit; Gemini is summarizing until \(clock).")
        #expect(SummaryNotices.derive(order: [.codex, .gemini], skips: [skip], now: reset.addingTimeInterval(1)).isEmpty)
        let unknown = SummaryNotices.Skip(provider: .claude, until: reset, kind: .usageLimit(resetsAt: nil))
        #expect(SummaryNotices.derive(order: [.claude], skips: [unknown], now: now)[.subscriptionLimit]
            == "Claude plan at its limit. Daytrace keeps recording, and summaries return when it resets.")
    }

    @Test("a row says what went wrong and which section explains it")
    func rowProblem() {
        let later = now.addingTimeInterval(600)
        let signedOut = SummaryNotices.Skip(provider: .claude, until: later, kind: .signedOut)
        let problem = SummaryNotices.rowProblem(.claude, order: [.claude, .gemini], skips: [signedOut], now: now)
        #expect(problem?.help == .signInStopped)
        #expect(problem?.text.hasSuffix("Gemini is summarizing for now.") == true)
        #expect(SummaryNotices.rowProblem(.gemini, order: [.claude, .gemini], skips: [signedOut], now: now) == nil)

        let slow = SummaryNotices.Skip(provider: .codex, until: later, kind: .timedOut)
        #expect(SummaryNotices.rowProblem(.codex, order: [.codex], skips: [slow], now: now)?.text
            == "The last summary through Codex did not work. Daytrace tries again in a few minutes.")
        #expect(SummaryNotices.rowProblem(.codex, order: [.codex], skips: [slow], now: later.addingTimeInterval(1)) == nil,
                "a slow call is forgotten once its skip runs out")

        let limit = SummaryNotices.Skip(provider: .codex, until: later, kind: .usageLimit(resetsAt: later))
        #expect(SummaryNotices.rowProblem(.codex, order: [.codex], skips: [limit], now: now)?.help == .planLimit)

        let missing = SummaryNotices.Skip(provider: .claude, until: later, kind: .notInstalled)
        #expect(SummaryNotices.rowProblem(.claude, order: [.claude], skips: [missing], now: now)?.text
            == "Claude Code is not installed on this Mac.")

        let google = SummaryNotices.Skip(provider: .gemini, until: later, kind: .general)
        #expect(SummaryNotices.rowProblem(.gemini, order: [.gemini], skips: [google], now: now)?.help == nil)
    }

    @Test("the backlog notice waits for a hundred")
    func backlog() {
        #expect(SummaryNotices.backlogMessage(waiting: 99) == nil)
        #expect(SummaryNotices.backlogMessage(waiting: 120)?.hasPrefix("120 screenshots are waiting to be summarized") == true)
    }

    @Test("every summarizing notice has a Learn more")
    func helpLinks() {
        #expect(SetupIssue.noSummarizer.helpLink == .nothingSummarizes)
        #expect(SetupIssue.claudeSignedOut.helpLink == .signInStopped)
        #expect(SetupIssue.codexSignedOut.helpLink == .signInStopped)
        #expect(SetupIssue.subscriptionLimit.helpLink == .planLimit)
        #expect(SetupIssue.summariesWaiting.helpLink == .screenshotsWaiting)
        #expect(SummaryNotices.derivedIssues.allSatisfy { $0.helpLink != nil })
    }

    // MARK: Acknowledgements (D4)

    @Test("a re-check says it is looking only where a sign-in would change the row")
    func recheckLine() {
        func line(_ provider: SummaryProvider, _ state: SummaryConnection.State) -> String? {
            SummaryConnection(provider: provider, state: state, listed: false).recheckLine
        }
        #expect(line(.claude, .signedOut) == "Looking for your Claude Code sign-in\u{2026}")
        #expect(line(.codex, .notSubscription) == "Looking for your Codex sign-in\u{2026}")
        #expect(line(.claude, .connected(plan: "max")) == nil)
        #expect(line(.claude, .ready(plan: nil)) == nil)
        #expect(line(.claude, .notInstalled) == nil)
        #expect(line(.claude, .checking) == nil)
        #expect(line(.gemini, .needsKey) == nil)
        #expect(SummaryConnection.refusedLine == "Connect did not go through.")
    }

    @Test("one Copied length, and a re-check line that waits long enough not to flicker")
    func acknowledgementTimings() {
        #expect(MotionToken.copiedDwell == 2)
        #expect(MotionToken.quietDelay > 0 && MotionToken.quietDelay < 1)
    }
}
