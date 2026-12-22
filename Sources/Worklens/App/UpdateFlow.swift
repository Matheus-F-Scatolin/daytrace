import AppKit
import Foundation
import WorklensCore

/// An update from the moment there is one to the moment the new build is back on the page you
/// were reading (H5).
///
/// Before this, "Update and restart…" showed an alert, then nothing for a minute and a half; the
/// app quit mid-read, took its window with it, and came back saying only a commit SHA in a notice
/// nobody saw. Now:
///
/// * an update the poller could run waits while a Daytrace window is in use, and is *offered*:
///   the "Update ready" pill on the rail and a row in the menu, with Restart now and Tonight;
/// * while `scripts/update.sh` runs, its stage line (`build/update-state`) is read once a second
///   for the pill, its popover and the menu row, and the status glyph goes busy;
/// * the reading place is written to `app_state` as it changes, so the relaunch reopens the window
///   on the same page with "Updated just now";
/// * a build that fails is a calm sheet with the last errors and Try again, not a text editor;
/// * a copy that cannot update says which cause and offers the one fix (`UpdateBlock`).
@MainActor
final class UpdateFlow: ObservableObject {
    enum Phase: Equatable {
        case idle
        /// An update this copy can take is waiting for you.
        case ready
        /// You chose Tonight: it runs the next time the screen locks or sleeps.
        case tonight
        case running(UpdateProgress)
        /// The build failed and the old one is still running. `tail` is the last error lines.
        case failed(tail: String)
    }

    /// One "Updated just now"-style line at the top of the reader, and what "What changed"
    /// reveals, if anything.
    struct Toast: Equatable, Identifiable {
        let id: Int
        let text: String
        let detail: String?
    }

    @Published private(set) var phase: Phase = .idle
    /// The pill's popover.
    @Published var popoverShown = false
    /// The failure sheet on the reader window.
    @Published var failureShown = false
    @Published private(set) var toast: Toast?
    /// Why this copy cannot follow `main`, when it cannot.
    @Published private(set) var block: UpdateBlock?

    private weak var model: AppModel?
    private var lastWindowUse: Date?
    private var poll: Task<Void, Never>?
    private var savedResume: String?
    private var observers: [NSObjectProtocol] = []
    private var toastCount = 0

    /// How long a run may go without reaching `done` or `failed` before the app stops waiting
    /// for it: longer than any release build, the same grace the poller gives one.
    static let giveUpAfter: TimeInterval = AutoUpdater.updateGrace
    static let activityID = "update"

    // MARK: Wiring

    func attach(to model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.lastWindowUse = Date() }
        })
        // Tonight: "the next time your Mac is idle or locked" is the screen locking, or the
        // display sleeping after the idle time System Settings sets.
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.idleMoment() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.idleMoment() }
        })
    }

    /// A Daytrace window is in front, or was in the last two minutes.
    var windowInUse: Bool {
        AutoUpdatePolicy.windowInUse(
            windowIsKey: NSApp.isActive && NSApp.keyWindow?.isVisible == true,
            lastUsed: lastWindowUse
        )
    }

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    /// The pill shows while an update is waiting, deferred or running.
    var showsPill: Bool {
        switch phase {
        case .ready, .tonight, .running: return true
        case .idle, .failed: return false
        }
    }

    // MARK: What the poller and Check now found

    /// There is an update this copy can take.
    func offer() {
        block = nil
        if phase == .idle { phase = .ready }
    }

    /// `main` is what is running, or there is nothing to take any more.
    func clearOffer() {
        if phase == .ready || phase == .tonight { phase = .idle }
        popoverShown = false
    }

    func setBlock(_ block: UpdateBlock?) {
        self.block = block
        if block != nil { clearOffer() }
    }

    // MARK: Your choices

    func restartNow() {
        guard let model else { return }
        model.runUpdateScript(arguments: ["--gui"], announce: true)
    }

    func restartTonight() {
        phase = .tonight
        popoverShown = false
        show(String(localized: "Daytrace restarts tonight, the next time your Mac is idle or locked.", comment: "Toast"))
    }

    func retry() {
        failureShown = false
        phase = .idle
        restartNow()
    }

    func dismissFailure() {
        failureShown = false
        phase = .idle
    }

    /// The menu's row for a failed update: the window, with the sheet on it.
    func showFailure() {
        model?.openReader()
        failureShown = true
    }

    /// Tonight's moment came: run it unattended, the way the poller would.
    private func idleMoment() {
        guard phase == .tonight, let model else { return }
        Log.ui.info("auto-update: the screen locked or slept, running the update chosen for tonight")
        model.runUpdateScript(arguments: ["--log"], announce: false)
    }

    // MARK: A run

    /// Just before `update.sh` starts: a stale state line from the last run must not read as
    /// this one's.
    func willStart(repo: URL) {
        try? FileManager.default.removeItem(at: repo.appendingPathComponent(UpdateProgress.stateFile))
        savedResume = nil
        saveResume()
    }

    /// `update.sh` is running. `userAsked` is a run somebody started (the pill, the menu,
    /// Settings, Try again) rather than the poller or Tonight: only then does a failure answer on
    /// screen with no window open.
    func started(repo: URL, userAsked: Bool) {
        phase = .running(UpdateProgress(stage: .pulling))
        model?.beginActivity(Activity(id: UpdateFlow.activityID, kind: .update, label: "Updating Daytrace"))
        poll?.cancel()
        let began = Date()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                if !self.tick(repo: repo, userAsked: userAsked, began: began) { return }
            }
        }
    }

    /// One read of the state line. False when the run is over as far as this process can tell.
    private func tick(repo: URL, userAsked: Bool, began: Date) -> Bool {
        saveResume()
        let text = (try? String(contentsOf: repo.appendingPathComponent(UpdateProgress.stateFile), encoding: .utf8)) ?? ""
        if let progress = UpdateProgress.parse(text) {
            if progress.stage == .failed {
                finish()
                phase = .failed(tail: UpdateFlow.logTail(repo: repo))
                if model?.readerIsVisible == true {
                    failureShown = true
                } else if userAsked {
                    // Started from the menu with no window open: the pill says how it ended, and
                    // the menu's row opens the window with the sheet on it (`showFailure`).
                    HUD.shared.show(
                        .line(
                            symbol: StatusGlyph.warning.symbol,
                            text: String(localized: "The update didn't build. Try again from the menu.", comment: "HUD")
                        ),
                        hold: MenuBarMotion.hudReadHold
                    )
                } else {
                    model?.note(error: String(localized: "The update didn't build. Daytrace is still running the version you had.", comment: "Notice"))
                }
                return false
            }
            phase = .running(progress)
        }
        if Date().timeIntervalSince(began) > UpdateFlow.giveUpAfter {
            Log.ui.info("auto-update: no word from update.sh in \(Int(UpdateFlow.giveUpAfter / 60)) min, no longer waiting")
            finish()
            phase = .idle
            return false
        }
        return true
    }

    private func finish() {
        poll = nil
        model?.endActivity(UpdateFlow.activityID)
        // This process saw the end, so the next launch has nothing to report: a stale `failed`
        // line must not read as news tomorrow.
        if let db = model?.db {
            try? AppStateStore(db).delete(UpdateResume.key)
            try? AppStateStore(db).delete(UpdatePending.key)
        }
        savedResume = nil
    }

    /// Writes where the window is, when it changed. The script quits the app with a SIGTERM, so
    /// there is no later moment to do it in.
    private func saveResume() {
        guard let model, let db = model.db else { return }
        let resume: String? = model.readerIsVisible
            ? UpdateResume(
                settings: model.settingsSection, place: model.readerPlace,
                selection: model.readerSelection
            ).encoded
            : nil
        guard resume != savedResume else { return }
        savedResume = resume
        let store = AppStateStore(db)
        if let resume { try? store.set(UpdateResume.key, resume) } else { try? store.delete(UpdateResume.key) }
    }

    static func logTail(repo: URL) -> String {
        let log = (try? String(contentsOf: repo.appendingPathComponent(UpdateProgress.logFile), encoding: .utf8)) ?? ""
        return UpdateLog.errorTail(log)
    }

    // MARK: The launch after

    /// The first launch after an update: reopen the window where it was, and say what happened.
    func launched(repo: URL?) {
        guard let model, let db = model.db else { return }
        let store = AppStateStore(db)
        let pending = (try? store.get(UpdatePending.key)) ?? nil
        let resume = ((try? store.get(UpdateResume.key)) ?? nil).flatMap(UpdateResume.decode)
        try? store.delete(UpdatePending.key)
        try? store.delete(UpdateResume.key)
        guard pending != nil else { return }

        let running = BuildStamp.current.commit
        let stateLine = repo.flatMap {
            try? String(contentsOf: $0.appendingPathComponent(UpdateProgress.stateFile), encoding: .utf8)
        }
        let failed = stateLine.flatMap(UpdateProgress.parse)?.stage == .failed

        if UpdatePending.landed(pending: pending, running: running) {
            if resume != nil {
                show(String(localized: "Updated just now", comment: "Toast"), detail: BuildStamp.current.title)
            } else if let line = UpdatePending.notice(
                pending: pending, running: running, title: BuildStamp.current.title
            ) {
                // No window to put the toast on: the menu's row says it for its minute.
                model.note(done: line, menu: MenuLine(title: String(localized: "Updated", comment: "Menu")))
            }
        } else if failed, let repo {
            phase = .failed(tail: UpdateFlow.logTail(repo: repo))
            if resume != nil {
                failureShown = true
            } else {
                model.note(error: String(localized: "The update didn't build. Daytrace is still running the version you had.", comment: "Notice"))
            }
        }
        if let resume { model.resume(resume) }
    }

    // MARK: The toast

    func show(_ text: String, detail: String? = nil) {
        toastCount += 1
        toast = Toast(id: toastCount, text: text, detail: detail)
    }

    func dismissToast(_ id: Int) {
        if toast?.id == id { toast = nil }
    }
}

extension AppModel {
    /// Puts the reader back where an update found it.
    func resume(_ resume: UpdateResume) {
        readerPlace = resume.place
        if let selection = resume.selection { readerSelection = selection }
        if let section = resume.settings {
            openSettings(section)
        } else {
            closeSettings()
            openWindow(id: AppModel.readerWindowID)
        }
    }
}
