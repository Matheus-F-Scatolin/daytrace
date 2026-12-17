import Foundation

/// Capture's Access card (F1): which permissions are on it, where it sits, and the one next step
/// each row offers. Here so the rules are tested rather than assembled in a view.
///
/// The card holds only the steps still open. It sits at the top of Capture while something needs
/// you; a step that gets allowed shows Allowed for a beat and then leaves (`leaving`), and once
/// nothing needs you the card goes too. An optional grant you said "Not now" to, or Notifications
/// never asked, still has to be reachable, so with no card those rows sit in a plain Access group
/// at the foot of the page. A permission that is allowed is never listed anywhere.
public enum AccessPermission: String, CaseIterable, Sendable, Hashable {
    case screenRecording
    case accessibility
    case browsers
    case notifications
}

/// Where the browsers stand, from every installed browser's Automation answer.
public enum AccessBrowsers: Equatable, Sendable {
    /// Every browser that answered said yes.
    case allowed
    /// One has not been asked, or one said no.
    case needsAnswer
    /// No browser to ask: none installed, or none running so macOS will not say.
    case nothingToAsk

    public init(_ browsers: [AutomationPermission.BrowserStatus]) {
        if browsers.contains(where: { $0.status == .notAsked || $0.status == .denied }) {
            self = .needsAnswer
        } else if browsers.contains(where: { $0.status == .allowed }) {
            self = .allowed
        } else {
            self = .nothingToAsk
        }
    }
}

/// The facts the card is drawn from. Reads only: building one never raises a dialog (#79).
public struct AccessFacts: Equatable, Sendable {
    public var screenRecordingAllowed: Bool
    public var accessibilityAllowed: Bool
    public var accessibilitySkipped: Bool
    public var browsers: AccessBrowsers
    public var browsersSkipped: Bool
    public var notificationsAllowed: Bool

    public init(
        screenRecordingAllowed: Bool,
        accessibilityAllowed: Bool,
        accessibilitySkipped: Bool = false,
        browsers: AccessBrowsers,
        browsersSkipped: Bool = false,
        notificationsAllowed: Bool
    ) {
        self.screenRecordingAllowed = screenRecordingAllowed
        self.accessibilityAllowed = accessibilityAllowed
        self.accessibilitySkipped = accessibilitySkipped
        self.browsers = browsers
        self.browsersSkipped = browsersSkipped
        self.notificationsAllowed = notificationsAllowed
    }

    /// Whether this permission has nothing left to do: allowed, or (browsers) nobody to ask.
    public func isSettled(_ permission: AccessPermission) -> Bool {
        switch permission {
        case .screenRecording: return screenRecordingAllowed
        case .accessibility: return accessibilityAllowed
        case .browsers: return browsers != .needsAnswer
        case .notifications: return notificationsAllowed
        }
    }

    /// Whether this open permission is one you said "Not now" to.
    public func isSkipped(_ permission: AccessPermission) -> Bool {
        switch permission {
        case .accessibility: return accessibilitySkipped
        case .browsers: return browsersSkipped
        case .screenRecording, .notifications: return false
        }
    }
}

/// Which rows the card shows, or the foot group when there is no card.
public struct AccessLayout: Equatable, Sendable {
    /// The rows of the card at the top of Capture, or nil when there is no card.
    public var card: [AccessPermission]?
    /// The plain group at the foot of Capture: optional grants still off once nothing needs you.
    public var foot: [AccessPermission]
    /// How many rows need you; the card's headline counts these.
    public var needCount: Int
}

public enum AccessPlan {
    /// The permissions that need you: Screen Recording until it is allowed, and an optional one
    /// that is off unless you said "Not now" to it. Notifications never need you.
    public static func needsYou(_ facts: AccessFacts) -> [AccessPermission] {
        AccessPermission.allCases.filter { needsYou($0, facts) }
    }

    public static func needsYou(_ permission: AccessPermission, _ facts: AccessFacts) -> Bool {
        guard !facts.isSettled(permission) else { return false }
        switch permission {
        case .screenRecording: return true
        case .accessibility, .browsers: return !facts.isSkipped(permission)
        case .notifications: return false
        }
    }

    /// `leaving` are the rows that were just allowed and are still on screen for their beat;
    /// `holdingCard` keeps the card up while its last row leaves, so the card goes after it.
    public static func layout(
        _ facts: AccessFacts,
        leaving: Set<AccessPermission> = [],
        holdingCard: Bool = false
    ) -> AccessLayout {
        let rows = AccessPermission.allCases.filter { !facts.isSettled($0) || leaving.contains($0) }
        let needCount = needsYou(facts).count
        if needCount > 0 || holdingCard {
            return AccessLayout(card: rows, foot: [], needCount: needCount)
        }
        return AccessLayout(card: nil, foot: rows, needCount: 0)
    }

    /// The card's headline: how many rows need you, or "All set" while the last one leaves.
    public static func headline(needCount: Int) -> String {
        guard needCount > 0 else { return L10n.string("All set") }
        return L10n.plural(count: needCount, one: "%lld thing needs you", other: "%lld things need you")
    }

    /// Screen Recording's one button, which advances with what has happened.
    public enum ScreenRecordingStep: Equatable, Sendable {
        /// Not asked in this run: raise macOS's question. It falls back to System Settings when
        /// the answer is already no (#117).
        case allow
        /// Asked: a yes reaches Daytrace only once it starts again.
        case relaunch
        /// Asked, and this copy cannot relaunch itself (`swift run`): the pane is what is left.
        case openSystemSettings
    }

    public static func screenRecordingStep(askedThisRun: Bool, canRelaunch: Bool) -> ScreenRecordingStep {
        guard askedThisRun else { return .allow }
        return canRelaunch ? .relaunch : .openSystemSettings
    }

    /// The muted link on an optional row: "Not now" while it would remind you, "Remind me" once
    /// you said not now. The skip keys behind it are the old "Don't remind me" switches'.
    public enum ReminderLink: Equatable, Sendable {
        case notNow
        case remindMe

        public var text: String {
            switch self {
            case .notNow: return L10n.string("Not now")
            case .remindMe: return L10n.string("Remind me")
            }
        }
    }

    /// Nil on the rows that have no link (Screen Recording, Notifications) and on a row with
    /// nothing left to do.
    public static func reminderLink(_ permission: AccessPermission, _ facts: AccessFacts) -> ReminderLink? {
        switch permission {
        case .accessibility, .browsers:
            guard !facts.isSettled(permission) else { return nil }
            return facts.isSkipped(permission) ? .remindMe : .notNow
        case .screenRecording, .notifications:
            return nil
        }
    }

    /// The rows open in `old` and allowed in `new`: the ones that show Allowed for a beat and then
    /// leave. Browsers going quiet because the one waiting for a yes quit is not a yes, so that
    /// row simply goes, without the Allowed beat.
    public static func justSettled(from old: AccessFacts, to new: AccessFacts) -> Set<AccessPermission> {
        Set(AccessPermission.allCases.filter { permission in
            guard !old.isSettled(permission), new.isSettled(permission) else { return false }
            return permission != .browsers || new.browsers == .allowed
        })
    }
}
