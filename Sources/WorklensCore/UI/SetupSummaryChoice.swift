import Foundation

/// The welcome window's "How Daytrace summarizes" page as three tiles (G3), decided here so the
/// ring, the pills and the footer's one button are tested without a window.
///
/// Before G3 the page stacked three full cards and a disclosure of costs and terms, and the one
/// card that was ready was not singled out. Now each way of summarizing is a compact tile with
/// one status pill; the one already signed in on this Mac is ringed and open, and the footer's
/// primary button names it: **Use my Claude plan** connects it and moves on, in one press.
/// Connecting is still that explicit press, never automatic, because it starts sending
/// screenshots to that company.
public enum SetupSummaryChoice {
    /// The tile to ring and open when the page appears: the first one that is already connected,
    /// else the first ready to connect (signed in with a plan, or a Gemini key saved but not
    /// used), else none. "First" is the page's own order: Claude, ChatGPT, Gemini.
    public static func preselect(_ connections: [SummaryConnection]) -> SummaryProvider? {
        if let connected = connections.first(where: \.isConnected) { return connected.provider }
        return connections.first(where: isReady)?.provider
    }

    static func isReady(_ connection: SummaryConnection) -> Bool {
        if case .ready = connection.state { return true }
        return false
    }

    /// Whether the footer's button can use this tile right now: connected already, or one
    /// press away from it.
    public static func isUsable(_ connection: SummaryConnection) -> Bool {
        connection.isConnected || isReady(connection)
    }

    /// The tile's one line under its name: what it costs and through what.
    public static func priceLine(_ provider: SummaryProvider) -> String {
        switch provider {
        case .claude: L10n.string("Uses your Claude plan")
        case .codex: L10n.string("Uses your ChatGPT plan")
        case .gemini: L10n.string("About $3 a month")
        }
    }

    /// The tile's status pill: its words, and whether it is working, off, or needs you.
    ///
    /// `refused`: Google turned down the Gemini key just pasted. The key stays saved (so its
    /// connection alone would still read as connected), but the tile says it does not work.
    public static func pill(_ connection: SummaryConnection, refused: Bool = false) -> (text: String, tone: StatusTone) {
        if refused, connection.provider.tool == nil, connection.state != .needsKey {
            return (L10n.string("Key refused"), .need)
        }
        switch connection.state {
        case .checking:
            return (L10n.string("Checking\u{2026}"), .off)
        case .notInstalled:
            return (L10n.string("Not installed"), .off)
        case .signedOut:
            return (L10n.string("Not signed in"), connection.listed ? .need : .off)
        case .notSubscription:
            return (L10n.string("Signed in with an API key"), .need)
        case .needsKey:
            return (L10n.string("No key"), .off)
        case let .ready(plan):
            guard connection.provider.tool != nil else { return (L10n.string("Key saved"), .off) }
            if let label = SummaryConnection.planLabel(plan) {
                return (L10n.format("Signed in \u{00B7} %@ plan", label), .ok)
            }
            return (L10n.string("Signed in"), .ok)
        case let .connected(plan):
            if let label = SummaryConnection.planLabel(plan) {
                return (L10n.format("Connected \u{00B7} %@ plan", label), .ok)
            }
            return (StatusWord.connected.text, .ok)
        }
    }

    /// The footer's primary button on this page.
    public struct Primary: Equatable, Sendable {
        /// The words on the button.
        public let label: String
        public let enabled: Bool
        /// The provider the press connects before moving on, or nil when it only moves on.
        public let connects: SummaryProvider?

        public init(label: String, enabled: Bool, connects: SummaryProvider?) {
            self.label = label
            self.enabled = enabled
            self.connects = connects
        }
    }

    /// `Use my Claude plan` for the picked tile, enabled once it can be used. A plain
    /// **Continue** when nothing is picked, or when the picked tile cannot be used but another
    /// way is already connected, so a look at another tile never traps you on the page.
    ///
    /// `geminiRefused`: a Gemini key Google turned down is not a way to summarize, even though
    /// it is saved, so it neither enables **Use Gemini** nor counts as connected.
    public static func primary(
        selected: SummaryConnection?, anyConnected: Bool, geminiRefused: Bool = false
    ) -> Primary {
        guard let selected else {
            return Primary(label: SetupCopy.continueLabel, enabled: anyConnected, connects: nil)
        }
        if isUsable(selected), !(geminiRefused && selected.provider.tool == nil) {
            return Primary(
                label: useLabel(selected.provider), enabled: true,
                connects: selected.isConnected ? nil : selected.provider
            )
        }
        if anyConnected {
            return Primary(label: SetupCopy.continueLabel, enabled: true, connects: nil)
        }
        return Primary(label: useLabel(selected.provider), enabled: false, connects: nil)
    }

    /// Whether any tile already summarizes, leaving out a Gemini key Google refused.
    public static func anyConnected(_ connections: [SummaryConnection], geminiRefused: Bool) -> Bool {
        connections.contains { $0.isConnected && !(geminiRefused && $0.provider.tool == nil) }
    }

    /// `Use my Claude plan`, `Use my ChatGPT plan`, `Use Gemini`.
    public static func useLabel(_ provider: SummaryProvider) -> String {
        switch provider {
        case .claude: L10n.string("Use my Claude plan")
        case .codex: L10n.string("Use my ChatGPT plan")
        case .gemini: L10n.string("Use Gemini")
        }
    }

    /// The button's words while the press connects, until the page moves on.
    public static var connecting: String { L10n.string("Connecting\u{2026}") }

    /// The page's line under its heading: the plan found signed in, or what to do.
    public static func summary(_ connections: [SummaryConnection]) -> String {
        let signedIn = connections.first { $0.provider.tool != nil && isUsable($0) }
        switch signedIn?.provider {
        case .claude?: return L10n.string("Your Claude plan is signed in on this Mac.")
        case .codex?: return L10n.string("Your ChatGPT plan is signed in on this Mac.")
        default: return L10n.string("Pick one. You can add others later in Settings.")
        }
    }

    /// Under a copied sign-in command, while Daytrace waits for you to come back from Terminal.
    public static var waitingInTerminal: String { L10n.string("Waiting for you in Terminal\u{2026}") }

    /// The Gemini tile's field, open from the start on this page.
    public static var pasteGeminiKey: String { L10n.string("Paste your Gemini key") }

    /// What each tile's info button is read as.
    public static func aboutLabel(_ provider: SummaryProvider) -> String {
        L10n.format("About %@", SummaryConnection.name(provider))
    }
}
