import Foundation

extension Log {
    /// The curator's own lines (#51): counts at `info`, never a project, person or rule.
    public static let curator = Log(category: "curator")
}

/// One text-only round of the curator (#51): a fixed instruction, the work list and the
/// results so far as the prompt, and the JSON Schema the answer must meet. No pictures, ever.
public struct CuratorRequest: Sendable, Equatable {
    public var systemInstruction: String
    public var userPrompt: String
    public var schema: JSONValue

    public init(systemInstruction: String, userPrompt: String, schema: JSONValue) {
        self.systemInstruction = systemInstruction
        self.userPrompt = userPrompt
        self.schema = schema
    }
}

/// The model the curator talks to: the person's Claude plan (`claude -p`), their ChatGPT plan
/// (`codex exec`), or a scripted fake in tests. It answers with JSON text and the usage; the
/// runner decodes it and records the call in the ledger with purpose `curator`.
public protocol CuratorModel: Sendable {
    /// What lands in `llm_calls.provider`.
    var provider: String { get }
    /// The model a failed call is recorded under, before any answer names the exact one.
    var model: String { get }
    func complete(_ request: CuratorRequest) async throws -> DescribeResponse
    /// Until when the plan is left to the person (its headroom), or nil to call it now.
    func headroomUntil(now: Date) -> Date?
    /// The calls that failed since the last time this was asked, for the ledger: a chain that
    /// moved past a signed-out plan reports that attempt here. Emptied by the call.
    func takeFailedAttempts() -> [CuratorModelFailure]
}

extension CuratorModel {
    public func headroomUntil(now: Date) -> Date? { nil }
    public func takeFailedAttempts() -> [CuratorModelFailure] { [] }
}

/// One failed call to a plan, as the ledger records it.
public struct CuratorModelFailure: Sendable, Equatable {
    public var provider: String
    public var model: String
    /// `ClaudeDescriber.errorClass`: the kind of failure, never the prompt.
    public var error: String

    public init(provider: String, model: String, error: String) {
        self.provider = provider
        self.model = model
        self.error = error
    }
}

// MARK: - Claude plan

/// The curator on the Claude plan: the same isolated `claude -p` call `ClaudeDescriber` makes
/// (stream-json, `--json-schema`, no tools, no settings, an empty directory), with no picture.
/// The instruction is fixed text and the schema names only tool names, so nothing personal is in
/// argv; the work list travels on stdin.
public struct ClaudeCuratorModel: CuratorModel {
    private let describer: ClaudeDescriber
    public let model: String

    public init(describer: ClaudeDescriber, model: String) {
        self.describer = describer
        self.model = model
    }

    public var provider: String { ClaudeDescriber.provider }

    public func headroomUntil(now: Date) -> Date? { describer.headroomUntil(now: now) }

    public func complete(_ request: CuratorRequest) async throws -> DescribeResponse {
        try await describer.describe(DescribeRequest(
            images: [], systemInstruction: request.systemInstruction, userPrompt: request.userPrompt,
            schema: request.schema, maxOutputTokens: 4000
        ))
    }
}

// MARK: - ChatGPT plan

/// The curator on the ChatGPT plan: the isolated `codex exec` call `CodexDescriber` makes, with
/// no `--image`. The instruction goes in as `developer_instructions` (fixed text), the schema as
/// a 0600 file made strict, the work list on stdin.
public final class CodexCuratorModel: CuratorModel {
    private let cli: any SubscriptionCLI
    private let family: String
    private let resolver: CodexModelResolver
    private let workspace: SubscriptionWorkspace
    private let timeout: TimeInterval
    private let now: @Sendable () -> Date
    private let state = LockedBox<(status: SubscriptionStatus?, at: Date?)>((nil, nil))

    public init(
        cli: any SubscriptionCLI, family: String, workspace: SubscriptionWorkspace,
        resolver: CodexModelResolver? = nil, timeout: TimeInterval = SubscriptionCLIRunner.defaultTimeout,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.cli = cli
        self.family = family
        self.workspace = workspace
        self.resolver = resolver ?? CodexModelResolver(
            cli: cli,
            cacheFile: workspace.emptyDirectory.deletingLastPathComponent().appendingPathComponent("codex-models.json"),
            workingDirectory: workspace.emptyDirectory, now: now
        )
        self.timeout = timeout
        self.now = now
    }

    public var provider: String { CodexDescriber.provider }
    public var model: String { family }

    public func complete(_ request: CuratorRequest) async throws -> DescribeResponse {
        let executable = try await checkedExecutable()
        try workspace.prepare()
        let schemaData = Data(ClaudeDescriber.compactJSON(CodexDescriber.strictSchema(request.schema)).utf8)
        let schemaFile = try workspace.writeTemporary(schemaData, suffix: "json")
        defer { try? FileManager.default.removeItem(at: schemaFile) }

        let model = await resolver.model(family: family, executable: executable)
        let invocation = CLIInvocation(
            executable: executable,
            arguments: CodexDescriber.arguments(
                model: model, systemInstruction: request.systemInstruction, imageFiles: [],
                schemaFile: schemaFile, workingDirectory: workspace.emptyDirectory
            ),
            stdin: Data(request.userPrompt.utf8),
            workingDirectory: workspace.emptyDirectory,
            timeout: timeout
        )
        let output: CLIOutput
        do {
            output = try await cli.run(invocation)
        } catch CLIRunError.timedOut {
            throw SubscriptionError.timedOut(.codex)
        } catch CLIRunError.launchFailed {
            throw SubscriptionError.notInstalled(.codex)
        }
        switch CodexDescriber.parse(output) {
        case let .answer(json, usage):
            Log.curator.info("codex answered: exit \(output.status), \(output.durationMs) ms")
            if let model { await resolver.recordWorking(model, family: family) }
            return DescribeResponse(
                json: json, usage: usage, costUSD: 0, latencyMs: output.durationMs,
                model: model ?? "codex-default", provider: provider
            )
        case let .failure(error):
            Log.curator.info("codex failed: exit \(output.status), \(ClaudeDescriber.errorClass(error))")
            if case .signedOut = error as? SubscriptionError { state.withLock { $0.at = nil } }
            throw error
        }
    }

    private func checkedExecutable() async throws -> String {
        let instant = now()
        let cached: SubscriptionStatus? = state.withLock { current in
            guard let at = current.at, instant.timeIntervalSince(at) < ClaudeDescriber.statusTTL else { return nil }
            return current.status
        }
        let status: SubscriptionStatus
        if let cached {
            status = cached
        } else {
            status = await SubscriptionStatusChecker(cli: cli, workingDirectory: workspace.emptyDirectory).status(.codex)
            state.withLock { $0 = (status, instant) }
        }
        if let error = status.blockingError(now: instant) { throw error }
        guard let executable = status.executable else { throw SubscriptionError.notInstalled(.codex) }
        return executable
    }
}

// MARK: - Both plans

/// The plans in the order `SUMMARY_PROVIDERS` lists them, the first that answers wins: a plan
/// that is signed out, not installed, out of its limit or past its headroom is passed over for
/// the next, the way `DescriberChain` does for the describer. A failure about the answer itself
/// (`DescriberChain.skipUntil` is nil) is not retried elsewhere. Each failed call is kept for the
/// ledger; a plan passed over for its headroom was never called and is not.
public final class CuratorModelChain: CuratorModel {
    public let links: [any CuratorModel]
    private let now: @Sendable () -> Date
    private let failures = LockedBox<[CuratorModelFailure]>([])

    public init(_ links: [any CuratorModel], now: @escaping @Sendable () -> Date = { Date() }) {
        precondition(!links.isEmpty, "a curator chain needs at least one plan")
        self.links = links
        self.now = now
    }

    public var provider: String { links[0].provider }
    public var model: String { links[0].model }

    public func takeFailedAttempts() -> [CuratorModelFailure] {
        failures.withLock { list in
            defer { list = [] }
            return list
        }
    }

    public func complete(_ request: CuratorRequest) async throws -> DescribeResponse {
        var firstError: Error?
        for (index, link) in links.enumerated() {
            let instant = now()
            if let until = link.headroomUntil(now: instant), until > instant,
               let tool = SummaryProvider(rawValue: link.provider)?.tool {
                if firstError == nil { firstError = SubscriptionError.headroom(tool, resetsAt: until) }
                continue
            }
            do {
                return try await link.complete(request)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures.withLock {
                    $0.append(CuratorModelFailure(
                        provider: link.provider, model: link.model, error: ClaudeDescriber.errorClass(error)
                    ))
                }
                let movesOn = DescriberChain.skipUntil(error, provider: link.provider, now: instant) != nil
                guard movesOn, index < links.count - 1 else { throw error }
                if firstError == nil { firstError = error }
                Log.curator.info("\(link.provider) could not curate; trying the next plan")
            }
        }
        throw firstError ?? LLMError.missingAPIKey("SUMMARY_PROVIDERS")
    }
}

// MARK: - Which one

public enum CuratorModels {
    /// The plans the curator may use, in the order `SUMMARY_PROVIDERS` lists them. Empty without a
    /// Claude or ChatGPT plan connected: a Gemini key alone never runs the curator.
    public static func plans(_ config: Config) -> [SummaryProvider] {
        SummaryProviders.effective(config).filter { $0 == .claude || $0 == .codex }
    }

    /// Whether the curator can run with this configuration.
    public static func canRun(_ config: Config) -> Bool { !plans(config).isEmpty }

    /// The curator's model for this configuration: every plan listed, in order, as one chain;
    /// nil without one.
    public static func make(
        config: Config, cli: any SubscriptionCLI = SubscriptionCLIRunner(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) -> (any CuratorModel)? {
        let workspace = SubscriptionWorkspace(dataDir: config.dataDir)
        let links: [any CuratorModel] = plans(config).compactMap { plan in
            switch plan {
            case .claude:
                let describer = ClaudeDescriber(
                    cli: cli, model: config.claudeSummaryModel, workspace: workspace,
                    headroomPercent: config.subscriptionHeadroomPercent, now: now
                )
                return ClaudeCuratorModel(describer: describer, model: config.claudeSummaryModel)
            case .codex:
                return CodexCuratorModel(cli: cli, family: config.codexSummaryModel, workspace: workspace, now: now)
            case .gemini:
                return nil
            }
        }
        return links.isEmpty ? nil : CuratorModelChain(links, now: now)
    }
}

// MARK: - Fake

/// A scripted curator for tests and dry runs: answers each round with the next reply in
/// `replies` (JSON text), then `{"calls":[],"done":true}`. Keeps every request it was sent.
public final class FakeCuratorModel: CuratorModel {
    public let provider = "fake"
    public let model = "fake-curator"
    private let box: LockedBox<(replies: [String], requests: [CuratorRequest])>

    public init(replies: [String] = []) {
        box = LockedBox((replies, []))
    }

    /// Every request sent so far, oldest first.
    public var requests: [CuratorRequest] { box.withLock { $0.requests } }

    public func complete(_ request: CuratorRequest) async throws -> DescribeResponse {
        let json: String = box.withLock { state in
            state.requests.append(request)
            return state.replies.isEmpty ? #"{"calls":[],"done":true}"# : state.replies.removeFirst()
        }
        return DescribeResponse(
            json: json, usage: LLMUsage(promptTokens: request.userPrompt.count / 4, outputTokens: json.count / 4),
            costUSD: 0, latencyMs: 1, model: model, provider: provider
        )
    }
}
