import Foundation
import WorklensCore

/// Settings → Usage's plan card (C1): the Claude plan reading every call brings, kept in
/// `app_state` so it outlives the describer a relaunch or a Settings save rebuilds.
extension AppModel {
    /// Keeps each reading and hands it to the page. Called on the describe worker's queue.
    nonisolated func claudePlanRecorder(db: Database) -> @Sendable (ClaudePlanReading) -> Void {
        let store = AppStateStore(db)
        return { [weak self] reading in
            do {
                try reading.save(in: store)
            } catch {
                Log.describe.warn("could not keep the Claude plan reading")
            }
            Task { @MainActor [weak self] in self?.claudePlan = reading }
        }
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
