import Foundation

/// Settings → Connections' one Calendar row (B5). There used to be two: Calendar, and under it a
/// "Google account" row with its own pill, Reconnect and Disconnect, which stayed even while
/// Calendar read this Mac and the Google sign-in went unused. Now the Calendar row's line names
/// the way it reads (this Mac's calendars, or Google Cloud and the address), and it carries the
/// one action that path needs.
///
/// Pure: the view draws this, and a test walks the matrix of Mac access × Google grant.
public struct CalendarRow: Equatable, Sendable {
    /// Where the Google sign-in stands, as `IntegrationsModel.GoogleState` says.
    public enum Grant: Equatable, Sendable {
        /// No OAuth client saved, so there is nothing to sign in with.
        case notConfigured
        case disconnected
        /// The browser is open on Google's consent page.
        case connecting
        case connected(email: String?)
        case failed(String)
    }

    public enum Pill: Equatable, Sendable {
        case connected
        case notConnected
        /// Something only you can fix, in the card's own words ("Sign in again").
        case needs(String)
    }

    /// The one button the row shows beside its pill, if any.
    public enum Action: Equatable, Sendable {
        case none
        /// Nothing chosen yet: the sheet, which offers this Mac's calendars first.
        case setUp
        /// A client is saved but nobody signed in: the browser.
        case connectGoogle
        /// The sign-in ran out of its seven days.
        case reconnect
        /// The last attempt at the browser failed or was cancelled.
        case tryAgain
    }

    public let detail: String
    /// What the last attempt at signing in said, under the line.
    public let note: String?
    public let pill: Pill
    public let action: Action
    /// Waiting on the browser: the row opens the strip with Open it again and Cancel, and hides
    /// its action until the answer comes.
    public let waiting: Bool

    /// The row's name, whichever way it reads. The source's own name is "Google Calendar", which
    /// was wrong above "This Mac's calendars · Synced just now": the line says where the events
    /// come from, so the name above it names neither.
    public static var title: String { L10n.string("Calendar") }

    /// The words the row and the Calendar sheet both show while the browser is open.
    public static var waitingLine: String { L10n.string("Waiting for you in the browser") }
    /// The one thing to know on Google's side, under it.
    public static var unverifiedHint: String {
        L10n.string("Google shows an unverified-app screen first: choose Advanced, then continue.")
    }

    public static func make(
        card: IntegrationCard,
        macGranted: Bool,
        grant: Grant,
        needsReconnect: Bool
    ) -> CalendarRow {
        let waiting = grant == .connecting
        let cardPill = pill(for: card)

        // This Mac's calendars win over the Calendar API (`CalendarSource.backend`), so a Google
        // grant left over from before is not this row's business: the sheet tidies it.
        if macGranted {
            return CalendarRow(
                detail: L10n.format("This Mac's calendars · %@", card.rowDetail),
                note: nil, pill: cardPill, action: .none, waiting: waiting
            )
        }

        let notSignedIn = L10n.string("Google Cloud · not signed in")
        let paused = L10n.string("Google Cloud · paused until you reconnect")
        switch grant {
        case .notConfigured:
            return CalendarRow(
                detail: card.rowDetail, note: nil, pill: cardPill,
                action: card.isConfigured ? .none : .setUp, waiting: false
            )
        case .disconnected:
            return CalendarRow(
                detail: notSignedIn, note: nil, pill: .notConnected, action: .connectGoogle, waiting: false
            )
        case .connecting:
            // The line stays what it was while the browser is open; only the action steps aside.
            let detail = !card.isConfigured ? notSignedIn : (needsReconnect ? paused : card.rowDetail)
            return CalendarRow(detail: detail, note: nil, pill: cardPill, action: .none, waiting: true)
        case let .connected(email):
            if needsReconnect {
                return CalendarRow(
                    detail: paused, note: nil, pill: .needs(card.statusText), action: .reconnect, waiting: false
                )
            }
            switch card.state {
            case .connected, .notSetUp:
                // A card still `notSetUp` beside a grant is the one from before Google said yes:
                // a stored grant is what makes Calendar set up, and the first sync redraws the
                // card a moment later. The address is the news, so it shows now.
                let detail = email.map { L10n.format("Google Cloud · %@", $0) }
                    ?? (card.state == .connected
                        ? L10n.format("Google Cloud · %@", card.rowDetail)
                        : L10n.string("Google Cloud · signed in"))
                return CalendarRow(detail: detail, note: nil, pill: .connected, action: .none, waiting: false)
            case .refused, .failed:
                // Signed in, but the last round failed for another reason: say that one.
                return CalendarRow(
                    detail: L10n.format("Google Cloud · %@", card.rowDetail),
                    note: nil, pill: cardPill, action: .none, waiting: false
                )
            }
        case let .failed(message):
            return CalendarRow(
                detail: card.isConfigured ? L10n.format("Google Cloud · %@", card.rowDetail) : notSignedIn,
                note: message,
                pill: card.isConfigured ? cardPill : .notConnected,
                action: .tryAgain,
                waiting: false
            )
        }
    }

    static func pill(for card: IntegrationCard) -> Pill {
        switch card.state {
        case .notSetUp: return .notConnected
        case .connected: return .connected
        case .refused, .failed: return .needs(card.statusText)
        }
    }
}
