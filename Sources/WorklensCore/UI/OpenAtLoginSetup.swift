import Foundation

/// The welcome window's "Open Daytrace when you log in" switch (H4), as logic and words.
///
/// The switch is on by default and does nothing until **Done**: then Daytrace registers itself
/// with `SMAppService.mainApp` (the app target's `LaunchAtLogin`), or unregisters when the switch
/// was turned off. A self-signed or ad-hoc Daytrace is never notarised, so macOS lists a new login
/// item under System Settings → General → Login Items switched *off*: `.requiresApproval` is the
/// usual answer here, not the exception, and the window says so in one short sheet with a button
/// to that pane. Turning it on there is the person's own step.
public enum OpenAtLoginSetup {
    /// `SMAppService`'s status, reduced to what the window decides on. The app target maps its
    /// `LaunchAtLogin.State` onto this.
    public enum Status: Equatable, Sendable {
        case enabled
        case requiresApproval
        case off
        /// `swift run`, or a registration that failed: there is nothing for the switch to do.
        case unavailable
    }

    public enum Change: Equatable, Sendable {
        case register
        case unregister
        case none
    }

    /// The switch only shows where it can do something: a bundled app.
    public static func showsSwitch(_ status: Status) -> Bool {
        status != .unavailable
    }

    /// Where the switch starts. A first run starts it on. A welcome window opened again after
    /// setup (Settings → General's "Show welcome again") starts from what macOS has now, so
    /// **Done** never turns back on a login item the person switched off in Settings.
    public static func startsOn(onboardedBefore: Bool, current: Status) -> Bool {
        guard onboardedBefore else { return true }
        return current == .enabled || current == .requiresApproval
    }

    /// What **Done** does with the login item. A login item that already waits for approval is
    /// registered, so registering again would only post macOS's "Background Items Added" again.
    public static func change(wantsOn: Bool, current: Status) -> Change {
        switch (wantsOn, current) {
        case (_, .unavailable): return .none
        case (true, .off): return .register
        case (true, _): return .none
        case (false, .enabled), (false, .requiresApproval): return .unregister
        case (false, .off): return .none
        }
    }

    /// Whether **Done** stops for the Login Items sheet before the window closes: only when the
    /// person asked for it and macOS is holding it switched off.
    public static func asksForApproval(wantsOn: Bool, after: Status) -> Bool {
        wantsOn && after == .requiresApproval
    }

    // MARK: Words

    public static let switchTitle = L10n.string("Open Daytrace when you log in")
    public static let switchBody = L10n.string("So your day is recorded from the moment you sign in.")
    public static let approvalTitle = L10n.string("One switch in Login Items")
    public static let approvalBody = L10n.string(
        "macOS lists Daytrace under Login Items, switched off, because it does not come from the App Store. Switch it on there and Daytrace opens each time you log in."
    )
    public static let approvalLater = L10n.string("Not now")
    public static let approvalOpen = L10n.string("Open Login Items\u{2026}")
}
