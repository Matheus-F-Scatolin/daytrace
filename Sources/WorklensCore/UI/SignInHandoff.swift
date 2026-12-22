import Foundation

/// Signing in to a plan in Terminal, as the connect panel and the welcome window both show it
/// (UX 40): what the shared command control says, and when coming back signed in connects the
/// plan without another press.
///
/// Daytrace only copies the sign-in command and opens Terminal. It never runs it.
public enum SignInHandoff {
    /// Under or beside the command: what to do with it once you are in Terminal.
    public static var pasteHint: String { L10n.string("Paste with ⌘V and press Return") }
    /// The same place for a moment after the command alone was copied.
    public static var copiedHint: String { L10n.string("Copied. Paste it in Terminal") }
    /// The one button: copies the command, then opens Terminal.
    public static var copyAndOpenLabel: String { L10n.string("Copy and open Terminal") }
    /// Connect pressed before the sign-in was finished.
    public static var tooEarlyLine: String {
        L10n.string("Not signed in yet. Finish in Terminal, then come back.")
    }

    /// How long the green "Signed in with your Claude Max plan" is read before it connects.
    public static let hold = 0.6

    /// Whether a plan just found signed in connects by itself. Only the card whose command you
    /// copied while this panel or page was up: signing in to `claude` for any other reason never
    /// changes who gets your screenshots.
    public static func connectsByItself(
        copied: Bool, from old: SummaryConnection.State, to new: SummaryConnection.State
    ) -> Bool {
        guard copied, waitsForSignIn(old), case .ready = new else { return false }
        return true
    }

    /// The states a sign-in in Terminal fixes.
    public static func waitsForSignIn(_ state: SummaryConnection.State) -> Bool {
        switch state {
        case .signedOut, .notSubscription: true
        default: false
        }
    }

    /// What a Connect that came back without connecting says: the sign-in is not finished, or
    /// only that the press was heard and did not go through.
    public static func refusal(_ state: SummaryConnection.State) -> String {
        if case .signedOut = state { return tooEarlyLine }
        return SummaryConnection.refusedLine
    }
}
