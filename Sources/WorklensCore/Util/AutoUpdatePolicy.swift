import Foundation

/// The facts one auto-update poll gathers about the checkout, the remote and the running app.
/// Everything here is read-only and cheap; deciding what to do with it is `AutoUpdatePolicy`.
public struct AutoUpdateFacts: Equatable, Sendable {
    /// What `origin/main` points at, from `git ls-remote`. Nil when the remote could not be
    /// reached — offline, which is a normal state and not a problem to report.
    public var remoteCommit: String?
    /// The commit the *running* app was built from (`BuildStamp.commit`), falling back to the
    /// checkout's HEAD when the bundle carries no stamp.
    public var runningCommit: String?
    public var branch: String?
    /// The checkout has uncommitted changes, in which case `update.sh` would skip the pull and
    /// rebuild the working tree instead — see the loop `lastAttempted` also guards against.
    public var isDirty: Bool
    public var hasUpstream: Bool
    /// `sign.sh` would fall back to an ad-hoc signature, which macOS reads as a different app
    /// and answers with a revoked Screen Recording grant.
    public var signsAdHoc: Bool
    /// Daytrace is in the middle of something the user started — a report, a sync, a
    /// configuration reload, an erase (#150). Restarting through any of them throws the work
    /// away, and through an erase it would leave the deletion half done.
    public var activityRunning: Bool
    /// The user paused capture. Quitting and relaunching would end the pause on the far side of
    /// the restart, which is the one thing the kill switch promises never happens (#113), so an
    /// unattended update waits — indefinitely, if the pause is indefinite.
    public var capturePaused: Bool
    /// The remote commit this process already handed to `update.sh`.
    public var lastAttempted: String?
    /// `update.sh` is still running: it builds for a minute or two before it quits the app, and
    /// main can move again inside that window. Two of them against one `.build` directory would
    /// be a mess neither could finish.
    public var updateInFlight: Bool
    /// A Daytrace window is in front, or was a moment ago (H5). Quitting then would take the page
    /// out from under somebody reading it, so an update that could run is offered instead: the
    /// "Update ready" pill on the rail, and a row in the menu.
    public var windowInUse: Bool

    public init(
        remoteCommit: String? = nil,
        runningCommit: String? = nil,
        branch: String? = nil,
        isDirty: Bool = false,
        hasUpstream: Bool = true,
        signsAdHoc: Bool = false,
        activityRunning: Bool = false,
        capturePaused: Bool = false,
        lastAttempted: String? = nil,
        updateInFlight: Bool = false,
        windowInUse: Bool = false
    ) {
        self.remoteCommit = remoteCommit
        self.runningCommit = runningCommit
        self.branch = branch
        self.isDirty = isDirty
        self.hasUpstream = hasUpstream
        self.signsAdHoc = signsAdHoc
        self.activityRunning = activityRunning
        self.capturePaused = capturePaused
        self.lastAttempted = lastAttempted
        self.updateInFlight = updateInFlight
        self.windowInUse = windowInUse
    }
}

public enum AutoUpdateDecision: Equatable, Sendable {
    /// Run the update. The commit is remembered so the same one is never attempted twice.
    case update(commit: String)
    case upToDate
    /// Nothing to do right now and nothing to say: offline, mid-report, or already tried.
    case wait(String)
    /// Main has moved but this checkout cannot follow it without a person. Worth saying once.
    case blocked(String)
    /// An update this copy can take, held back because somebody is using a Daytrace window (H5).
    /// Offered, not run: the person picks Restart now or Tonight.
    case ready(commit: String)
}

/// Whether an unattended pull-build-sign-relaunch is the right thing to do this minute.
///
/// Pure, and separated from the process-running in `AutoUpdater`, because every interesting case
/// here is a case you do not want to discover by having the app restart itself at the wrong
/// moment. The order matters: the cheap "nothing has changed" answers come before the reasons a
/// change could not be followed, so a checkout parked on a feature branch stays silent until
/// main actually moves.
public enum AutoUpdatePolicy {
    /// Below this the poll costs more than the answer is worth: `main` moves a few times a day.
    public static let minimumPollMinutes = 5

    public static func decide(_ facts: AutoUpdateFacts, mainBranch: String = "main") -> AutoUpdateDecision {
        guard let remote = facts.remoteCommit else { return .wait("origin is unreachable") }
        if let running = facts.runningCommit, running == remote { return .upToDate }
        if facts.lastAttempted == remote { return .wait("already attempted \(remote.prefix(7))") }
        if facts.updateInFlight { return .wait("an update is already running") }
        if facts.activityRunning { return .wait("Daytrace is in the middle of something") }
        if facts.capturePaused { return .wait("capture is paused") }

        // Everything from here is a reason main moved and this Mac cannot follow it on its own.
        if let block = blocker(facts, mainBranch: mainBranch) { return .blocked(block.logReason) }
        // H5: last, so the pill only ever offers an update that would actually run.
        if facts.windowInUse { return .ready(commit: remote) }
        return .update(commit: remote)
    }

    /// The one reason this checkout cannot follow `main` by itself, first match wins, or nil.
    public static func blocker(_ facts: AutoUpdateFacts, mainBranch: String = "main") -> UpdateBlock? {
        if let branch = facts.branch, branch != mainBranch { return .otherBranch(branch) }
        if facts.branch == nil { return .noBranch }
        if facts.isDirty { return .localChanges }
        if !facts.hasUpstream { return .noUpstream }
        // Auto-updating into an ad-hoc signature would silently stop capture: the grant is tied
        // to the signature, and nothing would say so until a day came back empty.
        if facts.signsAdHoc { return .notSigned }
        return nil
    }

    /// How long after a Daytrace window was last in front it still counts as in use (H5).
    public static let recentUseSeconds: TimeInterval = 120

    /// Whether somebody is using a Daytrace window: one is in front, or was in the last two
    /// minutes.
    public static func windowInUse(windowIsKey: Bool, lastUsed: Date?, now: Date = Date()) -> Bool {
        if windowIsKey { return true }
        guard let lastUsed else { return false }
        return now.timeIntervalSince(lastUsed) < recentUseSeconds
    }
}

/// What a *manual* check says (#153).
///
/// Settings → General → Updates' **Check now** asks the same question the poller asks and acts on
/// none of the answers: it is a question, and "Update and restart…" beside it is the answer. So
/// the decision is rendered as a sentence instead of being executed, and "offline" is a sentence
/// too — the poller stays silent about it because nobody asked, and here somebody did.
///
/// The sentence is for someone who wants to know whether there is a new version, not how the
/// updater works: no commit and no checkout path. When an update cannot be taken, H5 names the
/// one cause and Settings puts the one fix beside it (`UpdateBlock`); the updater's own wording
/// still goes to the log (`AutoUpdater`).
extension AutoUpdatePolicy {
    public static func manualCheckLine(
        _ facts: AutoUpdateFacts, mainBranch: String = "main"
    ) -> String {
        guard facts.remoteCommit != nil else {
            return "Couldn't check for updates. Try again when you're online."
        }
        switch decide(facts, mainBranch: mainBranch) {
        case .upToDate:
            return "Daytrace is up to date."
        case .update, .wait, .ready:
            return "A new version is available."
        case .blocked:
            return blocker(facts, mainBranch: mainBranch)?.line ?? blockedLine
        }
    }

    /// What **Check now** says when there is no checkout to ask (`CheckoutLocator` found none).
    ///
    /// A stamped path that no longer holds a checkout means the folder was moved, renamed or
    /// deleted after the build; that is worth naming, because the fix is a rebuild from wherever
    /// it went. Before this line existed the check ran `git` in the vanished folder, which could
    /// not even start, and reported the failure as being offline.
    public static func noCheckoutLine(stampedPath: String?) -> String {
        guard stampedPath != nil else { return "This copy of Daytrace can't update itself." }
        return "Daytrace can't find the folder it was built from. Run make update from where it is now."
    }

    /// What a new version this copy cannot install by itself read as before H5 named the cause;
    /// kept for a block `blocker` has no case for.
    public static let blockedLine = "A new version is available, but this copy can't install it."

    /// The cause to name in Settings, only when the decision is that this copy cannot follow a
    /// `main` that has moved: up to date, offline or waiting name nothing (H5).
    public static func block(_ facts: AutoUpdateFacts, mainBranch: String = "main") -> UpdateBlock? {
        guard case .blocked = decide(facts, mainBranch: mainBranch) else { return nil }
        return blocker(facts, mainBranch: mainBranch)
    }

    /// Whether the answer is a new version the **Update and restart…** button can take.
    public static func offersUpdate(_ facts: AutoUpdateFacts, mainBranch: String = "main") -> Bool {
        switch decide(facts, mainBranch: mainBranch) {
        case .update, .ready: return true
        case .wait: return facts.remoteCommit != nil
        case .upToDate, .blocked: return false
        }
    }
}
