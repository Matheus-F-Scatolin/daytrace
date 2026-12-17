import Foundation

/// The shortcut recorder's rules (F5), kept apart from the AppKit control so they are tested:
/// which keycaps it draws, what it says, and when a combination is refused before it is saved.
///
/// A refused combination never reaches the store: the old binding stays, the recorder shakes
/// and the row says why, naming the combination that stays.
public enum HotkeyRecording {
    /// A modifier key, in the order macOS writes them: ⌃ ⌥ ⇧ ⌘.
    public enum Modifier: Int, CaseIterable, Comparable, Sendable, Hashable {
        case control
        case option
        case shift
        case command

        public var glyph: String {
            switch self {
            case .control: return "⌃"
            case .option: return "⌥"
            case .shift: return "⇧"
            case .command: return "⌘"
            }
        }

        public static func < (lhs: Modifier, rhs: Modifier) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// The keycaps a binding is drawn as: its modifiers in order, then the key.
    public static func caps(_ modifiers: Set<Modifier>, key: String) -> [String] {
        modifiers.sorted().map(\.glyph) + [key]
    }

    /// Daytrace's two shortcuts, so a refusal can name what the other one does.
    public enum Shortcut: Equatable, Sendable {
        case pause
        case open

        public var other: Shortcut { self == .pause ? .open : .pause }
    }

    /// Why a combination was not taken.
    public enum Refusal: Equatable, Sendable {
        /// A key with no ⌃ ⌥ ⇧ ⌘: it would take that key from every app.
        case noModifier
        /// Daytrace's other shortcut already has it.
        case ownShortcut(Shortcut)
        /// macOS said another app holds it.
        case anotherApp
    }

    /// Asked before anything is saved, for the shortcut `slot`. `sameAsOther` is whether the
    /// other Daytrace shortcut is registered with this combination; another app's claim is only
    /// known by trying to register it.
    public static func refusal(for slot: Shortcut, hasModifier: Bool, sameAsOther: Bool) -> Refusal? {
        guard hasModifier else { return .noModifier }
        return sameAsOther ? .ownShortcut(slot.other) : nil
    }

    /// The row's note for a refusal. `attempted` is the combination pressed and `kept` the one
    /// that stays, both as glyphs (`⌥⇧W`); `kept` is nil when nothing is bound.
    public static func note(_ refusal: Refusal, attempted: String, kept: String?) -> String {
        switch refusal {
        case .noModifier:
            return L10n.string("Add ⌃, ⌥, ⇧ or ⌘ to the key, so it does not take that key from every app.")
        case .ownShortcut(.open):
            return withKept(L10n.format("%@ already opens Daytrace.", attempted), kept)
        case .ownShortcut(.pause):
            return withKept(L10n.format("%@ already pauses and resumes Daytrace.", attempted), kept)
        case .anotherApp:
            return withKept(L10n.format("Another app already uses %@.", attempted), kept)
        }
    }

    private static func withKept(_ first: String, _ kept: String?) -> String {
        guard let kept else { return first + " " + L10n.string("Pick another.") }
        return first + " " + L10n.format("Pick another; %@ stays.", kept)
    }

    /// What VoiceOver reads for a shortcut with nothing bound.
    public static var unsetValue: String { L10n.string("not set") }
    /// What the control shows with nothing bound.
    public static var clickToSet: String { L10n.string("Click to set") }
    /// While it listens: what VoiceOver reads, and what the control says until a key goes down.
    public static var listening: String { L10n.string("Press keys…") }
    public static var accessibilityHelp: String {
        L10n.string("Press Space to record a new combination; Escape cancels.")
    }

    /// Reset shows only once the binding differs from the one Daytrace starts with.
    public static func showsReset(stored: Bool, storedIsDefault: Bool) -> Bool {
        stored && !storedIsDefault
    }
}
