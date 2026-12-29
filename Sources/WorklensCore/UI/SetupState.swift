import Foundation

/// The five steps of the welcome window, in order (#131, #232, #352, #357, G1).
///
/// It lives in `WorklensCore` for the same reason `SettingsPane` does: the order, the titles and
/// the "2 of 5" counter are one list, and this is the only target with tests. The `Worklens`
/// target draws a view per case and nothing else decides what comes next.
///
/// #232 cut five pages to four. The optional grants — Notifications, Accessibility, browser tab
/// URLs — are no longer asked for before the user has seen a single day.
///
/// G1 cut six pages back to four. #357 had put a light-or-dark page first and made the tour over
/// the sample week a page of its own with no Skip, so Screen Recording was the eleventh of
/// thirteen screens. Now the first page says what Daytrace does, draws the sample week and holds
/// a small Light, Dark, System control; the tour is offered on the last page, **Show me around**,
/// and runs over the reader once the window is finished. A stored `appearance` or `tour` page
/// name from before this is a name this build does not have, so it starts from page one.
public enum SetupPage: String, Sendable, CaseIterable, Equatable, Hashable, Identifiable {
    /// Welcome: what Daytrace does to this Mac, in three lines — and what it never does, in
    /// full, for whoever wants it before anything is captured — beside the sample week drawing
    /// itself and the appearance control. The raw value stays `privacy`, so a window left on this
    /// page before G1 resumes here.
    case privacy
    /// Screen Recording: the one grant without which there is nothing to describe.
    case screenRecording
    /// How Daytrace summarizes: a Claude or ChatGPT plan, or a Gemini key. One is enough. The
    /// raw value stays `keys`, so a window left on this page before it was renamed resumes here.
    case keys
    /// Your calendar: optional, and the only one of the optional grants asked for here, because
    /// nothing else ever said that Daytrace can read Google Calendar or how.
    case calendar
    /// Where your days show up, and the tour offered over them.
    case ready

    public var id: String { rawValue }

    /// The heading of the page.
    public var title: String {
        switch self {
        case .privacy: return L10n.string("Welcome to Daytrace")
        case .screenRecording: return L10n.string("Screen Recording")
        case .keys: return L10n.string("How Daytrace summarizes")
        case .calendar: return L10n.string("Your calendar")
        case .ready: return L10n.string("Ready")
        }
    }

    /// One line saying what this page is for, under the heading.
    public var summary: String {
        switch self {
        case .privacy:
            return L10n.string("Read this before anything is captured.")
        case .screenRecording:
            return L10n.string("macOS has to allow this before Daytrace can see your screen.")
        case .keys:
            return L10n.string("Connect one. You can add others later in Settings.")
        case .calendar:
            return L10n.string("Optional. Your meetings show up beside what you worked on.")
        case .ready:
            // The line when nothing is still off; the window draws `summary(for:)`, which
            // counts what was skipped (G6).
            return SetupProgress(screenRecording: true, summaries: true).readyLine
        }
    }

    /// 1-based position, for "Step 2 of 5".
    public var index: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }

    public static var count: Int { allCases.count }

    /// The page after this one, or nil on the last.
    public var next: SetupPage? {
        let all = Self.allCases
        guard let here = all.firstIndex(of: self), here + 1 < all.count else { return nil }
        return all[here + 1]
    }

    /// The page before this one, or nil on the first.
    public var previous: SetupPage? {
        let all = Self.allCases
        guard let here = all.firstIndex(of: self), here > 0 else { return nil }
        return all[here - 1]
    }

    /// `Step 2 of 5: Screen Recording`. The step dots are drawn, so this is what
    /// VoiceOver reads in their place.
    public var stepLine: String { "Step \(index) of \(Self.count): \(title)" }

    /// The page behind `app_state.setup_page`, or nil when there is nothing to come back to
    /// (#246).
    ///
    /// A page *name* is stored rather than a number, so a page added or removed later degrades
    /// to the first page instead of resuming on the wrong one: #131's five pages include
    /// `optionalPermissions`, which #232 deleted, and a stored `2` would now point at the keys.
    /// An unreadable value, a blank one and a name this build does not have all answer nil.
    public static func stored(_ raw: String?) -> SetupPage? {
        guard let raw, !raw.isEmpty else { return nil }
        return SetupPage(rawValue: raw)
    }
}

/// One thing that has to be true before Daytrace is doing the job it was installed for (#131).
///
/// Three, and no more: everything else the welcome window offers is optional by construction and
/// says so on its own page. The order is the order the window asks for them in, which is also
/// the order they become true in on a Mac where nothing is set up yet.
///
/// The Anthropic key was the fourth until #232, and went with the reports on 2026-10-05.
public enum SetupStep: String, Sendable, CaseIterable, Equatable {
    /// macOS has granted Screen Recording to this build.
    case screenRecording
    /// Something is set up to summarize a screenshot: a connected Claude or ChatGPT plan, or a
    /// Gemini key (`SummaryProviders.effective` is not empty).
    case summaries
    /// The welcome window was finished — `onboarded_at` is in `app_state`.
    case welcome

    /// What the step is called where the three are listed one per row.
    public var label: String {
        switch self {
        case .screenRecording: return L10n.string("Screen Recording")
        case .summaries: return L10n.string("A way to summarize")
        case .welcome: return L10n.string("Finish this window")
        }
    }
}

/// Where the first five minutes have got to (#131).
///
/// A value, not a service: `AppModel` fills it in from the permission state, the resolved config
/// and the `onboarded_at` key, and `MenuModel` reads it. That is what makes the menu line and
/// both launch gates testable without a menu bar or a database.
public struct SetupProgress: Equatable, Sendable {
    public var screenRecording: Bool
    /// Something is set up to summarize: `SummaryProviders.effective(config)` is not empty.
    public var summaries: Bool
    /// `onboarded_at`: when the welcome was finished — or written silently for an install
    /// that predates this window. Nil means the sequence has not been completed on this Mac.
    public var onboardedAt: Date?

    public init(
        screenRecording: Bool = false,
        summaries: Bool = false,
        onboardedAt: Date? = nil
    ) {
        self.screenRecording = screenRecording
        self.summaries = summaries
        self.onboardedAt = onboardedAt
    }

    public func isDone(_ step: SetupStep) -> Bool {
        switch step {
        case .screenRecording: return screenRecording
        case .summaries: return summaries
        case .welcome: return onboardedAt != nil
        }
    }

    public var done: [SetupStep] { SetupStep.allCases.filter(isDone) }
    public var remaining: [SetupStep] { SetupStep.allCases.filter { !isDone($0) } }
    public var isComplete: Bool { remaining.isEmpty }

    /// Whether the welcome has been finished at all. The menu line is about *this*, not about
    /// the three steps: an install that went through the window and decided against every way to summarize has
    /// already been asked once, and a permanent counter would be a nag for a decision made.
    public var onboarded: Bool { onboardedAt != nil }

    /// The welcome page the sample ribbon's **Continue setting up** opens (I1): the first step
    /// still off, or nil when both are on.
    public var firstPageStillOff: SetupPage? {
        if !screenRecording { return .screenRecording }
        if !summaries { return .keys }
        return nil
    }

    /// `Finish setting up Daytrace (2 of 3)`, or nil once the window has been finished.
    ///
    /// Stands without its glyph and carries no emoji, like every other menu row (#132).
    public var menuLine: String? {
        guard !onboarded else { return nil }
        return "Finish setting up Daytrace (\(done.count) of \(SetupStep.allCases.count))"
    }
}

/// What to do about the welcome window at launch (#131).
///
/// The whole of the decision, as a pure function, because both of its awkward cases cost
/// somebody their running install if they are wrong: an existing install must never be shown a
/// welcome window and must never have its capture deferred, and a launch with no database must
/// still be able to explain itself.
public enum SetupGate {
    public enum Decision: Sendable, Equatable {
        /// Show the window again on the page it was left on, with one line at the top of that
        /// page saying what is now on (#246). The relaunch macOS forces for Screen Recording is
        /// on the happy path, and before this it cost the user every page they had done.
        case resume(page: SetupPage)
        /// Show the window from page one, and hold capture until it is finished.
        case show
        /// This install predates the window: write `onboarded_at` and say nothing.
        case recordSilently
        /// Already onboarded. Nothing to do.
        case nothing

        /// Whether the welcome window opens on this launch: show and resume do.
        public var showsWelcome: Bool {
            switch self {
            case .show, .resume: true
            case .recordSilently, .nothing: false
            }
        }
    }

    /// - Parameters:
    ///   - savedPage: `app_state.setup_page` through `SetupPage.stored(_:)` — the page the
    ///     window was last on, or nil when it has never been left, was a page this build no
    ///     longer has, or could not be read. Only ever consulted where the window is shown at
    ///     all, so it can never re-onboard an install or resume one that is finished.
    ///   - onboardedAt: `app_state.onboarded_at`, or nil when it is absent *or* unreadable.
    ///   - hasCaptures: whether the `captures` table holds a single row.
    ///   - hasStartOnLaunchRow: whether `start_capturing_on_launch` has ever been written, which
    ///     is true exactly when somebody has used Settings → General on this install.
    ///   - databaseOpen: false when a configuration or storage fault left `db` nil, in which
    ///     case nothing above could be read and nothing can be written yet.
    public static func decide(
        savedPage: SetupPage? = nil,
        onboardedAt: Date?,
        hasCaptures: Bool,
        hasStartOnLaunchRow: Bool,
        databaseOpen: Bool
    ) -> Decision {
        // First, and before the database question: a date that is already known — read from
        // `app_state`, or held in memory because the welcome was finished during a launch that
        // had no database to write to — settles it. Without this the no-database case below
        // would show the window again on every reload, which is the loop this must not become.
        guard onboardedAt == nil else { return .nothing }
        // No database: `onboarded_at` can be neither read nor written, so the two signals below
        // are unknowable too. Explaining the app to somebody whose configuration is broken is
        // still better than starting nothing behind a menu that only says "Configuration error",
        // and `AppModel` persists the key once the database opens.
        guard databaseOpen else { return show(savedPage) }
        // An install that has captured anything, or that has ever been told whether to start
        // capturing on launch, has been running since before this window existed. It gets the
        // key written under it and is never interrupted.
        if hasCaptures || hasStartOnLaunchRow { return .recordSilently }
        return show(savedPage)
    }

    /// The `.show` branches, with the stored page folded back in: the two `guard`s above stay
    /// the whole rule, and a page is only ever come back to on a launch that was going to show
    /// the window anyway.
    private static func show(_ savedPage: SetupPage?) -> Decision {
        guard let savedPage else { return .show }
        return .resume(page: savedPage)
    }

    /// The one sentence above a resumed page's heading: the fact first, in the second person,
    /// and nothing about the person in it.
    ///
    /// Said on the way back from the relaunch macOS forces, which is the only way this window
    /// ever reopens mid-sequence — so the thing the user was waiting to hear is whether the
    /// grant arrived.
    ///
    /// Nil once the grant is on (G2): the Screen Recording page's own banner, whose check draws
    /// itself, says that, and a second "Screen Recording is on" above the heading would say it
    /// twice (G6). Only the answer the page cannot show by itself is a line.
    public static func resumeLine(screenRecording: Bool) -> String? {
        screenRecording ? nil : L10n.string("Screen Recording is still off.")
    }
}
