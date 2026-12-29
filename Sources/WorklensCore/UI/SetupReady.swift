import Foundation

// G6: say each thing once. The welcome window used to repeat a 27-word sentence about capture
// under every page, and its last page opened with "Everything above is set" even after both
// steps had been skipped, right above a note saying nothing would be captured. What replaced
// them lives here, where it can be tested: a pill that follows the live scheduler, a last-page
// line that counts what is still off, and the checklist that shows which.

/// The pill at the top right of the welcome window, beside the step dots (G6).
///
/// It follows the scheduler, never the page: the menu's **Start capturing** works while this
/// window is open, so a fixed "Not capturing yet" would go stale the moment somebody pressed it.
/// The whole sentence the old footer carried is the pill's hover text.
public enum SetupCaptureBadge: Equatable, Sendable {
    /// The launch gate still holds the scheduler, or capture is paused or stopped.
    case notYet
    /// The capture loop is on, whatever the last tick decided.
    case capturing

    /// Nil when there is nothing worth saying: the window was opened again from Settings on an
    /// install that is past setup and is not capturing right now. "Not yet" would be untrue
    /// there, and the menu already says paused.
    public init?(scheduler: SchedulerState, setupPending: Bool) {
        if Self.isCapturing(scheduler) {
            self = .capturing
        } else if setupPending {
            self = .notYet
        } else {
            return nil
        }
    }

    /// Whether the loop is on. Idle, locked, asleep and over budget are the loop deciding to
    /// skip a tick, not capture being off; a missing grant is capture that can see nothing.
    public static func isCapturing(_ state: SchedulerState) -> Bool {
        switch state {
        case .running, .idle, .locked, .asleep, .budgetExceeded: true
        case .stopped, .paused, .permissionMissing: false
        }
    }

    public var label: String {
        switch self {
        case .notYet: L10n.string("Not capturing yet")
        case .capturing: L10n.string("Capturing")
        }
    }

    /// The pill's hover text, and what VoiceOver reads after the label.
    public var help: String {
        switch self {
        case .notYet: SetupCopy.nothingCapturedYet
        case .capturing: L10n.string("Daytrace is capturing. Finishing this window keeps it running.")
        }
    }
}

/// One row of the last page's checklist (G6).
public struct SetupChecklistRow: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        /// Done: a check.
        case on
        /// Skipped, and offered again by the menu: a dash, never red.
        case off
        /// Not part of setup at all.
        case optional
    }

    public enum Item: String, Equatable, Sendable {
        case screenRecording, summaries, calendar, claudeDesktop
    }

    public let item: Item
    public let kind: Kind
    public let title: String
    public let detail: String

    public var id: Item { item }
}

extension SetupProgress {
    /// How many of the two steps the window asks for are still off: Screen Recording and a way
    /// to summarize. Finishing the window is the third step the menu counts, and on the last
    /// page it is the button under your pointer, so it is not counted here.
    public var stillOff: Int {
        (screenRecording ? 0 : 1) + (summaries ? 0 : 1)
    }

    /// The last page's line, which depends on what was done (G6). Second person, and no
    /// "above": the earlier steps were on earlier pages.
    public var readyLine: String {
        switch stillOff {
        case 0: L10n.string("You\u{2019}re set. Here is where your days show up.")
        case 1: L10n.string("One thing is still off. Daytrace keeps offering it in the menu.")
        default: L10n.string("Two things are still off. Daytrace keeps offering them in the menu.")
        }
    }

    /// The last page's checklist: the two steps, then the two optional ones, your calendar and
    /// Claude Desktop.
    ///
    /// - Parameter order: the ways to summarize that are connected, first first
    ///   (`SummaryProviders.effective`). Empty when none is.
    /// - Parameter calendarConnected: Daytrace reads your calendar, through this Mac or Google Cloud.
    /// - Parameter calendarAccounts: the accounts read on this Mac, named so a missing one shows.
    /// - Parameter claudeDesktopConnected: Claude Desktop's configuration already points at this
    ///   app. The row then reads as done, a check, rather than as an optional extra beside a
    ///   Connected pill.
    /// - Parameter claudeDesktopLine: what that row says for now instead of its own line, while it
    ///   waits for Claude Desktop to quit or has just connected (UX 41).
    public func readyChecklist(
        order: [SummaryProvider], calendarConnected: Bool = false, calendarAccounts: [String] = [],
        claudeDesktopConnected: Bool = false, claudeDesktopLine: String? = nil
    ) -> [SetupChecklistRow] {
        [
            SetupChecklistRow(
                item: .screenRecording,
                kind: screenRecording ? .on : .off,
                title: L10n.string("Screen Recording"),
                detail: screenRecording
                    ? L10n.string("On") : L10n.string("Off. The menu keeps offering it.")),
            SetupChecklistRow(
                item: .summaries,
                kind: summaries ? .on : .off,
                title: L10n.string("Summaries"),
                detail: summaries
                    ? SetupCopy.summariesDetail(order)
                    : L10n.string("None yet. Settings \u{2192} Connections has them.")),
            SetupChecklistRow(
                item: .calendar,
                kind: calendarConnected ? .on : .optional,
                title: CalendarRow.title,
                detail: calendarConnected
                    ? calendarAccounts.isEmpty
                        ? L10n.string("Your meetings show up in your day.")
                        : L10n.format("Meetings from %@", calendarAccounts.joined(separator: ", "))
                    : L10n.string("Not connected. Settings \u{2192} Connections has it.")),
            SetupChecklistRow(
                item: .claudeDesktop,
                kind: claudeDesktopConnected ? .on : .optional,
                title: L10n.string("Claude Desktop"),
                detail: claudeDesktopLine ?? (claudeDesktopConnected
                    ? L10n.string("Ask Claude about your days.")
                    : L10n.string("Adds Daytrace to its settings, to ask about your days."))),
        ]
    }
}

extension SetupPage {
    /// The line under the heading, with the last page's counting what is still off (G6).
    public func summary(for progress: SetupProgress) -> String {
        self == .ready ? progress.readyLine : summary
    }
}

extension SetupCopy {
    /// The summaries row when something is connected: the one Daytrace tries first, and the
    /// rest in order after it.
    public static func summariesDetail(_ order: [SummaryProvider]) -> String {
        guard let first = order.first else { return L10n.string("Connected") }
        let names = order.map(SummaryConnection.name)
        switch order.count {
        case 1:
            switch first {
            case .claude: return L10n.string("Your Claude plan")
            case .codex: return L10n.string("Your ChatGPT plan")
            case .gemini: return L10n.string("Your Gemini key")
            }
        case 2:
            return L10n.format("%@ first, then %@", names[0], names[1])
        default:
            return L10n.format("%@ first, then %@, then %@", names[0], names[1], names[2])
        }
    }

    /// The one line under the checklist: where the days are read from once this window is gone.
    public static let readerFromRing = L10n.string("The reader opens from the ring in your menu bar.")
}
