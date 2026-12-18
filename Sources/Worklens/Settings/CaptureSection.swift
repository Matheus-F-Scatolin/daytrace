import AppKit
import SwiftUI
import UserNotifications
import WorklensCore

/// Settings → Capture (#286): what Daytrace looks at, how often, picture quality, the language
/// summaries are written in, and the Access card — the one boxed group on any Settings page,
/// because it is the one that can be broken. It leads the page while it needs you (F1).
///
/// From the old window: the Capture pane minus away-for (Advanced now), and the Permissions pane,
/// which is the card.
struct CaptureSection: View {
    @ObservedObject var model: AppModel

    var body: some View {
        // F1: the Access card leads the page while something needs you, and is gone once
        // nothing does; `AccessFrame` puts it above these groups, or its leftovers below them.
        AccessFrame(model: model) {
            look
            often
            quality
            summaries
        }
        .onAppear { model.refreshAccessibility() }
    }

    // MARK: What Daytrace looks at

    private var look: some View {
        SettingsGroup(String(localized: "What Daytrace looks at", comment: "Label")) {
            SettingsRow(
                String(localized: "Source", comment: "Setting"),
                detail: Self.sentence(for: model.config.captureSource),
                note: model.settingNote("CAPTURE_SOURCE") ?? accessibilityNote
            ) {
                SettingsSegmented(
                    label: String(localized: "Source", comment: "Setting"),
                    options: offeredSources.map { ($0, Self.name(of: $0)) },
                    selection: model.config.captureSource
                ) {
                    model.saveSetting("CAPTURE_SOURCE", $0.rawValue, as: String(localized: "Source", comment: "Setting"))
                }
                .disabled(model.isSettingLocked("CAPTURE_SOURCE"))
            }
        }
    }

    /// `Text only` takes no screenshot to fall back on, so without the grant that choice collects
    /// nothing; `Text and picture` quietly becomes pictures only.
    private var accessibilityNote: SettingsRowNote? {
        guard model.config.captureSource != .screenshot, !model.accessibilityTrusted else { return nil }
        return SettingsRowNote(
            text: model.config.captureSource == .accessibility
                ? String(localized: "Reading text needs Accessibility, which is off, so nothing is being collected. Allow it under Access.", comment: "Label")
                : String(localized: "Reading text needs Accessibility, which is off, so Daytrace takes pictures only. Allow it under Access.", comment: "Label"),
            tone: .attention
        )
    }

    /// The three shippable choices, plus `auto` only when some layer has already set it — the
    /// registry calls it a setting to test, not to ship.
    private var offeredSources: [CaptureSourceMode] {
        let shippable: [CaptureSourceMode] = [.both, .screenshot, .accessibility]
        return shippable.contains(model.config.captureSource) ? shippable : shippable + [model.config.captureSource]
    }

    static func name(of source: CaptureSourceMode) -> String {
        switch source {
        case .both: return String(localized: "Text and picture", comment: "Setting")
        case .screenshot: return String(localized: "Picture only", comment: "Setting")
        case .accessibility: return String(localized: "Text only", comment: "Setting")
        case .auto: return String(localized: "Text, then the rest", comment: "Setting")
        }
    }

    static func sentence(for source: CaptureSourceMode) -> String {
        switch source {
        case .both: return String(localized: "The window's text and a screenshot, each time Daytrace looks.", comment: "Setting detail")
        case .screenshot: return String(localized: "A screenshot each time Daytrace looks, and no text.", comment: "Setting detail")
        case .accessibility: return String(localized: "The window's text only. No picture is ever taken.", comment: "Setting detail")
        case .auto: return String(localized: "The window's text, and a picture of what it missed. Set outside the app, for testing.", comment: "Setting detail")
        }
    }

    // MARK: How often

    private var often: some View {
        SettingsGroup(String(localized: "How often", comment: "Label")) {
            SettingsRow(
                String(localized: "Look at your screen every", comment: "Setting"),
                detail: String(localized: "A screenshot that barely changed is skipped.", comment: "Setting detail"),
                note: model.settingNote("CAPTURE_INTERVAL_SECONDS")
            ) {
                SettingsDuration(
                    model: model, key: "CAPTURE_INTERVAL_SECONDS",
                    label: String(localized: "Look at your screen every", comment: "Setting"),
                    choices: [15, 30, 60, 120, 300], current: model.config.captureIntervalSeconds,
                    showsRate: true
                )
            }
            SettingsRow(
                String(localized: "In a meeting, every", comment: "Setting"),
                detail: String(localized: "Slides and calls change slowly.", comment: "Setting detail"),
                note: model.settingNote("MEETING_CAPTURE_INTERVAL_SECONDS")
            ) {
                SettingsDuration(
                    model: model, key: "MEETING_CAPTURE_INTERVAL_SECONDS",
                    label: String(localized: "In a meeting, every", comment: "Setting"),
                    choices: [60, 120, 300, 600], current: model.config.meetingCaptureIntervalSeconds,
                    showsRate: true
                )
            }
            SettingsRow(
                String(localized: "On battery", comment: "Setting"),
                detail: Self.sentence(for: model.config.captureOnBattery),
                note: model.settingNote("CAPTURE_ON_BATTERY")
            ) {
                SettingsMenu(
                    label: String(localized: "On battery", comment: "Setting"),
                    options: BatteryCaptureMode.allCases.map { ($0, Self.name(of: $0)) },
                    selection: model.config.captureOnBattery
                ) {
                    model.saveSetting("CAPTURE_ON_BATTERY", $0.rawValue, as: String(localized: "On battery", comment: "Setting"))
                }
                .disabled(model.isSettingLocked("CAPTURE_ON_BATTERY"))
            }
        }
    }

    static func name(of mode: BatteryCaptureMode) -> String {
        switch mode {
        case .normal: return String(localized: "Keep going", comment: "Setting")
        case .slow: return String(localized: "Slow down", comment: "Setting")
        case .describeLater: return String(localized: "Wait for the charger", comment: "Setting")
        }
    }

    /// What the choice does, with the real multiplier rather than the prototype's "roughly
    /// halves". Low Power Mode counts too.
    static func sentence(for mode: BatteryCaptureMode) -> String {
        switch mode {
        case .normal:
            return String(localized: "Being on battery changes nothing.", comment: "Setting detail")
        case .slow:
            return L10n.format("Daytrace looks %@ times less often on battery or in Low Power Mode.", String(PowerPolicy.batteryIntervalMultiplier))
        case .describeLater:
            return String(localized: "Screenshots wait for the charger before they are summarized.", comment: "Setting detail")
        }
    }

    // MARK: Picture quality

    private var quality: some View {
        let current = PictureQuality(model.config)
        return SettingsGroup(String(localized: "Picture quality", comment: "Label")) {
            SettingsRow(
                String(localized: "Screenshot size", comment: "Setting"),
                detail: current.sentence(edge: model.config.captureMaxEdgePx),
                note: model.settingNote("CAPTURE_MAX_EDGE_PX", "CHANGE_THRESHOLD")
            ) {
                SettingsSegmented(
                    label: String(localized: "Screenshot size", comment: "Setting"),
                    options: PictureQuality.offered(model.config).map { ($0, $0.name) },
                    selection: current
                ) { picked in
                    guard let pair = picked.pair else { return false }
                    return model.saveSettings(
                        [("CAPTURE_MAX_EDGE_PX", String(pair.edge)), ("CHANGE_THRESHOLD", String(pair.threshold))],
                        as: String(localized: "Screenshot size", comment: "Setting")
                    )
                }
                .disabled(model.isSettingLocked("CAPTURE_MAX_EDGE_PX") || model.isSettingLocked("CHANGE_THRESHOLD"))
            }
        }
    }

    // MARK: Summaries

    /// `REPORT_LANGUAGE`, which kept its name when the reports were cut (2026-10-05).
    private var summaries: some View {
        SettingsGroup(String(localized: "Summaries", comment: "Settings group")) {
            SettingsRow(
                String(localized: "Language", comment: "Setting"),
                detail: String(localized: "Each screenshot's summary is written in this language.", comment: "Setting detail"),
                note: model.settingNote("REPORT_LANGUAGE")
            ) {
                SettingsMenu(
                    label: String(localized: "Language", comment: "Setting"),
                    options: languages.map { ($0, Self.languageName($0)) },
                    selection: model.config.reportLanguage,
                    aside: Self.ownLanguageName,
                    sample: MenuAside.languageSample
                ) {
                    model.saveSetting("REPORT_LANGUAGE", $0, as: String(localized: "Language", comment: "Setting"))
                }
                .disabled(model.isSettingLocked("REPORT_LANGUAGE"))
            }
        }
    }

    /// A handful the model writes well, plus whatever a layer already set.
    private var languages: [String] {
        let offered = ["en", "pt-BR", "es", "fr", "de", "it"]
        let current = model.config.reportLanguage
        return offered.contains(current) ? offered : offered + [current]
    }

    /// `English`, `português (Brasil)` — each language in the user's own words.
    static func languageName(_ code: String) -> String {
        Locale.autoupdatingCurrent.localizedString(forIdentifier: code)?.capitalized(with: .autoupdatingCurrent) ?? code
    }

    /// The language's name in itself, beside its name in yours in the open menu: `Português
    /// (Brasil)` beside `Portuguese (Brazil)`. Nil when the two are the same.
    static func ownLanguageName(_ code: String) -> String? {
        let own = Locale(identifier: code)
        guard let name = own.localizedString(forIdentifier: code)?.capitalized(with: own),
              name != languageName(code)
        else { return nil }
        return name
    }

    /// `(CAPTURE_MAX_EDGE_PX, CHANGE_THRESHOLD)` as one choice. A pair set by hand is `custom`:
    /// shown, and never overwritten until a preset is picked.
    enum PictureQuality: Hashable {
        case smaller, balanced, sharper, custom

        var pair: (edge: Int, threshold: Double)? {
            switch self {
            case .smaller: return (768, 0.05)
            case .balanced: return (1024, 0.03)
            case .sharper: return (1600, 0.015)
            case .custom: return nil
            }
        }

        init(_ config: Config) {
            let match = [PictureQuality.smaller, .balanced, .sharper].first {
                guard let pair = $0.pair else { return false }
                return pair.edge == config.captureMaxEdgePx && abs(pair.threshold - config.changeThreshold) < 0.0001
            }
            self = match ?? .custom
        }

        static func offered(_ config: Config) -> [PictureQuality] {
            let presets: [PictureQuality] = [.smaller, .balanced, .sharper]
            return PictureQuality(config) == .custom ? presets + [.custom] : presets
        }

        var name: String {
            switch self {
            case .smaller: return String(localized: "Smaller files", comment: "Setting")
            case .balanced: return String(localized: "Balanced", comment: "Setting")
            case .sharper: return String(localized: "Sharper", comment: "Setting")
            case .custom: return String(localized: "Custom", comment: "Setting")
            }
        }

        /// The real longest edge, in place of the prototype's invented kilobytes.
        func sentence(edge: Int) -> String {
            let pixels = Format.count(pair?.edge ?? edge, locale: .autoupdatingCurrent)
            switch self {
            case .smaller: return L10n.format("%@ px on the longest edge; very small text can blur.", pixels)
            case .balanced: return L10n.format("%@ px on the longest edge; small text stays readable.", pixels)
            case .sharper: return L10n.format("%@ px on the longest edge; crisp on large displays.", pixels)
            case .custom: return L10n.format("%@ px on the longest edge, set by hand.", pixels)
            }
        }
    }
}

/// A menu of durations for one seconds key, plus the current value when a layer set one the menu
/// does not offer — so a hand-set 45 s is shown, not silently replaced.
struct SettingsDuration: View {
    @ObservedObject var model: AppModel
    let key: String
    let label: String
    let choices: [Int]
    let current: Int
    var never: Int?
    /// Shows how many screenshots each choice comes to in an hour beside it (`240 an hour`), for
    /// the capture intervals.
    var showsRate = false

    var body: some View {
        let offered = (choices.contains(current) || current == never ? choices : (choices + [current]).sorted())
        SettingsMenu(
            label: label,
            options: offered.map { ($0, Self.words($0)) } + (never.map { [($0, String(localized: "Never", comment: "Setting"))] } ?? []),
            selection: current,
            aside: { showsRate && $0 != never ? MenuAside.screenshotsAnHour(intervalSeconds: $0, locale: .autoupdatingCurrent) : nil }
        ) {
            model.saveSetting(key, String($0), as: label)
        }
        .disabled(model.isSettingLocked(key))
    }

    /// `15 seconds`, `1 minute`, `2 minutes`, `1 hour`.
    static func words(_ seconds: Int) -> String {
        if seconds < 60 { return L10n.plural(count: seconds, one: "%lld second", other: "%lld seconds") }
        if seconds % 3600 == 0 { return L10n.plural(count: seconds / 3600, one: "%lld hour", other: "%lld hours") }
        if seconds % 60 == 0 { return L10n.plural(count: seconds / 60, one: "%lld minute", other: "%lld minutes") }
        return L10n.format("%@ min", Format.decimal(Double(seconds) / 60, places: 1, locale: .autoupdatingCurrent))
    }
}

// MARK: - Access

/// Capture's Access card (F1) and the page around it. The card sits at the top while something
/// needs you and holds only the steps still open, each with one button that advances with the
/// real state (`AccessPlan`). A step that gets allowed shows Allowed for a beat, its controls fade
/// where they stand, then the row slides out and the rest close up; once nothing needs you the
/// card goes. Optional grants still off then sit in a plain Access group at the foot of the page,
/// so "Remind me" and the remedies stay one click away.
///
/// Nothing here raises a dialog on appear (#79): every macOS question is behind a button.
struct AccessFrame<Content: View>: View {
    @ObservedObject var model: AppModel
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var browsers: [AutomationPermission.BrowserStatus] = []
    /// The browser whose consent dialog is up; a second click would queue a second one.
    @State private var asking: String?
    @State private var skipAccessibility = false
    @State private var skipBrowsers = false
    /// The facts the last render was drawn from, so a row that settles between two renders is
    /// still on screen in the first one.
    @State private var lastSeen: AccessFacts?
    /// Rows just allowed and still on screen for their beat, with the facts from before, so their
    /// controls fade where they stood instead of the row reflowing.
    @State private var leaving: [AccessPermission: AccessFacts] = [:]
    /// Keeps the card up while its last row leaves, so the card goes after it.
    @State private var holdCard = false

    var body: some View {
        let plan = layout
        VStack(alignment: .leading, spacing: 30) {
            if let rows = plan.card {
                card(rows, needCount: plan.needCount)
                    .transition(Theme.Motion.transition(
                        .opacity.combined(with: .scale(scale: 0.98, anchor: .top)),
                        reduceMotion: reduceMotion
                    ))
            }
            content
            if !plan.foot.isEmpty {
                SettingsGroup(String(localized: "Access", comment: "Settings group")) {
                    ForEach(plan.foot, id: \.self) { permission in
                        row(permission).transition(rowTransition)
                    }
                }
                .settingsAnchor(.access, model: model)
                .transition(.opacity)
            }
        }
        .onAppear {
            // Reads only: opening this page must never prompt (#79).
            model.refreshSettingsHealth()
            browsers = AutomationPermission.browsers()
            skipAccessibility = model.isSkipped(AppModel.skipAccessibilityAdvisoryKey)
            skipBrowsers = model.isSkipped(AppModel.skipBrowserAdvisoryKey)
            lastSeen = facts
        }
        // Coming back from System Settings is when a grant has changed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshSettingsHealth()
            browsers = AutomationPermission.browsers()
        }
        .onChange(of: facts) { old, new in settle(from: lastSeen ?? old, to: new) }
    }

    // MARK: State

    private var facts: AccessFacts {
        AccessFacts(
            screenRecordingAllowed: model.screenRecording == .granted,
            accessibilityAllowed: model.accessibilityTrusted,
            accessibilitySkipped: skipAccessibility,
            browsers: AccessBrowsers(browsers),
            browsersSkipped: skipBrowsers,
            notificationsAllowed: Self.notificationsAllowed(model.notifications)
        )
    }

    private static func notificationsAllowed(_ status: UNAuthorizationStatus) -> Bool {
        status == .authorized || status == .provisional
    }

    /// Rows settled since `lastSeen` that `settle` has not picked up yet, with `leaving`.
    private var pending: [AccessPermission: AccessFacts] {
        guard let lastSeen else { return leaving }
        var all = leaving
        for permission in AccessPlan.justSettled(from: lastSeen, to: facts) where all[permission] == nil {
            all[permission] = lastSeen
        }
        return all
    }

    private var layout: AccessLayout {
        let pending = pending
        var holding = holdCard
        if let lastSeen, !holding, !pending.isEmpty, AccessPlan.needsYou(facts).isEmpty {
            holding = AccessPlan.layout(lastSeen, leaving: Set(leaving.keys), holdingCard: holdCard).card != nil
        }
        return AccessPlan.layout(facts, leaving: Set(pending.keys), holdingCard: holding)
    }

    /// A grant landed (or went): the newly allowed rows stay for a beat, then leave, then the card
    /// goes if nothing is left that needs you.
    private func settle(from old: AccessFacts, to new: AccessFacts) {
        let wasCard = AccessPlan.layout(old, leaving: Set(leaving.keys), holdingCard: holdCard).card != nil
        // A row that is open again is simply back.
        for permission in leaving.keys where !new.isSettled(permission) { leaving[permission] = nil }
        let settled = AccessPlan.justSettled(from: old, to: new)
        for permission in settled { leaving[permission] = old }
        if wasCard, !settled.isEmpty, AccessPlan.needsYou(new).isEmpty { holdCard = true }
        lastSeen = new
        guard !settled.isEmpty else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 300 : 650))
            withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) {
                for permission in settled where leaving[permission] != nil && facts.isSettled(permission) {
                    leaving[permission] = nil
                }
            }
            guard holdCard, leaving.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 380))
            withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) { holdCard = false }
        }
    }

    private var rowTransition: AnyTransition {
        Theme.Motion.transition(
            .asymmetric(insertion: .opacity, removal: .offset(x: 16).combined(with: .opacity)),
            reduceMotion: reduceMotion
        )
    }

    // MARK: The card

    private func card(_ rows: [AccessPermission], needCount: Int) -> some View {
        SettingsGroup(String(localized: "Access", comment: "Settings group")) {
            VStack(alignment: .leading, spacing: 0) {
                headline(needCount)
                ForEach(rows, id: \.self) { permission in
                    row(permission)
                        .overlay(alignment: .top) { SettingsHairline() }
                        .transition(rowTransition)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 2)
            .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.card).fill(ReaderTheme.list))
            .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.card).strokeBorder(ReaderTheme.line))
            .clipShape(RoundedRectangle(cornerRadius: ReaderTheme.Radius.card))
            .environment(\.settingsRowLine, false)
            .settingsAnchor(.access, model: model)
        }
    }

    /// "2 things need you", with the accent dot; "All set" while the last row leaves.
    private func headline(_ needCount: Int) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(needCount > 0 ? ReaderTheme.accent : ReaderTheme.ok)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(AccessPlan.headline(needCount: needCount))
                .font(ReaderTheme.Size.rowDetail.weight(.semibold))
                .foregroundStyle(needCount > 0 ? ReaderTheme.accentInk : ReaderTheme.ok)
                .contentTransition(.opacity)
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
        .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: needCount)
        .accessibilityElement(children: .combine)
    }

    // MARK: Rows

    /// One permission. A leaving row is drawn from the facts before it settled, with its pill
    /// already Allowed and its controls faded where they stood.
    @ViewBuilder
    private func row(_ permission: AccessPermission) -> some View {
        let before = pending[permission]
        let shown = before ?? facts
        let isLeaving = before != nil
        SettingsRow(Self.title(permission), detail: detail(permission, shown), minHeight: 50) {
            pill(permission, isLeaving: isLeaving)
            Group {
                action(permission, shown)
                if let link = AccessPlan.reminderLink(permission, shown) {
                    Button(link.text) { setSkipped(permission, link == .notNow) }
                        .buttonStyle(.settingsMutedLink)
                        .transition(.opacity)
                }
            }
            .opacity(isLeaving ? 0 : 1)
            .allowsHitTesting(!isLeaving)
            .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: isLeaving)
        }
        .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: shown)
        .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: model.screenRecordingAskedThisRun)
        .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: asking)
    }

    static func title(_ permission: AccessPermission) -> String {
        switch permission {
        case .screenRecording: return String(localized: "Screen Recording", comment: "Label")
        case .accessibility: return String(localized: "Accessibility", comment: "Label")
        case .browsers: return String(localized: "Browsers", comment: "Label")
        case .notifications: return String(localized: "Notifications", comment: "Label")
        }
    }

    private var screenRecordingStep: AccessPlan.ScreenRecordingStep {
        AccessPlan.screenRecordingStep(askedThisRun: model.screenRecordingAskedThisRun, canRelaunch: model.canRelaunch)
    }

    private func detail(_ permission: AccessPermission, _ facts: AccessFacts) -> String {
        switch permission {
        case .screenRecording:
            if facts.screenRecordingAllowed {
                return String(localized: "Needed to take screenshots.", comment: "Setting detail")
            }
            switch screenRecordingStep {
            case .allow:
                return String(localized: "Needed to take screenshots. Nothing is captured until you allow it.", comment: "Setting detail")
            case .relaunch:
                return String(localized: "Once you allow it in System Settings, macOS applies it when Daytrace relaunches.", comment: "Setting detail")
            case .openSystemSettings:
                return String(localized: "Turn Daytrace on in System Settings, then quit Daytrace and open it again.", comment: "Setting detail")
            }
        case .accessibility:
            if facts.accessibilityAllowed {
                return String(localized: "Lets Daytrace read window text instead of a picture.", comment: "Setting detail")
            }
            return facts.accessibilitySkipped
                ? String(localized: "Optional. Not now: the menu and the gear stop pointing at it.", comment: "Setting detail")
                : String(localized: "Optional. Lets Daytrace read window text instead of a picture.", comment: "Setting detail")
        case .browsers:
            return AccessCopy.browsersLine(browsers)
        case .notifications:
            return String(localized: "Optional. A banner when a permission has gone.", comment: "Setting detail")
        }
    }

    @ViewBuilder
    private func pill(_ permission: AccessPermission, isLeaving: Bool) -> some View {
        let subject = Self.title(permission)
        switch permission {
        case .screenRecording:
            SettingsPill(StatusWord.permission(granted: facts.screenRecordingAllowed, required: true), subject: subject)
        case .accessibility:
            SettingsPill(StatusWord.permission(granted: facts.accessibilityAllowed, required: false), subject: subject)
        case .browsers:
            // F6: one pill whose words change, so the change crossfades rather than swapping.
            if let words = browsersPill(isLeaving: isLeaving) {
                SettingsPill(text: words.text, kind: words.kind, subject: subject)
            }
        case .notifications:
            SettingsPill(text: notificationsPill.text, kind: notificationsPill.kind, subject: subject)
        }
    }

    private func browsersPill(isLeaving: Bool) -> (text: String, kind: SettingsPill.Kind)? {
        if isLeaving, facts.browsers == .allowed { return (StatusWord.allowed.text, StatusWord.allowed.tone) }
        guard let pill = AccessCopy.browsersPill(browsers) else { return nil }
        return (pill.text, pill.allowed ? .ok : (skipBrowsers ? .off : .need))
    }

    private var notificationsPill: (text: String, kind: SettingsPill.Kind) {
        switch model.notifications {
        case .authorized, .provisional: return (StatusWord.allowed.text, StatusWord.allowed.tone)
        case .denied: return (StatusWord.off.text, StatusWord.off.tone)
        default: return (String(localized: "Not asked", comment: "Pill"), .off)
        }
    }

    /// The row's one button, or nothing when there is nothing to press.
    @ViewBuilder
    private func action(_ permission: AccessPermission, _ facts: AccessFacts) -> some View {
        switch permission {
        case .screenRecording:
            if !facts.screenRecordingAllowed {
                switch screenRecordingStep {
                case .allow:
                    stepButton(String(localized: "Allow\u{2026}", comment: "Button"), primary: true) {
                        model.requestScreenRecording()
                    }
                case .relaunch:
                    stepButton(ScreenRecordingCopy.relaunchLabel, primary: true) { model.relaunch() }
                case .openSystemSettings:
                    stepButton(String(localized: "Open System Settings", comment: "Button"), primary: true) {
                        ScreenCaptureService.openScreenRecordingSettings()
                    }
                }
            }
        case .accessibility:
            if !facts.accessibilityAllowed {
                stepButton(String(localized: "Open System Settings", comment: "Button")) { model.requestAccessibility() }
            }
        case .browsers:
            if let browser = browsers.first(where: { $0.status.canRequest }) {
                stepButton(asking == browser.bundleID
                    ? String(localized: "Waiting for macOS…", comment: "Button")
                    : L10n.format("Ask macOS for %@…", browser.name)
                ) { ask(browser) }
                    .disabled(asking != nil)
            } else if browsers.contains(where: { $0.status == .denied }) {
                stepButton(String(localized: "Open System Settings", comment: "Button")) { AutomationPermission.openSettings() }
            }
        case .notifications:
            switch model.notifications {
            case .authorized, .provisional:
                EmptyView()
            case .denied:
                stepButton(String(localized: "Open System Settings", comment: "Button")) { Notifier.openSettings() }
            default:
                stepButton(String(localized: "Ask macOS for notifications\u{2026}", comment: "Button")) {
                    model.requestNotifications()
                }
            }
        }
    }

    /// The one button. Its label crossfades when the step advances, and its width springs on
    /// `lift` (the row's animation), so Allow… turning into Relaunch Daytrace reads as one control.
    private func stepButton(_ label: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).contentTransition(.opacity)
        }
        .buttonStyle(primary ? .settingsPrimary : .settings)
    }

    // MARK: Actions

    /// "Not now" / "Remind me": the old "Don't remind me" switches' keys, moved onto the row.
    private func setSkipped(_ permission: AccessPermission, _ skip: Bool) {
        let key = permission == .accessibility ? AppModel.skipAccessibilityAdvisoryKey : AppModel.skipBrowserAdvisoryKey
        withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) {
            if permission == .accessibility { skipAccessibility = skip } else { skipBrowsers = skip }
        }
        model.setSkipped(key, skip)
        model.refreshSettingsHealth()
    }

    /// Raises one browser's consent dialog, off the main thread, and moves that row's badge and
    /// the status line when it is answered — no relaunch.
    @MainActor private func ask(_ browser: AutomationPermission.BrowserStatus) {
        asking = browser.bundleID
        Task {
            let status = await AutomationPermission.request(forBundleID: browser.bundleID)
            browsers = AutomationPermission.applying(status, toBundleID: browser.bundleID, in: browsers)
            asking = nil
            model.refreshSettingsHealth()
            if status == .allowed {
                model.settingsToast(L10n.format("%@ now shares page addresses", browser.name))
            }
        }
    }
}
