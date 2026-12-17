import Foundation

/// Which of its three ways in the Calendar setup sheet shows (B2). It used to stack all of them,
/// 760 points tall: this Mac's calendars, the Google Cloud agent prompt, five manual steps, two
/// secret fields and the Google account, even when this Mac's calendars already worked and the
/// Google Cloud half drove nothing (`CalendarSource.backend` reads this Mac whenever it may).
///
/// Pure: the sheet draws this, and a test walks Mac access × what is saved × what you picked.
public enum CalendarSetupPath: Equatable, Sendable {
    /// This Mac's calendars are read. `staleGrant`: a Google Cloud sign-in is still stored and no
    /// longer used, so the sheet offers to disconnect it.
    case granted(staleGrant: Bool)
    /// Not asked yet, or turned off in System Settings (`denied`): one button that asks macOS, or
    /// that opens its settings.
    case askMac(denied: Bool)
    /// The Google Cloud stepper. `macRestricted`: this Mac does not let apps read calendars at
    /// all, so there is no other way in and no way back to offer.
    case googleCloud(macRestricted: Bool)

    /// The way you picked inside the sheet, which outranks what is saved until it closes.
    public enum Choice: Equatable, Sendable {
        case thisMac
        case googleCloud
    }

    /// - Parameters:
    ///   - mac: whether Daytrace may read this Mac's calendars.
    ///   - clientSaved: a Google Cloud client id and secret are both stored.
    ///   - hasGrant: a Google sign-in is stored.
    ///   - choice: what you picked in this sheet, if anything.
    public static func make(
        mac: MacCalendarAccess.State,
        clientSaved: Bool,
        hasGrant: Bool,
        choice: Choice?
    ) -> CalendarSetupPath {
        switch mac {
        case .granted:
            // This Mac wins over the Calendar API, so nothing else is worth showing.
            return .granted(staleGrant: hasGrant)
        case .restricted:
            return .googleCloud(macRestricted: true)
        case .notDetermined, .denied, .writeOnly:
            let denied = mac != .notDetermined
            switch choice {
            case .googleCloud?: return .googleCloud(macRestricted: false)
            case .thisMac?: return .askMac(denied: denied)
            // Someone already partway through Google Cloud comes back to their stepper.
            case nil: return clientSaved || hasGrant ? .googleCloud(macRestricted: false) : .askMac(denied: denied)
            }
        }
    }

    /// Whether the footer ends in Done (nothing is left to do here) rather than Close.
    public func endsWithDone(steps: CalendarCloudSteps?) -> Bool {
        switch self {
        case .granted: return true
        case .askMac: return false
        case .googleCloud: return steps?.connect == .done
        }
    }
}

/// The Google Cloud stepper's three steps (B2): create a client, paste it, connect your account.
/// A finished step folds to its title and a check, the rail fills down to the step you are on, and
/// the next one opens.
public struct CalendarCloudSteps: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        case todo
        case current
        case done
    }

    /// Create a Google Cloud client: the setup prompt, or the steps to do it yourself.
    public let create: Step
    /// Paste the client: the two fields, or "Client saved · Change" once they are stored.
    public let paste: Step
    /// Connect your Google account: the browser, then the address.
    public let connect: Step

    /// - Parameters:
    ///   - started: the setup prompt was copied, or something was typed into a field.
    ///   - clientSaved: the client id and secret are both stored.
    ///   - editingClient: the stored client is open again under Change.
    ///   - signedIn: Google said yes and the sign-in has not lapsed.
    public static func make(started: Bool, clientSaved: Bool, editingClient: Bool, signedIn: Bool) -> CalendarCloudSteps {
        let folded = clientSaved && !editingClient
        let create: Step = started || clientSaved ? .done : .current
        let paste: Step = folded ? .done : (create == .done ? .current : .todo)
        let connect: Step = folded ? (signedIn ? .done : .current) : .todo
        return CalendarCloudSteps(create: create, paste: paste, connect: connect)
    }

    public var all: [Step] { [create, paste, connect] }

    /// Whether the client fields are open, so the footer carries Save.
    public var takesClient: Bool { paste != .done }

    /// Whether the rail below step `index` (0-based) is filled: the step above it is finished.
    public func railFilled(below index: Int) -> Bool {
        all.indices.contains(index) && all[index] == .done
    }
}
