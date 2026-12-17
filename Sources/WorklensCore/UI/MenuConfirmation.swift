import Foundation

/// A1: what you just asked for, said back on the menu the next time you open it.
///
/// Capture now, a delete, a budget raise, a reload and the disk sweeps all end in a `.done` or
/// `.info` notice, and until this no screen drew either: the menu only drew problems, and
/// Settings only open ones. This is the one row that does, at the top of the menu, for a minute:
/// `Captured this screen · just now`, with a check, or `Not captured · just now` with the info
/// glyph when the capture was skipped.
///
/// It is picked when the menu opens, not when the model was last rendered, so the age it states
/// and whether it is still there are both true at the moment you read them.
public struct MenuConfirmation: Equatable, Sendable {
    /// The notice it says.
    public let noticeID: UUID
    /// The notice's own menu words, with how long ago after the title.
    public let line: MenuLine
    /// A check for something done; the info glyph for something skipped or merely worth saying.
    public let glyph: StatusGlyph

    /// How long the row stays: a minute, for a skipped capture as for a finished one. Long
    /// enough to open the menu and read it; short enough that it never reads as the state.
    public static let visibility: TimeInterval = Notice.doneVisibility
    /// Under this many seconds the row says `just now`.
    public static let justNow: TimeInterval = 15

    public init(noticeID: UUID, line: MenuLine, glyph: StatusGlyph) {
        self.noticeID = noticeID
        self.line = line
        self.glyph = glyph
    }

    /// The newest `.done` or `.info` notice from the last minute that was written for the menu,
    /// or nil. Problems are never confirmations: they have the rows under the status line.
    ///
    /// Only a notice that carries its own `menu` words is said here. The rest — a reload the
    /// file watcher did, the hotkey's record (its HUD already answered), a sentence kept in
    /// English for the Activity list — were never meant for a menu row, and splitting one at its
    /// colon would put a paragraph, or an untranslated one, at the top of the menu.
    public static func pick(
        _ notices: [Notice], now: Date, locale: Locale = Format.fixed
    ) -> MenuConfirmation? {
        let recent = notices.filter { notice in
            guard notice.kind != .problem, notice.dismissedAt == nil, notice.menu != nil else {
                return false
            }
            let age = now.timeIntervalSince(notice.at)
            // A notice stamped a moment in the future (a clock that stepped back) is still new.
            return age < visibility && age > -visibility
        }
        guard let newest = recent.max(by: { $0.at < $1.at }) else { return nil }
        guard let words = newest.menu else { return nil }
        let title = words.title + " \u{00B7} " + ago(now.timeIntervalSince(newest.at), locale: locale)
        return MenuConfirmation(
            noticeID: newest.id,
            line: MenuLine(title: title, subtitle: words.subtitle),
            glyph: newest.kind == .done ? .done : .info)
    }

    /// `just now`, then `20 s ago` in steps of five seconds, so the row does not count past you.
    public static func ago(_ seconds: TimeInterval, locale: Locale = Format.fixed) -> String {
        guard seconds >= justNow else { return L10n.string("just now") }
        let stepped = Int(seconds) / 5 * 5
        return L10n.format("%@ s ago", Format.count(stepped, locale: locale))
    }
}
