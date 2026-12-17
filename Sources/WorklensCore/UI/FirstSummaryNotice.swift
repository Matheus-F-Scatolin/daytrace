import Foundation

/// The Ready page's "Tell me when my first summary arrives" switch (G8), as logic and words.
///
/// On a fresh install nothing has asked macOS for Notifications (#131 and #246 keep the welcome
/// free of dialogs nobody asked for), so the "Your day has started." banner was silent for
/// everyone who closed the window after **Done**. This switch is the person asking: turning it
/// on raises the macOS dialog right then, and the banner itself still goes through
/// `NotificationConsent`, as the `.firstSummary` moment.
///
/// The choice is an `app_state` row on the real ledger, `"on"` or `"off"`. No row means the
/// switch was never touched, and then the banner behaves as it always has: posted when macOS
/// already allows notifications, silent otherwise.
public enum FirstSummaryNotice {
    /// `app_state` key holding the person's choice.
    public static let key = "first_summary_notice"

    /// What the person set the switch to.
    public enum Choice: String, Sendable, CaseIterable, Equatable {
        case on
        case off
    }

    /// How the row is drawn.
    public enum Row: String, Sendable, CaseIterable, Equatable {
        /// The switch is off, with the row's one line about what it does.
        case off
        /// The switch is on: macOS allows notifications and the banner will be posted.
        case on
        /// The person turned it on and macOS says no: the switch is back off, a line says
        /// notifications are off for Daytrace, and a button opens System Settings.
        case blocked
    }

    /// What turning the switch on does.
    public enum TurnOn: String, Sendable, CaseIterable, Equatable {
        /// Raise the macOS dialog now; the person answers it.
        case ask
        /// macOS already allows notifications: the switch is simply on, nothing is asked.
        case on
        /// macOS has been told no, and asking again draws nothing: say so instead.
        case blocked
    }

    /// The row only shows where it can do something: an app bundle (`swift run` has no
    /// notifications at all) whose first summary has not arrived yet.
    public static func showsRow(notificationsAvailable: Bool, handedOff: Bool) -> Bool {
        notificationsAvailable && !handedOff
    }

    /// The row as the person sees it, from their choice and what macOS has been told.
    ///
    /// Already allowed shows on without asking, unless the person turned it off. Asked and left
    /// unanswered (the dialog closed) is off: the switch never promises a banner that cannot be
    /// drawn.
    public static func row(choice: Choice?, system: NotificationConsent.SystemState) -> Row {
        switch system {
        case .allowed: return choice == .off ? .off : .on
        case .denied: return choice == .on ? .blocked : .off
        case .notAsked: return .off
        }
    }

    /// Whether a first-summary banner waits rather than being decided now: the Ready page raised
    /// the macOS dialog and it has not been answered yet. Decided under that dialog, the banner
    /// would read `.notAsked`, stay quiet and be spent, so the one notification asked for would
    /// never come; it is decided again once the answer is in.
    public static func holdsBanner(askInFlight: Bool) -> Bool {
        askInFlight
    }

    /// What flipping the switch on does under what macOS has been told.
    public static func turnOn(system: NotificationConsent.SystemState) -> TurnOn {
        switch system {
        case .notAsked: return .ask
        case .allowed: return .on
        case .denied: return .blocked
        }
    }

    // MARK: Words

    public static let title = L10n.string("Tell me when my first summary arrives")
    /// Under the switch while it is off and macOS has never been asked: what it does, and that
    /// macOS asks first.
    public static let offLine = L10n.string("One notification, quoting your first summary. macOS asks you first.")
    /// Under the switch while it is off and macOS has already answered, so turning it on asks
    /// nothing: what it does, without promising a dialog that will not come.
    public static let offLineAnswered = L10n.string("One notification, quoting your first summary.")
    /// Under the switch once macOS has said yes.
    public static let onLine = L10n.string("You get one notification when it arrives.")
    /// Under the switch when macOS says no.
    public static let blockedLine = L10n.string(
        "Notifications are off for Daytrace. You can turn them on in System Settings.")

    /// The line under the switch for a row. An off switch says macOS asks first only where it
    /// will: allowed or denied, turning it on raises no dialog.
    public static func line(for row: Row, system: NotificationConsent.SystemState) -> String {
        switch row {
        case .off: return system == .notAsked ? offLine : offLineAnswered
        case .on: return onLine
        case .blocked: return blockedLine
        }
    }
}
