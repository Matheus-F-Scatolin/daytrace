import SwiftUI
import WorklensCore

/// Reading this Mac's calendars, in two steps: allow Daytrace, then add the Google account if it
/// is not on this Mac. The first step ends in the list of accounts found, which is how you see
/// whether the second is needed. Drawn by the welcome window's calendar page and the Settings sheet.
struct MacCalendarStepsView: View {
    @ObservedObject var integrations: IntegrationsModel
    /// Opens the Google Cloud way in.
    let useGoogleCloud: () -> Void

    @State private var asking = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var granted: Bool { integrations.macCalendar == .granted }
    /// Refused, or add-only: macOS will not ask again, so only System Settings changes it.
    private var denied: Bool { !granted && integrations.macCalendar != .notDetermined }

    private var steps: MacCalendarSteps {
        MacCalendarSteps.make(mac: integrations.macCalendar, accounts: integrations.macAccounts)
    }

    var body: some View {
        let steps = steps
        VStack(alignment: .leading, spacing: 0) {
            CalendarStepRow(
                number: 1, state: steps.allow,
                title: String(localized: "Let Daytrace read this Mac's calendars", comment: "Label"),
                railFilled: steps.allow == .done
            ) {
                if granted { accounts } else { allow }
            }
            CalendarStepRow(
                number: 2, state: steps.google,
                title: String(localized: "Add your Google account to this Mac", comment: "Label"),
                railFilled: nil
            ) {
                google(steps.google)
            }
            otherWay(steps)
        }
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: steps)
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: integrations.macAccounts)
        // A new account's calendars arrive some seconds after you add it, often after you are
        // back here, so look again while that step is open.
        .task(id: steps.google) {
            while steps.google == .current, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                await integrations.refreshMacAccounts()
            }
        }
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(ReaderTheme.Size.control)
            .foregroundStyle(ReaderTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Step 1

    @ViewBuilder
    private var allow: some View {
        if denied {
            SetupSheetLine(
                text: String(localized: "Calendar access is off for Daytrace. Turn it on in System Settings, then come back here.", comment: "Label"),
                level: .attention
            )
            Button(String(localized: "Open Calendar privacy settings", comment: "Button")) {
                MacCalendarAccess.openPrivacySettings()
            }
            .buttonStyle(.settingsPrimary)
        } else {
            line(String(localized: "macOS asks you once. Daytrace reads your events and never changes them.", comment: "Label"))
            Button {
                asking = true
                Task {
                    await integrations.allowMacCalendar()
                    asking = false
                }
            } label: {
                BusyButtonLabel(
                    title: String(localized: "Allow calendar access\u{2026}", comment: "Button"), busy: asking
                )
            }
            .buttonStyle(.settingsPrimary)
            .disabled(asking)
        }
    }

    /// What was found, one account a line.
    @ViewBuilder
    private var accounts: some View {
        if integrations.macAccounts.isEmpty {
            line(String(localized: "Allowed. There are no calendars of yours on this Mac yet.", comment: "Label"))
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(integrations.macAccounts) { account in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(account.title)
                            .foregroundStyle(ReaderTheme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(verbatim: "\u{b7}")
                        Text(account.countLine)
                            .fixedSize()
                    }
                    .font(ReaderTheme.Size.control)
                    .foregroundStyle(ReaderTheme.muted)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Step 2

    @ViewBuilder
    private func google(_ state: CalendarCloudSteps.Step) -> some View {
        switch state {
        case .todo:
            line(String(localized: "Only if your Google events don't already show in Apple's Calendar app.", comment: "Label"))
        case .current:
            line(String(localized: "If your Google account is not in that list, open Internet Accounts, choose Google, sign in and leave Calendars on. It shows up here by itself.", comment: "Label"))
            Button(String(localized: "Open Internet Accounts", comment: "Button")) {
                MacCalendarAccess.openInternetAccounts()
            }
            .buttonStyle(.settingsPrimary)
        case .done:
            line(String(localized: "Your Google calendar is here. Nothing else to do.", comment: "Label"))
        }
    }

    // MARK: The other way in

    /// Google Cloud, for an account that cannot be added to the Mac. While this Mac's calendars
    /// are allowed Daytrace reads only those (`CalendarSource.backend`), so past step one the way
    /// there starts by turning that off.
    @ViewBuilder
    private func otherWay(_ steps: MacCalendarSteps) -> some View {
        if steps.google != .done {
            Group {
                if granted {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(localized: "Work account blocked there? Turn off Calendar access first, then use Google Cloud.", comment: "Label"))
                            .fixedSize(horizontal: false, vertical: true)
                        Button(String(localized: "Open Calendar privacy settings", comment: "Button")) {
                            MacCalendarAccess.openPrivacySettings()
                        }
                        .buttonStyle(.settingsLink)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(String(localized: "Work account blocked from this Mac?", comment: "Label"))
                        Button(String(localized: "Connect through Google Cloud", comment: "Button"), action: useGoogleCloud)
                            .buttonStyle(.settingsLink)
                    }
                }
            }
            .font(ReaderTheme.Size.small)
            .foregroundStyle(ReaderTheme.muted)
            .padding(.top, 18)
        }
    }
}
