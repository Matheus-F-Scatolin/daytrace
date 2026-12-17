import AppKit
import SwiftUI
import WorklensCore

/// The menu-bar menu (#231): what a menu-bar app's menu is on macOS — a status line, the few
/// actions you take from the menu bar, and the way into the windows.
///
/// **Mechanism.** `MenuBarExtra` in `.menu` style, so AppKit draws a real `NSMenu`: keyboard
/// navigable, VoiceOver-native, and dismissed by the same click every other menu is. #159's
/// popover was a window, which needed an AppKit hack to dismiss itself at all; a menu closes on
/// its own and that hack left with it.
///
/// **Scene actions.** `openSettings` and `openWindow` are *view* environment actions, and the
/// view that hands `AppModel` its copies is the menu-bar item's own label (`MenuBarLabel` in
/// `WorklensApp`), which SwiftUI evaluates at launch. This body is evaluated only when the menu
/// is opened, so it deliberately does not install them: the welcome window opens from
/// `AppModel.start()`, long before anyone opens a menu.
///
/// **No dashboard.** Twelve top-level rows at the most, one line of status, one tally, and at
/// most one row asking to be fixed, with a count of the rest (A4). Everything the popover drew and this does not — the card,
/// the files rows, the banners — lives in the reader or in Settings; the pull request that
/// landed this lists where each one went.
///
/// Every string and every enabled flag is already computed in `MenuModel` or `TodaySnapshot`.
/// This file draws them and calls into `AppModel`; it does no arithmetic and formats no dates.
struct MenuContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let menu = model.menu
        // Today's numbers, asked for when the menu opens and not on the 30 s loop.
        let _ = model.menuWillOpen()

        Group {
            statusRow(menu)
            tallyRow(menu)
            attentionRow(menu)
        }
        // The separator hangs off the rows, not the other way round: `captureRows` draws nothing
        // while Screen Recording is missing, and a Divider on its own is two separators in a row.
        if !menu.isDegraded, menu.permissionFixLine == nil {
            Divider()
            captureRows(menu)
        }
        Divider()
        Button(String(localized: "Open Daytrace", comment: "Menu row")) { model.openReader() }
            .keyboardShortcut("o")
        Divider()
        deleteMenu()
        Divider()
        Group {
            Button(String(localized: "Settings…", comment: "Menu row")) { model.openSettings() }
                .keyboardShortcut(",")
            helpMenu()
            Button(String(localized: "Quit Daytrace", comment: "Menu row")) { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }

    // MARK: The three lines at the top

    /// What Daytrace is doing, in the words `MenuModel.statusRow` chose. A plain `Text` is a
    /// disabled row, which is what a status line should be — except before setup is finished,
    /// where the line is the offer to finish it and opens the welcome window (#131).
    @ViewBuilder
    private func statusRow(_ menu: MenuModel) -> some View {
        if let setup = menu.setupRow {
            Button(setup.text) { model.openSetup() }
        } else if let firstRun = menu.firstRunRow {
            Button(firstRun.text) { model.openSetup() }
        } else {
            Text(menu.statusLine)
        }
    }

    /// One tally line, or none: today's numbers, left out entirely before anything has been
    /// tracked. A degraded menu has none — the sentence that says what went wrong is the
    /// attention row below, so that the remedies hang off the words that named the fault.
    @ViewBuilder
    private func tallyRow(_ menu: MenuModel) -> some View {
        if let tally = model.menuTallyLine {
            Text(tally)
        }
    }

    /// What needs you (A4): the calm lines another way is covering, then the worst thing that
    /// needs you with its fix, then `2 more need you…`, which opens Settings → General with every
    /// one of them listed. The first row is always the reason for the "!" on the icon when there
    /// is one, because `MenuModel.needs` puts what stops work first.
    ///
    /// A configuration or a storage fault is a submenu rather than a row, because neither has a
    /// single answer: the three remedies are the three `ConfigBanner` offers in Settings, and
    /// choosing one of them here would be choosing for the user at the moment they are least
    /// able to say which they want. The submenu's title is the sentence that says what went
    /// wrong — `MenuModel` puts it in the counts slot — so the fault is still one line of text
    /// and the remedies hang off it.
    @ViewBuilder
    private func attentionRow(_ menu: MenuModel) -> some View {
        switch menu.degraded {
        case .configuration:
            Menu(menu.countsLine) {
                Button(String(localized: "Reload configuration", comment: "Menu row")) {
                    model.reloadConfig()
                }
                Button(String(localized: "Use defaults and start", comment: "Menu row")) {
                    model.startOnDefaults()
                }
                Button(String(localized: "Open .env…", comment: "Menu row")) { model.openEnvFile() }
            }
        case .storage:
            Menu(menu.countsLine) {
                Button(String(localized: "Choose a data folder in Settings…", comment: "Menu row")) {
                    model.openSettings(.usage)
                }
                Button(String(localized: "Open .env…", comment: "Menu row")) { model.openEnvFile() }
                Button(String(localized: "Try again", comment: "Menu row")) { model.reloadConfig() }
            }
        case .none:
            // A4: a limit another way covers is a calm line, with nothing to click.
            ForEach(Array(menu.calm.enumerated()), id: \.offset) { _, line in
                MenuLineButton(line: line) {}
                    .disabled(true)
            }
            if let first = menu.needs.first {
                Divider()
                needRow(first, menu)
                if let more = menu.moreLine {
                    Button(more) { model.openSettings(.allNeeds) }
                }
            }
        }
    }

    /// One need, and the click that fixes it.
    @ViewBuilder
    private func needRow(_ need: MenuNeed, _ menu: MenuModel) -> some View {
        switch need.source {
        case .screenRecording:
            // #117: the one grant that stops capture, and the click that asks for it.
            MenuLineButton(line: need.line) { model.requestScreenRecording() }
        case let .notice(problem):
            // A5: a problem is a submenu — its fix, Learn more… where there is a page for it,
            // and Dismiss — so it can be put away from the menu itself, not only from Settings.
            Menu {
                noticeActions(problem)
            } label: {
                menuLineLabel(need.line)
            }
        case .integrations:
            // #141: a source whose token was refused or whose grant was revoked.
            MenuLineButton(line: need.line) { model.openSettings(SettingsTarget(.sources)) }
        case .summaries:
            // #299: a 503 or a schema stall puts "!" on the icon; this is the reason.
            MenuLineButton(line: need.line) {
                if let action = menu.describeFixAction {
                    model.perform(action)
                } else {
                    model.openSettings(SettingsTarget(.status))
                }
            }
        }
    }

    /// A5: what a problem's submenu offers, in order: the fix, Learn more…, Dismiss. A problem
    /// with no fix of its own offers the log, never a "Review" that opens the page it came from.
    @ViewBuilder
    private func noticeActions(_ problem: Notice) -> some View {
        switch problem.action {
        case .tryAgain?:
            if model.canRetry(problem.id) {
                Button(NoticeAction.tryAgain.label) { model.retryNotice(problem.id) }
            }
        case let action?:
            Button(action.label) { model.perform(action) }
        case nil:
            Button(NoticeAction.openLogFile.label) { model.perform(.openLogFile) }
        }
        if let help = problem.issue?.helpLink {
            Button(String(localized: "Learn more\u{2026}", comment: "Button")) {
                model.openTroubleshooting(help)
            }
        }
        Button(String(localized: "Dismiss", comment: "Button")) { model.dismissNotice(problem.id) }
    }

    // MARK: Capture

    /// Pause (or Resume, or Start capturing) and Capture now — #136's semantics, unchanged.
    ///
    /// Left out entirely while Screen Recording is missing — the caller's condition now, so that
    /// the separator in front of these rows goes with them: there is nothing to pause and nothing
    /// to capture, and the row above already offers the one thing that changes that.
    @ViewBuilder
    private func captureRows(_ menu: MenuModel) -> some View {
        Group {
            if menu.canPause {
                Menu(String(localized: "Pause", comment: "Menu")) {
                    ForEach(PauseChoice.allCases, id: \.self) { choice in
                        Button(choice.label) { model.pause(choice) }
                            // While capturing, ⌘P is "pause until I resume" — the mirror of the
                            // ⌘P that resumes, so neither state has to hunt for it.
                            .keyboardShortcut(choice == .untilResumed ? KeyboardShortcut("p") : nil)
                    }
                }
            } else if menu.canResume {
                Button(String(localized: "Resume", comment: "Menu row")) { model.startOrResume() }
                    .keyboardShortcut("p")
            } else {
                Button(String(localized: "Start capturing", comment: "Menu row")) {
                    model.startOrResume()
                }
                .keyboardShortcut("p")
            }
            Button(String(localized: "Capture now", comment: "Menu row")) { model.captureNow() }
                .keyboardShortcut("n")
                .disabled(!menu.canCaptureNow)
        }
    }

    // MARK: Delete

    /// Away from the capture rows, as in the old menu: these are what you reach for after
    /// something private happened on screen, and they must not be one slip away from "Pause".
    /// "Delete" and not "erase" — one verb per action (`docs/copy.md`).
    private func deleteMenu() -> some View {
        Menu(String(localized: "Delete", comment: "Menu")) {
            Button(String(localized: "Last 10 minutes…", comment: "Menu row")) {
                model.eraseRecent(minutes: 10)
            }
            Button(String(localized: "Last hour…", comment: "Menu row")) {
                model.eraseRecent(minutes: 60)
            }
        }
    }

    // MARK: Help

    /// Everything a person reaches for when Daytrace is the problem (#153). Troubleshooting is
    /// load-bearing: `AppModel.openTroubleshooting(_:)` — the route that lands on one symptom —
    /// is reachable from here and nowhere else in the app.
    private func helpMenu() -> some View {
        Menu(String(localized: "Help", comment: "Menu")) {
            Button(String(localized: "Getting started…", comment: "Menu row")) {
                model.openHelp(.firstDay)
            }
            Button(String(localized: "Privacy…", comment: "Menu row")) { model.openPrivacyDoc() }
            Button(String(localized: "Troubleshooting…", comment: "Menu row")) {
                model.openTroubleshooting()
            }
            Button(String(localized: "Open log folder", comment: "Menu row")) {
                model.openLogFolder()
            }
        }
    }
}

/// One menu item in two lines (A2, A3): the title, and the subtitle in grey under it.
///
/// A `Button` whose label is two `Text`s becomes an `NSMenuItem` with a `subtitle` on macOS 14.4
/// and later. Before 14.4 there is no subtitle to map to, so the item is the title alone, which
/// is why every title is written to stand on its own.
struct MenuLineButton: View {
    let line: MenuLine
    let action: () -> Void

    var body: some View {
        Button(action: action) { menuLineLabel(line) }
    }
}

/// The two lines of a `MenuLine` as a menu item's label, a `Button`'s or a submenu's (A5). A
/// view-builder function rather than a `View` type, so the menu sees the two `Text`s themselves,
/// exactly as if they were written inline.
@ViewBuilder
func menuLineLabel(_ line: MenuLine) -> some View {
    if #available(macOS 14.4, *), let subtitle = line.subtitle {
        Text(line.title)
        Text(subtitle)
    } else {
        Text(line.title)
    }
}
