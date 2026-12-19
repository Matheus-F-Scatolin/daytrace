import Foundation
import WorklensCore

/// Settings → Usage's plan card (C1): the Claude plan reading every call brings, kept in
/// `app_state` so it outlives the describer a relaunch or a Settings save rebuilds.
extension AppModel {
    /// Keeps each reading and hands it to the page. Called on the describe worker's queue.
    nonisolated func claudePlanRecorder(db: Database) -> @Sendable (ClaudePlanReading) -> Void {
        let store = AppStateStore(db)
        return { [weak self] reading in
            let kept: ClaudePlanReading
            do {
                kept = try ClaudePlanReading.record(reading, in: store)
            } catch {
                kept = reading
                Log.describe.warn("could not keep the Claude plan reading")
            }
            Task { @MainActor [weak self] in self?.claudePlan = kept }
        }
    }

    /// Checks every `ClaudeUsageProbe.checkEvery` whether the plan card's reading has gone
    /// stale, and reads `/usage` when it has. Summaries stop bringing readings once a window is
    /// at the threshold, and while you are away; this keeps the card current through both, at
    /// no cost to the plan. Runs only while Claude is one of the ways of summarizing.
    func startClaudeUsageProbe() {
        usageProbeTask?.cancel()
        let probe = ClaudeUsageProbe(
            cli: SubscriptionCLIRunner(), workspace: SubscriptionWorkspace(dataDir: config.dataDir)
        )
        usageProbeTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.probeClaudePlanIfDue(probe)
                try? await Task.sleep(for: .seconds(ClaudeUsageProbe.checkEvery))
            }
        }
    }

    private func probeClaudePlanIfDue(_ probe: ClaudeUsageProbe) async {
        guard let db, SummaryProviders.effective(config).contains(.claude), !probe.refused else { return }
        reloadClaudePlan()
        guard ClaudeUsageProbe.isDue(claudePlan, now: Date()) else { return }
        guard let reading = await probe.read() else { return }
        claudePlanRecorder(db: db)(reading)
    }

    /// The reading as `app_state` has it now, which a `worklens describe-pending` run may have
    /// written too.
    func reloadClaudePlan() {
        guard let db, let stored = ClaudePlanReading.load(from: AppStateStore(db)) else { return }
        if stored != claudePlan { claudePlan = stored }
    }
}

extension AppModel {
    /// The ways of summarizing the chain is passing over right now, and until when (C7).
    var summarySkips: [SummaryNotices.Skip] { summaryChain?.skipped() ?? [] }
}
