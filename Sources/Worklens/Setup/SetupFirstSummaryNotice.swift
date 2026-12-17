import AppKit
import SwiftUI
import WorklensCore

/// The Ready page's "Tell me when my first summary arrives" card (G8).
///
/// Off by default. Turning it on is the person asking for the macOS Notifications dialog, so it
/// is raised right then, the one dialog the welcome window ever raises (#131, #246). Allowed:
/// the line says one notification is coming. Denied, now or before: the switch goes back off,
/// and a line plus a button lead to System Settings → Notifications. Already allowed: it is
/// simply on. The banner itself is `postSampleWeekBanner`, decided by `NotificationConsent` as
/// the `.firstSummary` moment; the decisions and words are `FirstSummaryNotice`'s, in WorklensCore.
struct SetupFirstSummaryNoticeCard: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The stored choice, read when the card appears and written on every flip.
    @State private var choice: FirstSummaryNotice.Choice?
    /// While the macOS dialog is up: the switch holds on and waits for the answer.
    @State private var asking = false

    private var row: FirstSummaryNotice.Row {
        FirstSummaryNotice.row(choice: choice, system: model.notificationSystemState)
    }

    var body: some View {
        Group {
            if FirstSummaryNotice.showsRow(
                notificationsAvailable: Notifier.isAvailable, handedOff: model.sampleWeekHandedOff)
            {
                card
            }
        }
        .task {
            // The stored choice lands without the row's animation, so a switch you turned off
            // does not slide from on to off as the page opens.
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { choice = model.firstSummaryChoice }
            await model.refreshNotificationStatus()
        }
        // Back from System Settings with notifications turned on: the row follows.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refreshNotificationStatus() }
        }
    }

    private var card: some View {
        HStack(alignment: .center, spacing: Theme.Space.section) {
            VStack(alignment: .leading, spacing: Theme.Space.row) {
                Text(FirstSummaryNotice.title)
                    .font(Theme.Text.statusTitle)
                Text(FirstSummaryNotice.line(for: row, system: model.notificationSystemState))
                    .font(Theme.Text.rowBody)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                if row == .blocked {
                    Button(String(localized: "Open System Settings", comment: "Button")) {
                        Notifier.openSettings()
                    }
                    .buttonStyle(.settingsLink)
                    .transition(Theme.Motion.transition(.opacity, reduceMotion: reduceMotion))
                }
            }
            Spacer(minLength: 0)
            SettingsSwitch(
                label: FirstSummaryNotice.title,
                isOn: Binding(get: { asking || row == .on }, set: { flip(on: $0) })
            )
            .disabled(asking)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: row)
    }

    private func flip(on: Bool) {
        let next: FirstSummaryNotice.Choice = on ? .on : .off
        choice = next
        model.setFirstSummaryChoice(next)
        guard on, FirstSummaryNotice.turnOn(system: model.notificationSystemState) == .ask else { return }
        asking = true
        Task {
            await model.askForFirstSummaryNotice()
            asking = false
        }
    }
}

extension AppModel {
    /// The Ready page's switch as stored, or nil when it was never touched.
    var firstSummaryChoice: FirstSummaryNotice.Choice? {
        guard let db, let raw = (try? AppStateStore(db).get(FirstSummaryNotice.key)) ?? nil else { return nil }
        return FirstSummaryNotice.Choice(rawValue: raw)
    }

    func setFirstSummaryChoice(_ choice: FirstSummaryNotice.Choice) {
        guard let db else { return }
        try? AppStateStore(db).set(FirstSummaryNotice.key, choice.rawValue)
    }

    /// The person turned the switch on and macOS has never been asked: ask now, because they
    /// pressed something to be asked. Stamped first, like the banner path's own ask, so nothing
    /// raises the dialog a second time.
    func askForFirstSummaryNotice() async {
        recordNotificationAsk()
        Log.ui.info("asking macOS for notifications: you turned on the first-summary notification")
        firstSummaryAskInFlight = true
        await Notifier.requestAuthorization()
        await refreshNotificationStatus()
        firstSummaryAskInFlight = false
        // A first summary that landed while the dialog was up is decided now, on the answer.
        releaseHeldFirstSummaryBanner()
    }
}
