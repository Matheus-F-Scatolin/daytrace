import Foundation

/// One account whose calendars Daytrace reads on this Mac, as the setup steps list it: a name and
/// a count, never an event.
public struct MacCalendarAccount: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    /// How many of its calendars Daytrace reads (yours, not subscriptions or read-only ones).
    public let calendars: Int
    public let isGoogle: Bool

    public init(id: String, title: String, calendars: Int, isGoogle: Bool) {
        self.id = id
        self.title = title
        self.calendars = calendars
        self.isGoogle = isGoogle
    }

    /// Whether an account looks like Google. EventKit never names the provider, so this reads what
    /// it does say: macOS titles the account "Google" or with its address, and Google titles the
    /// main calendar with the address too. One renamed at both ends is missed, which is why the
    /// step's words ask you to look at the list rather than say Google is absent.
    public static func looksLikeGoogle(title: String, calendarTitles: [String], isCalDAV: Bool) -> Bool {
        guard isCalDAV else { return false }
        let name = title.lowercased()
        if name.contains("icloud") { return false }
        if name.contains("google") || name.contains("gmail") { return true }
        return ([title] + calendarTitles).contains(where: isAddress)
    }

    private static func isAddress(_ text: String) -> Bool {
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !text.contains(" ")
    }

    /// `3 calendars`.
    public var countLine: String {
        L10n.plural(count: calendars, one: "%lld calendar", other: "%lld calendars")
    }
}

/// The two steps of reading this Mac's calendars, in the order that lets Daytrace check the second
/// one: allow access, then add the Google account if it is not here yet. Allowing alone used to
/// show a green check even on a Mac with no Google account on it.
///
/// Pure: the welcome window and the Settings sheet both draw this.
public struct MacCalendarSteps: Equatable, Sendable {
    public let allow: CalendarCloudSteps.Step
    public let google: CalendarCloudSteps.Step

    public static func make(mac: MacCalendarAccess.State, accounts: [MacCalendarAccount]) -> MacCalendarSteps {
        guard mac == .granted else { return MacCalendarSteps(allow: .current, google: .todo) }
        return MacCalendarSteps(allow: .done, google: accounts.contains(where: \.isGoogle) ? .done : .current)
    }
}
