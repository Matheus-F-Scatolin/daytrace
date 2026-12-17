import Foundation

/// A10: the words of the menu's Delete confirm, and of the answer after it.
///
/// One confirm for one action. The menu's "Last 10 minutes…" and "Last hour…" used to ask in a
/// stock caution alert — "Delete 42 screenshots from the last 1 hour?" — whose Return did nothing
/// and whose body warned about money a plan user never spends; Settings → Privacy asked the
/// same thing inline, in ivory. Both now read the same shape: the stretch as a question, what
/// goes with it, and the ledger sentence only when Gemini was paid for something in it.
public struct DeleteConfirm: Equatable, Sendable {
    /// "Delete the last hour?"
    public var title: String
    /// "42 screenshots and what they describe." and, when money was spent, the ledger sentence.
    public var body: String
    /// The red button.
    public var confirm: String
    public var cancel: String

    public init(minutes: Int, frames: Int, spent: Double) {
        self.init(title: Self.title(minutes: minutes), frames: frames, spent: spent)
    }

    /// A stretch that is not "the last N minutes" — a range of days — with its own question.
    public init(title: String, frames: Int, spent: Double) {
        self.title = title
        var body = L10n.plural(
            count: frames, one: "%lld screenshot and what it describes.",
            other: "%lld screenshots and what they describe.")
        if spent > 0 { body += " " + Self.ledgerSentence }
        self.body = body
        confirm = L10n.string("Delete")
        cancel = L10n.string("Cancel")
    }

    /// The stretch as a question: "the last hour", never "the last 1 hour".
    public static func title(minutes: Int) -> String {
        if minutes < 60 {
            return L10n.plural(
                count: minutes, one: "Delete the last minute?", other: "Delete the last %lld minutes?")
        }
        if minutes == 60 { return L10n.string("Delete the last hour?") }
        return L10n.plural(count: minutes / 60, one: "Delete the last hour?", other: "Delete the last %lld hours?")
    }

    /// Said only when the stretch cost something: deleting a screenshot does not refund the call
    /// that summarized it, and Usage still counts it. Not "today's": a range of days from
    /// Settings → Privacy asks with the same sentence, and its money was spent on those days.
    public static var ledgerSentence: String {
        L10n.string("What summarizing them cost stays in Usage.")
    }

    /// What the HUD and the menu say when the stretch held nothing, so a Delete from the menu
    /// never ends with nothing on screen.
    public static var nothingToDelete: String { L10n.string("Nothing to delete") }

    /// What the HUD and the menu say afterwards: "Deleted 42 screenshots".
    public static func done(frames: Int) -> String {
        L10n.plural(count: frames, one: "Deleted %lld screenshot", other: "Deleted %lld screenshots")
    }
}
