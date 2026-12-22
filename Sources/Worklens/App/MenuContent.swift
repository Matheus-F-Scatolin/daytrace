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

        // A6: six blocks, a separator between each: status, what needs you, capture, the window,
        // delete, the app. Each separator hangs off the block after it, so a block that draws
        // nothing takes its separator with it and two never stand in a row.
        confirmationRow()
        statusRow(menu)
        calmRows(menu)
        attentionRows(menu)
        // H5: an update waiting, running or failed, beside what needs you.
        UpdateMenuRow(flow: model.updateFlow)
        // `captureRows` draws nothing while Screen Recording is missing.
        if !menu.isDegraded, menu.permissionFixLine == nil {
            Divider()
            captureRows(menu)
        }
        Divider()
        Button(String(localized: "Open Daytrace", comment: "Menu row"), systemImage: "macwindow") {
            model.openReader()
        }
        .keyboardShortcut("o")
        Divider()
        deleteMenu()
        Divider()
        Group {
            Button(String(localized: "Settings…", comment: "Menu row"), systemImage: "gearshape") {
                model.openSettings()
            }
            .keyboardShortcut(",")
            helpMenu()
            Button(String(localized: "Quit Daytrace", comment: "Menu row"), systemImage: "power") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }

    // MARK: The status block

    /// What Daytrace is doing, in the words `MenuModel.statusRow` chose, with its glyph.
    ///
    /// A6: a real item at full contrast that opens Today, with today's tally as its grey
    /// subtitle — it used to be two plain `Text`s, which a menu draws as disabled grey rows
    /// (#231's choice, reversed by the owner's A6 decision). Before macOS 14.4 there is no
    /// subtitle, so the tally keeps a row of its own there. Before setup is finished the line is
    /// the offer to finish it and opens the welcome window (#131). While degraded it is the
    /// fault's header, which only says what is wrong: its remedies are the rows under it.
    @ViewBuilder
    private func statusRow(_ menu: MenuModel) -> some View {
        if let header = menu.degradedMenu {
            MenuLineButton(line: header, symbol: StatusGlyph.warning.symbol) {}
                .disabled(true)
        } else if let setup = menu.setupRow {
            Button(setup.text, systemImage: setup.glyph.symbol) { model.openSetup() }
        } else if let firstRun = menu.firstRunRow {
            Button(firstRun.text, systemImage: firstRun.glyph.symbol) { model.openSetup() }
        } else if #available(macOS 14.4, *) {
            Button {
                model.openToday()
            } label: {
                Label(menu.statusLine, systemImage: menu.statusRow.glyph.symbol)
                if let tally = model.menuTallyLine { Text(tally) }
            }
            // A8: a subtitle cannot carry the plan meter's image, so here the line speaks the
            // plan alone and the tooltip still says the percentage is your whole plan.
            .help(model.menuTally?.help ?? "")
        } else {
            Button(menu.statusLine, systemImage: menu.statusRow.glyph.symbol) { model.openToday() }
            tallyRow(menu)
        }
    }

    /// Before macOS 14.4 only (A6): one tally line, or none: today's numbers, left out entirely
    /// before anything has been tracked. A degraded menu has none — the sentence that says what
    /// went wrong is the attention row below, so that the remedies hang off the words that named
    /// the fault.
    ///
    /// A8: on a Claude plan the line ends in the plan's fill, with a small meter beside it and a
    /// tooltip saying the percentage is your whole plan, not only Daytrace.
    @ViewBuilder
    private func tallyRow(_ menu: MenuModel) -> some View {
        if let tally = model.menuTally {
            if let meter = tally.meter {
                Label {
                    Text(tally.line)
                } icon: {
                    Image(nsImage: PlanMeterGlyph.image(fraction: meter))
                }
                .help(tally.help ?? "")
            } else {
                Text(tally.line)
            }
        }
    }

    /// A1: what you just asked for, said back for a minute above the status — `Captured this
    /// screen · just now` with a check, or the info glyph for a capture that was skipped. Picked
    /// as the menu opens, so its age is the age now. A click opens Today, where a capture lands
    /// and a deleted stretch has gone.
    @ViewBuilder
    private func confirmationRow() -> some View {
        if let confirmation = model.menuConfirmation {
            MenuLineButton(line: confirmation.line, symbol: confirmation.glyph.symbol) { model.openToday() }
        }
    }

    /// A4: a limit another way covers is a calm line, with nothing to click.
    @ViewBuilder
    private func calmRows(_ menu: MenuModel) -> some View {
        ForEach(Array(menu.calm.enumerated()), id: \.offset) { _, line in
            MenuLineButton(line: line, symbol: StatusGlyph.info.symbol) {}
                .disabled(true)
        }
    }

    /// What needs you (A4): the worst thing with its fix, then `2 more need you…`, which opens
    /// Settings → General with every one of them listed. The first row is always the reason for
    /// the "!" on the icon when there is one, because `MenuModel.needs` puts what stops work
    /// first.
    ///
    /// A6: a configuration or a storage fault lists its remedies flat under the header, the one
    /// that gets you capturing again first. They are still all three of `ConfigBanner`'s offers,
    /// so nothing is chosen for you; they used to hang off a submenu titled with the loader's
    /// sentence, which hid them behind a hover on an error.
    @ViewBuilder
    private func attentionRows(_ menu: MenuModel) -> some View {
        switch menu.degraded {
        case .configuration:
            Divider()
            Group {
                Button(String(localized: "Use defaults and start", comment: "Menu row"), systemImage: "play") {
                    model.startOnDefaults()
                }
                Button(String(localized: "Reload configuration", comment: "Menu row"), systemImage: "arrow.clockwise") {
                    model.reloadConfig()
                }
                Button(String(localized: "Open .env…", comment: "Menu row"), systemImage: "doc.text") {
                    model.openEnvFile()
                }
            }
        case .storage:
            Divider()
            Group {
                Button(String(localized: "Choose another folder…", comment: "Menu row"), systemImage: "folder") {
                    model.openSettings(.usage)
                }
                Button(String(localized: "Try again", comment: "Menu row"), systemImage: "arrow.clockwise") {
                    model.reloadConfig()
                }
                Button(String(localized: "Open .env…", comment: "Menu row"), systemImage: "doc.text") {
                    model.openEnvFile()
                }
            }
        case .none:
            if let first = menu.needs.first {
                Divider()
                needRow(first, menu)
                if let more = menu.moreLine {
                    Button(more) { model.openSettings(.allNeeds) }
                }
            }
        }
    }

    /// A6: every need wears the warning triangle, so a problem never looks like an ordinary item.
    private var warning: String { StatusGlyph.warning.symbol }

    /// One need, and the click that fixes it.
    @ViewBuilder
    private func needRow(_ need: MenuNeed, _ menu: MenuModel) -> some View {
        switch need.source {
        case .screenRecording:
            // #117: the one grant that stops capture, and the click that asks for it.
            MenuLineButton(line: need.line, symbol: warning) { model.requestScreenRecording() }
        case let .notice(problem):
            // A5: a problem is a submenu — its fix, Learn more… where there is a page for it,
            // and Dismiss — so it can be put away from the menu itself, not only from Settings.
            Menu {
                noticeActions(problem)
            } label: {
                menuLineLabel(need.line, symbol: warning)
            }
        case .integrations:
            // #141: a source whose token was refused or whose grant was revoked.
            MenuLineButton(line: need.line, symbol: warning) { model.openSettings(SettingsTarget(.sources)) }
        case .summaries:
            // #299: a 503 or a schema stall puts "!" on the icon; this is the reason.
            MenuLineButton(line: need.line, symbol: warning) {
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
            switch menu.captureRow {
            case .resume:
                Button(String(localized: "Resume", comment: "Menu row"), systemImage: "play") { model.startOrResume() }
                    .keyboardShortcut("p")
                // Still offered while paused (#136), with only the choices that end later than
                // this pause, worked out as the menu opens. ⌘P belongs to Resume here, so no
                // choice carries it.
                let longer = PauseChoice.offered(while: model.state.scheduler, now: Date())
                if menu.canPause, !longer.isEmpty {
                    pauseMenu(
                        String(localized: "Pause for longer", comment: "Menu"), longer, shortcut: false)
                }
            case .pause:
                pauseMenu(String(localized: "Pause", comment: "Menu"), PauseChoice.allCases, shortcut: true)
            case .start:
                Button(String(localized: "Start capturing", comment: "Menu row"), systemImage: "play") {
                    model.startOrResume()
                }
                .keyboardShortcut("p")
            }
            Button(String(localized: "Capture now", comment: "Menu row"), systemImage: "camera") { model.captureNow() }
                .keyboardShortcut("n")
                .disabled(!menu.canCaptureNow)
        }
    }

    private func pauseMenu(_ title: String, _ choices: [PauseChoice], shortcut: Bool) -> some View {
        Menu(title, systemImage: "pause") {
            ForEach(choices, id: \.self) { choice in
                Button(choice.label) { model.pause(choice) }
                    // While capturing, ⌘P is "pause until I resume" — the mirror of the ⌘P that
                    // resumes, so neither state has to hunt for it.
                    .keyboardShortcut(shortcut && choice == .untilResumed ? KeyboardShortcut("p") : nil)
            }
        }
    }

    // MARK: Delete

    /// Away from the capture rows, as in the old menu: these are what you reach for after
    /// something private happened on screen, and they must not be one slip away from "Pause".
    /// "Delete" and not "erase" — one verb per action (`docs/copy.md`).
    private func deleteMenu() -> some View {
        Menu(String(localized: "Delete", comment: "Menu"), systemImage: "trash") {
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
        Menu(String(localized: "Help", comment: "Menu"), systemImage: "questionmark.circle") {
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

/// One menu item in two lines (A2, A3): the title, and the subtitle in grey under it, with the
/// row's SF Symbol beside them (A6).
///
/// A `Button` whose label is a `Label` and a `Text` becomes an `NSMenuItem` with an image and a
/// `subtitle` on macOS 14.4 and later. Before 14.4 there is no subtitle to map to, so the item is
/// the title alone, which is why every title is written to stand on its own; and whether macOS
/// 14 or 15 draws a given item's image is the system's call, so no row needs its glyph to be
/// understood.
struct MenuLineButton: View {
    let line: MenuLine
    var symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) { menuLineLabel(line, symbol: symbol) }
    }
}

/// The two lines of a `MenuLine` as a menu item's label, a `Button`'s or a submenu's (A5). A
/// view-builder function rather than a `View` type, so the menu sees the `Label` and the `Text`
/// themselves, exactly as if they were written inline.
@ViewBuilder
func menuLineLabel(_ line: MenuLine, symbol: String? = nil) -> some View {
    if let symbol {
        Label(line.title, systemImage: symbol)
    } else {
        Text(line.title)
    }
    if #available(macOS 14.4, *), let subtitle = line.subtitle {
        Text(subtitle)
    }
}
