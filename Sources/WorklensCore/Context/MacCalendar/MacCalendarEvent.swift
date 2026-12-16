import Foundation

/// One event as this Mac's calendar store has it, already copied out of EventKit: Google Calendar
/// read through System Settings → Internet Accounts, with no OAuth client of your own
/// (https://github.com/Matheus-F-Scatolin/worklens/issues/22).
///
/// A plain value so the mapping and the sync can be tested without EventKit, without a Calendar
/// permission and without a Mac that has any account added: `EventKitCalendarReader` is the one
/// place that touches `EKEvent`, and everything it hands back is one of these.
public struct MacCalendarEvent: Sendable, Equatable {
    /// One person or room on the invite.
    public struct Attendee: Sendable, Equatable {
        /// From the participant's `mailto:` URL. Nil when it has none, which EventKit allows.
        public var email: String?
        /// Google's spelling (`accepted`, `declined`, `tentative`, `needsAction`), so a row from
        /// this Mac reads exactly like one from the Calendar API and nothing downstream branches.
        public var responseStatus: String?
        /// EventKit's `isCurrentUser`, or one of your addresses (`MacCalendarSync.yourAddresses`).
        public var isYou: Bool

        public init(email: String?, responseStatus: String?, isYou: Bool) {
            self.email = email
            self.responseStatus = responseStatus
            self.isYou = isYou
        }
    }

    /// `ek:` plus the event's external identifier, and the occurrence's original start for one
    /// instance of a recurring event, whose instances all share that identifier.
    public var id: String
    public var title: String?
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var location: String?
    public var notes: String?
    public var url: String?
    public var isCancelled: Bool
    public var attendees: [Attendee]

    public init(
        id: String,
        title: String?,
        start: Date,
        end: Date,
        isAllDay: Bool,
        location: String? = nil,
        notes: String? = nil,
        url: String? = nil,
        isCancelled: Bool = false,
        attendees: [Attendee] = []
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.url = url
        self.isCancelled = isCancelled
        self.attendees = attendees
    }

    /// Whether this is your own event: one with nobody on it (a block on your own calendar), or
    /// one you are invited to. A colleague's meeting that only reached this Mac because their
    /// calendar is shared with you is theirs, and `ContextSyncSource` stores only your own.
    public var isYours: Bool {
        attendees.isEmpty || attendees.contains { $0.isYou }
    }

    /// Whether you said no.
    public var youDeclined: Bool {
        attendees.contains { $0.isYou && $0.responseStatus == "declined" }
    }
}

/// Where `CalendarSource` gets this Mac's events from. `EventKitCalendarReader` in the app; a fake
/// in the tests.
public protocol MacCalendarReader: Sendable {
    /// Whether Worklens may read this Mac's calendars. Cheap, no prompt, no network.
    var isAuthorized: Bool { get }

    /// Every event in `window` on the calendars that are yours, including cancelled ones so the
    /// sync can remove them. The listing is complete: an event it leaves out is not there.
    func events(in window: DateInterval) throws -> [MacCalendarEvent]
}

/// The reader a `CalendarSource` built without one gets: never authorized, so the source behaves
/// exactly as it did before this Mac's calendars could be read, and no test ever reaches EventKit.
public struct NoMacCalendar: MacCalendarReader {
    public init() {}
    public var isAuthorized: Bool { false }
    public func events(in window: DateInterval) throws -> [MacCalendarEvent] { [] }
}

// MARK: - Mapping and sync (pure, apart from the store)

/// The half of `CalendarSource` that reads this Mac instead of the Calendar API.
enum MacCalendarSync {
    /// Prefixed so a row from this Mac can never be mistaken for one from the Calendar API, whose
    /// ids have no colon.
    static let idPrefix = "ek:"

    static func sync(
        reader: any MacCalendarReader,
        window: DateInterval,
        into store: ContextEventStore,
        config: Config
    ) throws -> SyncResult {
        guard reader.isAuthorized else {
            throw ContextSyncError.notConfigured("Calendar access")
        }
        var result = SyncResult()
        var listed = Set<String>()

        for event in try reader.events(in: window) {
            try Task.checkCancellation()
            if event.isCancelled {
                if try store.delete(source: .calendar, externalId: event.id, config: config) {
                    result.updated += 1
                } else {
                    result.skipped += 1
                }
                continue
            }
            // Not listed, so a row stored before the rule existed is removed below.
            guard event.isYours else {
                result.skipped += 1
                continue
            }
            listed.insert(event.id)
            switch try store.save(map(event)) {
            case .inserted: result.inserted += 1
            case .updated: result.updated += 1
            case .unchanged: result.skipped += 1
            }
        }

        // EventKit's listing is local and complete, so whatever the window held and the listing
        // no longer names is gone: an event deleted on another device, or the Calendar API's rows
        // from before this Mac's calendars were allowed. No margin, unlike the Calendar API: a
        // local predicate matches on absolute times and cannot disagree about a time zone.
        for id in try store.externalIds(source: .calendar, overlapping: window) where !listed.contains(id) {
            if try store.delete(source: .calendar, externalId: id, config: config) { result.updated += 1 }
        }
        return result
    }

    /// The same row `CalendarSource.map` makes from the Calendar API, by the same rules.
    static func map(_ event: MacCalendarEvent) -> ContextEvent {
        var event = event
        event.attendees = sortedAttendees(event.attendees)
        let start = event.start
        let end = max(event.end, start)
        return ContextEvent(
            source: .calendar,
            externalId: event.id,
            startAt: start,
            endAt: end,
            title: event.title?.nonEmpty,
            participantsJson: ContextEvent.encodeParticipants(participants(event.attendees)),
            bodyMd: ContextBody.inline(event.notes),
            bodyPath: nil,
            // An all-day entry is a label on the day, not an hour you sat in a call; a meeting you
            // declined is one you did not attend; one that runs for days is not a call at all.
            isMeeting: !event.isAllDay && !event.youDeclined
                && end.timeIntervalSince(start) <= CalendarSource.longestMeeting
                && isConference(event),
            rawJson: GranolaSource.encode(raw(event))
        )
    }

    /// EventKit lists an event's attendees in a different order from one process to the next, so
    /// without a fixed order every relaunch would rewrite each invite's row with the same content.
    static func sortedAttendees(_ attendees: [MacCalendarEvent.Attendee]) -> [MacCalendarEvent.Attendee] {
        attendees.sorted { lhs, rhs in
            let left = (lhs.email ?? "", lhs.responseStatus ?? "", lhs.isYou ? 1 : 0)
            let right = (rhs.email ?? "", rhs.responseStatus ?? "", rhs.isYou ? 1 : 0)
            return left < right
        }
    }

    /// A conferencing link in the event's URL, location or notes. Google writes the Meet link into
    /// the notes it hands Internet Accounts, so this finds the same calls `hangoutLink` does.
    static func isConference(_ event: MacCalendarEvent) -> Bool {
        let haystack = [event.url, event.location, event.notes]
            .compactMap { $0 }.joined(separator: " ").lowercased()
        return CalendarSource.conferenceHints.contains { haystack.contains($0) }
    }

    /// `email (status)`, exactly as `CalendarSource.participants` spells it.
    static func participants(_ attendees: [MacCalendarEvent.Attendee]) -> [String] {
        attendees.compactMap { attendee in
            guard let email = attendee.email?.nonEmpty else { return nil }
            guard let status = attendee.responseStatus?.nonEmpty else { return email }
            return "\(email) (\(status))"
        }
    }

    /// What `raw_json` keeps: the fields `CalendarSource.trimmed` keeps, in the Calendar API's
    /// names where there is one.
    static func raw(_ event: MacCalendarEvent) -> JSONValue {
        var object: [String: JSONValue] = [
            "id": .string(event.id),
            "origin": .string("eventkit"),
            "start": .string(ContextDates.iso8601(event.start)),
            "end": .string(ContextDates.iso8601(event.end)),
            "allDay": .bool(event.isAllDay),
            "attendees": .array(event.attendees.map { attendee in
                var fields: [String: JSONValue] = ["self": .bool(attendee.isYou)]
                if let email = attendee.email { fields["email"] = .string(email) }
                if let status = attendee.responseStatus { fields["responseStatus"] = .string(status) }
                return .object(fields)
            }),
        ]
        if let title = event.title { object["summary"] = .string(title) }
        if let location = event.location { object["location"] = .string(location) }
        if let url = event.url { object["url"] = .string(url) }
        return .object(object)
    }

    /// The external id a row gets. One instance of a recurring event is told apart by the start it
    /// was scheduled for, which EventKit keeps as `occurrenceDate` even when that one instance is
    /// moved, so moving it updates the row instead of replacing it.
    static func externalId(identifier: String, occurrence: Date?) -> String {
        guard let occurrence else { return idPrefix + identifier }
        return idPrefix + identifier + "_" + ContextDates.iso8601(occurrence)
    }

    /// EventKit's participant status, in the Calendar API's words.
    static func responseStatus(_ raw: Int) -> String? {
        // EKParticipantStatus: unknown 0, pending 1, accepted 2, declined 3, tentative 4,
        // delegated 5, completed 6, inProcess 7.
        switch raw {
        case 1: return "needsAction"
        case 2: return "accepted"
        case 3: return "declined"
        case 4: return "tentative"
        case 5: return "delegated"
        case 6: return "completed"
        case 7: return "inProcess"
        default: return nil
        }
    }

    /// What one account on this Mac tells about who you are: its name, the names of its calendars
    /// that are read, and the addresses EventKit's `isCurrentUser` marked on their events.
    struct AccountNames: Sendable, Equatable {
        var title: String
        var calendarTitles: [String]
        var markedAsYou: Set<String> = []
    }

    /// Your own addresses, for the attendees EventKit's `isCurrentUser` leaves unmarked.
    ///
    /// An account named after an address (Exchange, most CalDAV) is named after yours. Google's is
    /// named "Google", but it names your primary calendar after your address, so a calendar name
    /// counts too, only when it is the account's one calendar named that way: a colleague's
    /// calendar shared with you, edits allowed, sits in the same account under *their* address,
    /// and when two names compete neither is trusted. Names are only a fallback: an account where
    /// EventKit already marked someone as you adds no calendar name at all.
    static func yourAddresses(_ accounts: [AccountNames]) -> Set<String> {
        var yours = Set<String>()
        for account in accounts {
            yours.formUnion(account.markedAsYou.map { $0.lowercased() })
            let title = account.title.lowercased()
            if title.contains("@") {
                yours.insert(title)
                continue
            }
            guard account.markedAsYou.isEmpty else { continue }
            let named = Set(account.calendarTitles.map { $0.lowercased() }.filter { $0.contains("@") })
            if named.count == 1, let only = named.first { yours.insert(only) }
        }
        return yours
    }

    /// The address in a `mailto:` URL, lowercased, or nil.
    static func email(fromParticipantURL url: URL?) -> String? {
        guard let url, url.scheme?.lowercased() == "mailto" else { return nil }
        let address = url.absoluteString.dropFirst("mailto:".count)
            .split(separator: "?").first.map(String.init) ?? ""
        let decoded = address.removingPercentEncoding ?? address
        return decoded.lowercased().nonEmpty
    }

    /// An all-day entry as one or more whole days: EventKit ends one at 23:59:59 of its last day,
    /// and the Calendar API path stores the next midnight.
    static func allDayEnd(_ end: Date, start: Date, calendar: Calendar = .current) -> Date {
        let rounded = calendar.startOfDay(for: end.addingTimeInterval(1))
        if rounded > start { return rounded }
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start)) ?? start
    }
}
