import SwiftUI
import WorklensCore

/// Settings → General (#286): the status line and today's notices under it, launching, the look,
/// the two shortcuts, and one Updates row.
///
/// From the old window: General's Launching and Updates, Privacy's Shortcuts, and the Activity
/// pane, which is the "See all" under the status line now. The Setup row went to Advanced ("Run
/// setup…"), and the data rows to Usage.
struct GeneralSection: View {
    @ObservedObject var model: AppModel
    @State private var startOnLaunch = true
    @State private var storedPauseHotkey: HotkeySpec?
    @State private var storedOpenHotkey: HotkeySpec?
    @State private var recordingPause = false
    @State private var recordingOpen = false
    /// F5: why the last combination was refused, until the next recording starts.
    @State private var pauseRefusal: String?
    @State private var openRefusal: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            SettingsStatusLine(model: model)
                .settingsAnchor(.status, model: model, cornerRadius: ReaderTheme.Radius.panel)
            launching
            appearance
            shortcuts
            updates
            gettingStarted
        }
        .onAppear {
            startOnLaunch = model.shouldStartCapturing()
            storedPauseHotkey = model.storedPauseHotkey()
            storedOpenHotkey = model.storedOpenHotkey()
            model.refreshLaunchAtLogin()
            model.refreshSettingsHealth()
        }
    }

    // MARK: Getting started (F2)

    /// The sample week, the tour and the welcome window, as three cards at the foot of General.
    /// They lived under Advanced → Configuration, where nobody new looks.
    private var gettingStarted: some View {
        SettingsGroup(String(localized: "Getting started", comment: "Settings group")) {
            HStack(alignment: .top, spacing: 12) {
                GettingStartedCard(
                    symbol: "calendar", title: SampleWeekCopy.settingTitle, detail: SampleWeekCopy.settingDetail,
                    button: SampleWeekCopy.show
                ) { model.showSampleWeek() }
                GettingStartedCard(
                    symbol: "sparkles", title: TourCopy.settingsTitle, detail: TourCopy.settingsDetail,
                    button: TourCopy.settingsButton
                ) { model.startTour() }
                GettingStartedCard(
                    symbol: "play.circle", title: SetupCopy.settingsTitle, detail: SetupCopy.settingsDetail,
                    button: SetupCopy.settingsButton
                ) { model.openSetup() }
            }
            // The three cards share the tallest one's height.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 10)
        }
    }

    // MARK: Launching

    private var launching: some View {
        SettingsGroup(String(localized: "Launching", comment: "Settings group")) {
            SettingsRow(
                String(localized: "Launch at login", comment: "Setting"),
                detail: String(localized: "Daytrace opens in the menu bar when you log in.", comment: "Setting detail"),
                note: model.launchAtLogin.explanation.map {
                    SettingsRowNote(text: $0, tone: model.launchAtLogin == .requiresApproval ? .attention : .muted)
                }
            ) {
                if model.launchAtLogin == .requiresApproval {
                    Button(String(localized: "Open Login Items", comment: "Button")) { model.openLoginItemsSettings() }
                        .buttonStyle(.settings)
                }
                SettingsSwitch(
                    label: String(localized: "Launch at login", comment: "Setting"),
                    isOn: Binding(
                        get: { model.launchAtLogin.isOn },
                        set: {
                            model.setLaunchAtLogin($0)
                            model.settingsSaved(String(localized: "Launch at login", comment: "Setting"))
                        }
                    )
                )
                .disabled(!LaunchAtLogin.isAvailable)
            }
            SettingsRow(
                String(localized: "Capture when Daytrace opens", comment: "Setting"),
                detail: String(localized: "Otherwise it opens paused until you press Capture.", comment: "Setting detail")
            ) {
                SettingsSwitch(
                    label: String(localized: "Capture when Daytrace opens", comment: "Setting"),
                    isOn: Binding(
                        get: { startOnLaunch },
                        set: {
                            startOnLaunch = $0
                            model.setStartCapturingOnLaunch($0)
                            model.settingsSaved(String(localized: "Capture when Daytrace opens", comment: "Setting"))
                        }
                    )
                )
            }
            // #147: the second door, for a menu-bar item a notch or a dozen others can hide.
            SettingsRow(
                String(localized: "Keep Daytrace in the Dock", comment: "Setting"),
                detail: String(localized: "It always stays in the menu bar.", comment: "Setting detail")
            ) {
                SettingsSwitch(
                    label: String(localized: "Keep Daytrace in the Dock", comment: "Setting"),
                    isOn: Binding(
                        get: { model.showInDock },
                        set: {
                            model.setShowInDock($0)
                            model.settingsSaved(String(localized: "Keep Daytrace in the Dock", comment: "Setting"))
                        }
                    )
                )
            }
        }
    }

    // MARK: Appearance

    /// #283's theme switch. Not in the prototype, which predates it; kept, because it is a real
    /// setting people have already changed.
    private var appearance: some View {
        SettingsGroup(String(localized: "Appearance", comment: "Label")) {
            SettingsRow(
                String(localized: "Theme", comment: "Picker"),
                detail: String(localized: "System follows your Mac's light or dark mode.", comment: "Setting detail")
            ) {
                SettingsSegmented(
                    label: String(localized: "Theme", comment: "Picker"),
                    options: AppearanceChoice.allCases.map { ($0, $0.name) },
                    selection: model.appearance
                ) {
                    model.setAppearance($0)
                    model.settingsSaved(String(localized: "Theme", comment: "Picker"))
                }
            }
        }
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        SettingsGroup(String(localized: "Shortcuts", comment: "Label")) {
            SettingsRow(
                String(localized: "Pause or resume", comment: "Setting"),
                detail: String(localized: "Works from any app.", comment: "Setting detail"),
                note: pauseNote
            ) {
                HotkeyRecorder(
                    spec: model.pauseHotkey ?? storedPauseHotkey,
                    isRecording: $recordingPause,
                    label: String(localized: "Pause or resume shortcut", comment: "VoiceOver")
                ) { spec in
                    record(spec, slot: .pause)
                }
                .fixedSize()
                // F5: Reset fades in only once the binding differs from ⌥⇧P.
                if HotkeyRecording.showsReset(
                    stored: storedPauseHotkey != nil, storedIsDefault: storedPauseHotkey == HotkeySpec.defaultPause
                ) {
                    Button(String(localized: "Reset", comment: "Button")) { reset(.pause) }
                        .buttonStyle(.settingsMutedLink)
                        .transition(.opacity)
                }
            }
            SettingsRow(
                String(localized: "Open Daytrace", comment: "Label"),
                detail: String(localized: "Brings this window to the front.", comment: "Setting detail"),
                note: openNote
            ) {
                HotkeyRecorder(
                    spec: model.openHotkey ?? storedOpenHotkey,
                    isRecording: $recordingOpen,
                    label: String(localized: "Open Daytrace shortcut", comment: "VoiceOver")
                ) { spec in
                    record(spec, slot: .open)
                }
                .fixedSize()
                if HotkeyRecording.showsReset(
                    stored: storedOpenHotkey != nil, storedIsDefault: storedOpenHotkey == HotkeySpec.defaultOpen
                ) {
                    Button(String(localized: "Reset", comment: "Button")) { reset(.open) }
                        .buttonStyle(.settingsMutedLink)
                        .transition(.opacity)
                }
            }
        }
        // Starting a new recording clears the last refusal.
        .onChange(of: recordingPause) { _, listening in if listening { setRefusal(nil, .pause) } }
        .onChange(of: recordingOpen) { _, listening in if listening { setRefusal(nil, .open) } }
    }

    /// F5: a combination the recorder caught. Checked before anything is saved: a bare key,
    /// Daytrace's other shortcut and another app's are refused, the old binding stays, and the
    /// row says why. Nil `spec` is a key pressed with no modifier.
    private func record(_ spec: HotkeySpec?, slot: HotkeyRecording.Shortcut) -> Bool {
        let current = slot == .pause ? model.pauseHotkey ?? storedPauseHotkey : model.openHotkey ?? storedOpenHotkey
        guard let spec else {
            setRefusal(HotkeyRecording.note(.noModifier, attempted: "", kept: current?.display), slot)
            return false
        }
        let refusal = slot == .pause ? model.recordPauseHotkey(spec) : model.recordOpenHotkey(spec)
        if let refusal {
            setRefusal(HotkeyRecording.note(refusal, attempted: spec.display, kept: current?.display), slot)
            return false
        }
        withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) {
            if slot == .pause {
                storedPauseHotkey = spec
                recordingPause = false
            } else {
                storedOpenHotkey = spec
                recordingOpen = false
            }
        }
        setRefusal(nil, slot)
        model.settingsSaved(Self.rowTitle(slot))
        return true
    }

    /// Reset is checked like a recording: while the other shortcut (or another app) holds the
    /// default, it is refused, the binding stays, and the row says why.
    private func reset(_ slot: HotkeyRecording.Shortcut) {
        let current = slot == .pause ? model.pauseHotkey ?? storedPauseHotkey : model.openHotkey ?? storedOpenHotkey
        if let refusal = model.resetHotkey(slot) {
            let fallback = slot == .pause ? HotkeySpec.defaultPause : HotkeySpec.defaultOpen
            setRefusal(HotkeyRecording.note(refusal, attempted: fallback.display, kept: current?.display), slot)
            return
        }
        withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) {
            if slot == .pause { storedPauseHotkey = nil } else { storedOpenHotkey = nil }
        }
        setRefusal(nil, slot)
        model.settingsSaved(Self.rowTitle(slot))
    }

    /// The title of a shortcut's row, which its saved check answers to (D7).
    private static func rowTitle(_ slot: HotkeyRecording.Shortcut) -> String {
        slot == .pause
            ? String(localized: "Pause or resume", comment: "Setting")
            : String(localized: "Open Daytrace", comment: "Label")
    }

    private func setRefusal(_ text: String?, _ slot: HotkeyRecording.Shortcut) {
        withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) {
            if slot == .pause { pauseRefusal = text } else { openRefusal = text }
        }
    }

    private var pauseNote: SettingsRowNote? {
        if let pauseRefusal {
            return SettingsRowNote(text: pauseRefusal, tone: .attention)
        }
        if model.pauseHotkeyClashesWithOpen {
            return SettingsRowNote(text: String(localized: "Daytrace already uses this to open Daytrace. Pick another.", comment: "Label"), tone: .attention)
        }
        if model.pauseHotkey == nil {
            return SettingsRowNote(text: String(localized: "Another app already uses this combination. Pick another.", comment: "Label"), tone: .attention)
        }
        return nil
    }

    private var openNote: SettingsRowNote? {
        if let openRefusal {
            return SettingsRowNote(text: openRefusal, tone: .attention)
        }
        if model.openHotkeyClashesWithPause {
            return SettingsRowNote(text: String(localized: "Daytrace already uses this to pause and resume. Pick another.", comment: "Label"), tone: .attention)
        }
        if model.openHotkey == nil {
            return SettingsRowNote(text: String(localized: "Another app already uses this combination. Pick another.", comment: "Label"), tone: .attention)
        }
        return nil
    }

    // MARK: Updates

    /// One row: the version, what the last check said, and Check now. "Update and restart…" only
    /// when Daytrace runs out of the checkout it was built from — there is nothing to pull for a
    /// copy that was moved.
    private var updates: some View {
        SettingsGroup(String(localized: "Updates", comment: "Label")) {
            SettingsRow(
                L10n.format("Daytrace %@", WorklensVersion.short),
                detail: updateLine
            ) {
                Button(model.checkingForUpdates
                    ? String(localized: "Checking…", comment: "Button")
                    : String(localized: "Check now", comment: "Button")
                ) {
                    model.checkForUpdates()
                }
                .buttonStyle(.settings)
                .disabled(model.checkingForUpdates || !AppIdentity.current.updatesInPlace)
                // H5: the one fix for the cause the line names.
                UpdateBlockButton(model: model, flow: model.updateFlow)
                if AppModel.updateRepoRoot != nil, model.updateOffered {
                    Button(String(localized: "Update and restart…", comment: "Button")) { model.updateAndRestart() }
                        .buttonStyle(.settings)
                }
            }
        }
    }

    private var updateLine: String {
        if !AppIdentity.current.updatesInPlace { return AppModel.rehearsalUpdateLine }
        if let available = model.updateAvailableLine { return available }
        if let checked = model.updateCheckLine { return checked }
        return model.config.autoUpdateEnabled
            ? L10n.format("Checks for a new version every %@", Format.cadence(model.config.autoUpdatePollMinutes * 60, locale: .autoupdatingCurrent))
            : String(localized: "Daytrace checks only when you press Check now.", comment: "Setting detail")
    }
}

// MARK: - The status line

/// One row, one clause (`SettingsStatus`), and under it "See all (n)": the same n things the
/// headline counts, and nothing that is already over.
struct SettingsStatusLine: View {
    @ObservedObject var model: AppModel
    @State private var showsAll = false
    /// The notices you have had in front of you on this visit: the one the line names, and every
    /// row while "See all" is open. Leaving General marks the ones that asked for nothing as
    /// reviewed, so they are there to read this time and gone the next.
    @State private var seen: Set<UUID> = []

    var body: some View {
        let status = model.settingsStatus
        let needs = SettingsStatus.needs(state: model.state)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Circle()
                    .fill(dot(status.kind))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                (Text(status.headline).fontWeight(.semibold)
                    + Text(" · " + status.detail).foregroundColor(ReaderTheme.muted))
                    .font(ReaderTheme.Size.rowTitle)
                    .foregroundStyle(ReaderTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let label = status.remedyLabel, let remedy = status.remedy {
                    Button(label) { model.performSettingsRemedy(remedy) }
                        .buttonStyle(.settingsLink)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel).fill(ReaderTheme.list))
            .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel).strokeBorder(ReaderTheme.line))
            .accessibilityElement(children: .combine)
            .onAppear { seen.formUnion(needs.prefix(1).compactMap(\.noticeID)) }
            .onChange(of: needs.first?.noticeID) { _, id in if let id { seen.insert(id) } }

            if !needs.isEmpty {
                SettingsDisclosureButton(
                    title: L10n.format("See all (%@)", Format.count(needs.count, locale: .autoupdatingCurrent)),
                    isOpen: $showsAll,
                    accessibilityName: String(localized: "Everything that needs you", comment: "VoiceOver")
                )
                if showsAll {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(needs.enumerated()), id: \.offset) { row($0.element) }
                    }
                    .onAppear { seen.formUnion(needs.compactMap(\.noticeID)) }
                    .settingsReveal()
                }
            }
        }
        .onDisappear { model.markNoticesSeen(seen) }
        // A4: the menu's "2 more need you…" opens this list already expanded.
        .onAppear { takeShowsAll() }
        .onChange(of: model.settingsShowsAllNeeds) { _, _ in takeShowsAll() }
    }

    private func takeShowsAll() {
        guard model.settingsShowsAllNeeds else { return }
        model.settingsShowsAllNeeds = false
        showsAll = true
    }

    private func dot(_ kind: SettingsStatus.Kind) -> Color {
        switch kind {
        case .needsYou: return ReaderTheme.accent
        case .working: return ReaderTheme.ok
        }
    }

    private func row(_ need: SettingsNeed) -> some View {
        // The sentence is worded as a clause, to follow the line's " · "; a row of its own
        // starts with a capital.
        SettingsRow(
            need.sentence.prefix(1).uppercased() + need.sentence.dropFirst(),
            detail: need.at.map { Format.clock($0, timeZone: .current, locale: .autoupdatingCurrent) },
            minHeight: 44
        ) {
            Button(remedyLabel(need.remedy)) {
                // M7: a row's Try again repeats its own notice, not the newest one that can be.
                if need.remedy == .perform(.tryAgain), let id = need.noticeID {
                    model.retryNotice(id)
                } else {
                    model.performSettingsRemedy(need.remedy)
                }
            }
            .buttonStyle(.settings)
            if let help = need.help {
                Button(String(localized: "Learn more\u{2026}", comment: "Button")) { model.openTroubleshooting(help) }
                    .buttonStyle(.settingsMutedLink)
            }
            if let id = need.noticeID {
                Button(String(localized: "Dismiss", comment: "Button")) { model.dismissNotice(id) }
                    .buttonStyle(.settingsMutedLink)
            }
        }
    }

    private func remedyLabel(_ remedy: SettingsStatus.Remedy) -> String {
        switch remedy {
        case .review: return L10n.string("Review")
        case let .perform(action): return action.label
        }
    }
}

/// One Getting started card: a glyph, a title, one sentence and its button. Hovering lifts the
/// border to the accent and washes the card; under Reduce Motion the colour changes, nothing moves.
private struct GettingStartedCard: View {
    let symbol: String
    let title: String
    let detail: String
    let button: String
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol)
                .font(ReaderTheme.Size.rowTitle)
                .foregroundStyle(hovered ? ReaderTheme.accent : ReaderTheme.muted)
                .accessibilityHidden(true)
            Text(title)
                .font(ReaderTheme.Size.rowTitle)
                .foregroundStyle(ReaderTheme.text)
            Text(detail)
                .font(ReaderTheme.Size.rowDetail)
                .foregroundStyle(ReaderTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(button, action: action)
                .buttonStyle(.settings)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.card)
                .fill(hovered ? ReaderTheme.rail : ReaderTheme.list)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.card)
                .strokeBorder(hovered ? ReaderTheme.accent.opacity(0.45) : ReaderTheme.line)
        )
        .offset(y: hovered && !reduceMotion ? -1 : 0)
        .onHover { inside in
            withAnimation(Theme.Motion.wash(entering: inside, reduceMotion: reduceMotion)) { hovered = inside }
        }
        .accessibilityElement(children: .contain)
    }
}
