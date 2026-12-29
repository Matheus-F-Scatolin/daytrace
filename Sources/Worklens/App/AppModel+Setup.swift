import Foundation
import WorklensCore

/// What the welcome window asks `AppModel`, and nothing else (#232).
///
/// Split out of `AppModel.swift` for the same reason `AppModel+Reader.swift` was: that file is
/// 195 k. Everything the five pages need beyond the members they already had is here.
@MainActor
extension AppModel {
    /// Whether the window's primary button may move off this page.
    ///
    /// Two pages hold Continue back until the thing they asked for has happened: Screen
    /// Recording, and the Gemini key without which Daytrace captures screenshots it can never
    /// describe. Neither is a wall — both offer a plain button that says in its own words what
    /// leaving without it means, because a page nobody can leave is a page people force-quit.
    /// The calendar page holds it too, beside its **Not now**: `calendarConnected` is the window's,
    /// which owns the `IntegrationsModel`.
    func setupCanContinue(from page: SetupPage, calendarConnected: Bool) -> Bool {
        switch page {
        case .screenRecording: return screenRecording == .granted
        case .keys: return setupProgress.summaries
        case .calendar: return calendarConnected
        case .privacy, .ready: return true
        }
    }

    /// The plain button beside Continue, or nil where the page has nothing to skip past.
    func setupSkipLabel(for page: SetupPage, calendarConnected: Bool) -> String? {
        switch page {
        case .screenRecording:
            return screenRecording == .granted ? nil : SetupCopy.screenRecordingSkip
        case .keys:
            return setupProgress.summaries ? nil : SetupCopy.keysLater
        case .calendar:
            return calendarConnected ? nil : SetupCopy.calendarLater
        case .privacy, .ready:
            // The last page's plain button is Skip tour, which the footer draws itself: it
            // finishes the window rather than moving to a next page (G1).
            return nil
        }
    }

    // MARK: - Surviving the relaunch (#246)

    /// `app_state` key holding the page the welcome window is on, by name.
    ///
    /// Written whenever the page changes and deleted when the window is finished or asked for
    /// from Settings, so its presence means exactly "a sequence was left unfinished on this
    /// page". A name, never a number: a page added or removed later degrades to page one rather
    /// than resuming on the wrong one. Nothing about the person is in it.
    static let setupPageKey = "setup_page"

    /// Moves the window to `page` and remembers it, which is what makes the relaunch macOS
    /// forces for Screen Recording survivable.
    ///
    /// The only mover: `SetupWindowView`'s Back, Continue and skip buttons all come here, and
    /// the launch gate's `resume` sets the page directly because there is nothing new to write.
    func setupMove(to page: SetupPage) {
        setupPage = page
        // The confirming line belongs to the page that was come back to, and this is a move off
        // it — one sentence about the relaunch, once.
        setupResumedPage = nil
        guard let db else { return }
        try? AppStateStore(db).set(AppModel.setupPageKey, page.rawValue)
    }

    /// The first page's Light, Dark, System control (G1): applied at once, the same way
    /// Settings → General applies it, and the page stays where it is. A new install is already
    /// showing Light (`AppearanceChoice.firstRunDefault`), so the control starts there.
    func chooseSetupAppearance(_ choice: AppearanceChoice) {
        setAppearance(choice)
        // `setAppearance` writes nothing when the value is already showing; a choice made here
        // is a choice, so it is stored either way.
        if let db { try? AppStateStore(db).set(AppModel.appearanceKey, choice.rawValue) }
    }

    /// Forgets the page. `openSetup()` calls it — "show me the welcome again" means from the
    /// beginning — and so does finishing the window, which leaves nothing to come back to.
    func clearSetupPage() {
        setupResumedPage = nil
        guard let db else { return }
        try? AppStateStore(db).delete(AppModel.setupPageKey)
    }

    /// The one sentence above a resumed page's heading, or nil on a page nobody came back to.
    ///
    /// `SetupGate.resumeLine` owns the words; this is only the question of whether they still
    /// apply, which they do until the user moves off the page they were returned to.
    var setupResumeNote: String? {
        // Only Screen Recording is ever come back to on purpose: the relaunch macOS forces
        // returns there. Any other stored page is a window that was quit, and a line about the
        // grant would be about nothing on that page.
        guard let resumed = setupResumedPage, resumed == setupPage, resumed == .screenRecording
        else { return nil }
        return SetupGate.resumeLine(screenRecording: screenRecording == .granted)
    }

    // MARK: - Asking for Notifications when they pay off (#246)

    /// `app_state` key stamped the one time Daytrace raises the notifications dialog itself.
    ///
    /// macOS answers a second request without drawing anything, so asking twice is a banner
    /// silently lost — and somebody who dismissed the dialog without answering has answered
    /// enough. Settings → Permissions keeps its own button for a deliberate second go.
    static let notificationsAskedKey = "notifications_asked_at"

    /// Whether the dialog has already been raised from the banner path on this Mac.
    var notificationsAskedBefore: Bool {
        guard let db else { return false }
        return ((try? AppStateStore(db).get(AppModel.notificationsAskedKey)) ?? nil) != nil
    }

    /// What macOS has been told, as `NotificationConsent` needs it. `Notifier.delivers` stays
    /// the one place that decides which statuses reach a screen.
    var notificationSystemState: NotificationConsent.SystemState {
        if notifications == .notDetermined { return .notAsked }
        return Notifier.delivers(notifications) ? .allowed : .denied
    }

    /// Ask, post, or stay quiet — the whole rule is `NotificationConsent.decide`, and this is
    /// the app's side of it: the two states that are not a value (no app bundle, the welcome
    /// window on screen) and the stamp that makes "never twice" true across launches.
    func notificationConsent(for moment: NotificationMoment) -> NotificationConsent.Answer {
        // `swift run Worklens` has no bundle, so `UNUserNotificationCenter` traps and nothing
        // could be drawn anyway.
        guard Notifier.isAvailable else { return .quiet }
        return NotificationConsent.decide(
            moment: moment,
            system: notificationSystemState,
            alreadyAsked: notificationsAskedBefore,
            welcomeOnScreen: setupPending || setupWindowVisible,
            firstSummaryChoice: moment == .firstSummary ? firstSummaryChoice : nil
        )
    }

    /// Stamps that the dialog has been raised. Written before the dialog rather than after it,
    /// because a user who closes it without answering leaves the status `.notDetermined`.
    func recordNotificationAsk() {
        guard let db else { return }
        try? AppStateStore(db).setDate(AppModel.notificationsAskedKey, Date())
    }
}
