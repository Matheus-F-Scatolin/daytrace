import Foundation

/// One status vocabulary for the whole app (F6): the same fact draws the same pill and says the
/// same words in the welcome window, in Settings and in a setup sheet.
///
/// Every pill has one of three tones, and every tone has its own glyph, so a status survives with
/// the colour taken out of it: ✓ ok, ○ off, ● needs you (in the accent).
public enum StatusTone: String, CaseIterable, Sendable {
    /// Working: allowed, connected.
    case ok
    /// Nothing wrong, nothing on: off, not connected, not asked.
    case off
    /// Something only you can fix: a missing yes, a sign-in that lapsed.
    case need

    /// How a `StatusLevel` decided elsewhere reads as a pill: anything worth a look needs you,
    /// anything with no status to report is off.
    public init(_ level: StatusLevel) {
        switch level {
        case .ok: self = .ok
        case .attention, .problem: self = .need
        case .neutral, .muted: self = .off
        }
    }

    /// The glyph in front of the words. The pill draws it; the text never carries its own.
    public var glyph: Character {
        switch self {
        case .ok: return "\u{2713}"
        case .off: return "\u{25CB}"
        case .need: return "\u{25CF}"
        }
    }

    /// The words a pill shows: the text without a glyph the caller typed in front of it, so a
    /// caller still writing "✓ Allowed" gets one check, not two.
    public static func displayText(_ text: String) -> String {
        var rest = Substring(text)
        while let first = rest.first, first == " " || allCases.contains(where: { $0.glyph == first }) {
            rest = rest.dropFirst()
        }
        return rest.isEmpty ? text : String(rest)
    }

    /// What VoiceOver says for a pill: the thing the status is about, then the status
    /// ("Screen Recording: Allowed"), or the status alone when there is no subject.
    public static func spokenLabel(subject: String?, text: String) -> String {
        let words = displayText(text)
        guard let subject, !subject.isEmpty else { return words }
        return "\(subject): \(words)"
    }
}

/// The words, one set per kind of fact: a permission is Allowed, Off or Needs a yes; an account is
/// Connected, Not connected or Needs reconnecting. Nothing else says "Granted", "Signed out" or
/// "Unknown" for the same states.
public enum StatusWord: String, CaseIterable, Sendable {
    case allowed
    case off
    case needsAYes
    case connected
    case notConnected
    case needsReconnecting

    public var tone: StatusTone {
        switch self {
        case .allowed, .connected: return .ok
        case .off, .notConnected: return .off
        case .needsAYes, .needsReconnecting: return .need
        }
    }

    public var text: String {
        switch self {
        case .allowed: return L10n.string("Allowed")
        case .off: return L10n.string("Off")
        case .needsAYes: return L10n.string("Needs a yes")
        case .connected: return L10n.string("Connected")
        case .notConnected: return L10n.string("Not connected")
        case .needsReconnecting: return L10n.string("Needs reconnecting")
        }
    }

    /// A permission's word. One Daytrace cannot work without (Screen Recording) needs a yes while
    /// it is missing; an optional one is simply off.
    public static func permission(granted: Bool, required: Bool) -> StatusWord {
        granted ? .allowed : required ? .needsAYes : .off
    }

    /// An account's word: a sign-in that lapsed needs you, one never made is just not connected.
    public static func account(connected: Bool, lapsed: Bool = false) -> StatusWord {
        connected ? .connected : lapsed ? .needsReconnecting : .notConnected
    }
}
