import AppKit
import EventKit
import Foundation
import os

/// This Mac's calendars, through EventKit. A Google account added in System Settings → Internet
/// Accounts with Calendars on lands here, signed in through Apple's own client: no Cloud project,
/// no consent screen in Testing, no sign-in that runs out every seven days.
///
/// The one file that touches `EKEventStore`. Everything it returns is a `MacCalendarEvent`, so
/// the mapping and the sync are tested without a Calendar permission.
public struct EventKitCalendarReader: MacCalendarReader {
    public init() {}

    public var isAuthorized: Bool { MacCalendarAccess.isGranted }

    public func events(in window: DateInterval) throws -> [MacCalendarEvent] {
        guard isAuthorized else { throw ContextSyncError.notConfigured("Calendar access") }
        // A fresh store per round: one made before access was granted keeps answering as if it
        // had none, and `EKEventStore` is not `Sendable`, so it is not kept on this value.
        let store = EKEventStore()
        let all = store.calendars(for: .event)
        let calendars = all.filter(Self.isYours)
        Self.noteSelection(all, kept: calendars.count)
        guard !calendars.isEmpty else { return [] }
        let predicate = store.predicateForEvents(
            withStart: window.start, end: window.end, calendars: calendars
        )
        let events = store.events(matching: predicate)
        let yours = MacCalendarSync.yourAddresses(Self.accounts(calendars, events: events))
        return events.compactMap { Self.copy($0, yourAddresses: yours) }
    }

    /// The accounts whose calendars are read, for the setup steps. Empty without the grant.
    public static func readableAccounts() -> [MacCalendarAccount] {
        guard MacCalendarAccess.isGranted else { return [] }
        let calendars = EKEventStore().calendars(for: .event).filter(isYours)
        return Dictionary(grouping: calendars) { $0.source?.sourceIdentifier ?? "" }
            .map { id, calendars in
                let source = calendars.first?.source
                let title = source?.title ?? ""
                return MacCalendarAccount(
                    id: id, title: title, calendars: calendars.count,
                    isGoogle: MacCalendarAccount.looksLikeGoogle(
                        title: title, calendarTitles: calendars.map(\.title),
                        isCalDAV: source?.sourceType == .calDAV))
            }
            .sorted { ($0.title, $0.id) < ($1.title, $1.id) }
    }

    /// Each account the read calendars belong to, with what it says about who you are.
    static func accounts(_ calendars: [EKCalendar], events: [EKEvent]) -> [MacCalendarSync.AccountNames] {
        var byAccount: [String: MacCalendarSync.AccountNames] = [:]
        for calendar in calendars {
            let key = calendar.source?.sourceIdentifier ?? ""
            byAccount[key, default: .init(title: calendar.source?.title ?? "", calendarTitles: [])]
                .calendarTitles.append(calendar.title)
        }
        for event in events {
            let key = event.calendar?.source?.sourceIdentifier ?? ""
            let marked = (event.attendees ?? []).filter(\.isCurrentUser)
                .compactMap { MacCalendarSync.email(fromParticipantURL: $0.url) }
            byAccount[key]?.markedAsYou.formUnion(marked)
        }
        return Array(byAccount.values)
    }

    // MARK: Which calendars

    /// Your own calendars: not a subscription (holidays, sports), not birthdays, and one you can
    /// edit. A colleague's calendar shared with you read-only, and the read-only calendars macOS
    /// adds itself (Siri Suggestions, Found in Mail), fail the last test.
    static func isYours(_ calendar: EKCalendar) -> Bool {
        switch calendar.type {
        case .subscription, .birthday: return false
        default: break
        }
        if calendar.isSubscribed { return false }
        return calendar.allowsContentModifications
    }

    private static let lastSelection = OSAllocatedUnfairLock<String?>(initialState: nil)

    /// One log line, counts only, whenever the set of calendars read changes: why a holiday or a
    /// shared calendar is missing from the timeline, without naming any calendar.
    private static func noteSelection(_ calendars: [EKCalendar], kept: Int) {
        var birthdays = 0, subscriptions = 0, readOnly = 0
        for calendar in calendars where !isYours(calendar) {
            if calendar.type == .birthday {
                birthdays += 1
            } else if calendar.type == .subscription || calendar.isSubscribed {
                subscriptions += 1
            } else {
                readOnly += 1
            }
        }
        let line = "Calendar: reading \(kept) of this Mac's \(calendars.count) calendars; skipped "
            + "\(readOnly) read-only, \(subscriptions) subscribed, \(birthdays) birthdays"
        let changed = lastSelection.withLock { last in
            defer { last = line }
            return last != line
        }
        if changed { Log.net.info(line) }
    }

    // MARK: Copying

    /// `yourAddresses` comes from every account read this round, never from the event's own
    /// calendar: on a colleague's calendar that is named after them, they are not you.
    static func copy(_ event: EKEvent, yourAddresses: Set<String>) -> MacCalendarEvent? {
        guard let identifier = (event.calendarItemExternalIdentifier ?? event.eventIdentifier)?.nonEmpty,
              let start = event.startDate, let rawEnd = event.endDate else { return nil }
        let end = event.isAllDay ? MacCalendarSync.allDayEnd(rawEnd, start: start) : rawEnd
        let attendees = (event.attendees ?? []).map { participant in
            let email = MacCalendarSync.email(fromParticipantURL: participant.url)
            return MacCalendarEvent.Attendee(
                email: email,
                responseStatus: MacCalendarSync.responseStatus(participant.participantStatus.rawValue),
                isYou: participant.isCurrentUser || email.map(yourAddresses.contains) == true
            )
        }
        return MacCalendarEvent(
            id: MacCalendarSync.externalId(
                identifier: identifier,
                occurrence: event.hasRecurrenceRules ? event.occurrenceDate : nil
            ),
            title: event.title,
            start: start,
            end: end,
            isAllDay: event.isAllDay,
            location: event.location,
            notes: event.notes,
            url: event.url?.absoluteString,
            isCancelled: event.status == .canceled,
            attendees: attendees
        )
    }
}

/// The macOS Calendar permission, in the shape of `AccessibilityPermission`.
///
/// Worklens asks for full access because reading is what it does; it never writes an event.
/// Granting it is yours to do, in the macOS prompt or in System Settings → Privacy & Security →
/// Calendars, and so is taking it back: no app can revoke its own grant.
public enum MacCalendarAccess {
    public enum State: String, Sendable, Equatable {
        case notDetermined
        case granted
        case denied
        /// Parental controls or a profile forbid it; nothing in System Settings will change that.
        case restricted
        /// Add-only access, which cannot read. Only an app that asked for less gets this.
        case writeOnly
    }

    /// Where the grant stands. Cheap, no prompt.
    public static var state: State {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .fullAccess: return .granted
        case .writeOnly: return .writeOnly
        @unknown default: return .denied
        }
    }

    public static var isGranted: Bool { state == .granted }

    /// Shows the macOS prompt the first time; after a refusal macOS answers on its own and only
    /// System Settings can change it. Returns the state once the prompt is answered.
    @discardableResult
    public static func request() async -> State {
        do {
            _ = try await EKEventStore().requestFullAccessToEvents()
        } catch {
            Log.ui.warn("Calendar access request failed")
        }
        return state
    }

    /// System Settings → Privacy & Security → Calendars.
    public static let privacySettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!

    /// System Settings → Internet Accounts, where the Google account is added.
    public static let internetAccountsURL =
        URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!

    public static func openPrivacySettings() { open(privacySettingsURL) }

    public static func openInternetAccounts() { open(internetAccountsURL) }

    private static func open(_ url: URL) {
        // NSWorkspace is AppKit: hop to the main thread rather than whatever thread called us.
        DispatchQueue.main.async { NSWorkspace.shared.open(url) }
    }
}
