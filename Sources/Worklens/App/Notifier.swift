import AppKit
import Foundation
import UserNotifications
import WorklensCore

/// The notifications Daytrace sends — "Screen Recording permission is gone" first among them —
/// plus the authorization dance around them.
///
/// Every call is a no-op outside an app bundle: `UNUserNotificationCenter.current()` traps when
/// the process has no bundle identifier, which is exactly what `swift run Worklens` is.
enum Notifier {
    /// #350: "Your day has started.", posted once ever, on your first real summary. A request
    /// identifier rather than a category: it has no buttons, and a second post would replace it.
    static let sampleWeekHandoff = "dev.worklens.sample-week-handoff"

    /// `userInfo` keys, so the click handler and the post site agree on one spelling.
    enum Key {
        static let path = "path"
    }

    static var isAvailable: Bool { Bundle.main.bundleIdentifier != nil }

    /// Registers the categories at launch, before anything can post one: macOS reads the
    /// category off the content when the notification is delivered, and a category it has never
    /// been told about is a banner with no buttons — and, before #149, a banner whose click did
    /// nothing at all.
    ///
    /// A9: one category per `NotificationRoute`, every one of them, so no banner is ever posted
    /// into a category macOS does not know. `raiseTo` is the amount the budget banner's button
    /// names; the budget banner registers again with it just before it posts, because a button's
    /// title belongs to its category and the amount is only known then.
    static func registerCategories(raiseTo: Double? = nil) {
        guard isAvailable else { return }
        let categories = NotificationRoute.allCases.map { route -> UNNotificationCategory in
            let actions = route.action.map { action in
                [UNNotificationAction(
                    identifier: action.identifier,
                    title: action.title(raiseTo: raiseTo, locale: .autoupdatingCurrent),
                    options: action.opensAWindow ? [.foreground] : [])]
            } ?? []
            return UNNotificationCategory(identifier: route.category, actions: actions, intentIdentifiers: [])
        }
        UNUserNotificationCenter.current().setNotificationCategories(Set(categories))
    }

    static func requestAuthorization() async {
        guard isAvailable else { return }
        do {
            _ = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])
        } catch {
            Log.ui.warn("notification authorization failed: \(error.localizedDescription)")
        }
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        guard isAvailable else { return .notDetermined }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Whether a banner posted under this status actually reaches the screen.
    ///
    /// `.notDetermined` is not "probably fine": macOS asks once, the app only asks from the
    /// welcome's Notifications row and from Settings → Permissions, and an install that skipped
    /// both sits in `.notDetermined` for good. `add` then answers with an error and nothing is
    /// drawn — which is the same outcome as `.denied`, so `postBanner` has to mirror it onto the
    /// menu the same way. `.provisional` is the one non-`.authorized` status that does deliver.
    static func delivers(_ status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .provisional: return true
        default: return false
        }
    }

    /// Opens System Settings → Notifications (#117). The row in Settings → Permissions can say
    /// "Not asked yet" for the rest of a launch — macOS asks once, at startup — and without this
    /// there was nothing on the pane that could change the answer.
    static func openSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        else { return }
        // NSWorkspace is AppKit: hop to the main thread rather than whatever thread called us.
        DispatchQueue.main.async { NSWorkspace.shared.open(url) }
    }

    /// Posts a banner. `identifier` deduplicates: posting the same id twice replaces the first,
    /// which is what keeps "permission lost" from stacking up once per retry.
    ///
    /// A9: `route` is required, so a banner whose click goes nowhere cannot be written.
    static func post(
        title: String,
        body: String,
        identifier: String,
        route: NotificationRoute,
        userInfo: [String: String] = [:]
    ) {
        guard isAvailable else {
            Log.ui.info("notification (no bundle, not shown): \(title)")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = route.category
        if !userInfo.isEmpty { content.userInfo = userInfo }
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { Log.ui.warn("could not post a notification: \(error.localizedDescription)") }
        }
    }
}
