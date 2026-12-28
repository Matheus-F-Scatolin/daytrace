import AppKit
import SwiftUI
import WorklensCore

/// Settings → Connections (#286): the ways of summarizing, Claude and Codex as clients of Daytrace,
/// and the context sources — Granola and Google Calendar since #285.
///
/// From the old window: `AccountsSection` (the keys, never shown masked here), the Claude pane's
/// two clients, and the Integrations pane's cards and Google account. The sync interval, where
/// the Google sign-in is kept and the "Another MCP client" JSON went to Advanced.
struct ConnectionsSection: View {
    @ObservedObject var model: AppModel
    @StateObject private var integrations: IntegrationsModel
    /// The app's own, not the page's: a Connect waiting for Claude Desktop to quit goes on
    /// waiting after you leave Settings (UX 41).
    @ObservedObject private var desktop: MCPClientModel
    @StateObject private var code: MCPClientModel
    @StateObject private var codex: MCPClientModel

    init(model: AppModel) {
        self.model = model
        _integrations = StateObject(wrappedValue: IntegrationsModel(app: model))
        desktop = model.claudeDesktop
        _code = StateObject(wrappedValue: MCPClientModel(app: model, client: .claudeCode))
        _codex = StateObject(wrappedValue: MCPClientModel(app: model, client: .codex))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            // A1: only the ways in the order; the rest are behind "Connect …" under it.
            let rows = SummaryOrder.rows(model.config)
            SettingsGroup(
                String(localized: "Summaries", comment: "Settings group"),
                note: SummaryOrder.note(rows)
            ) {
                SummaryOrderList(model: model) { provider in
                    if provider.tool == nil {
                        if let row = model.accountRows.first(where: { $0.provider == .gemini }) {
                            GeminiOrderRow(model: model, row: row)
                        }
                    } else {
                        PlanOrderRow(model: model, provider: provider)
                    }
                }
                SummaryConnectMore(rows: rows)
            }
            .settingsAnchor(.providers, model: model, cornerRadius: ReaderTheme.Radius.field)

            SettingsGroup(
                String(localized: "Use Daytrace from Claude or Codex", comment: "Settings group"),
                note: String(localized: "Ask about your day. They read your Daytrace data on this Mac and never change it.", comment: "Settings note")
            ) {
                AssistantRow(model: model, client: desktop)
                AssistantRow(model: model, client: code)
                AssistantRow(model: model, client: codex)
            }
            .settingsAnchor(.assistants, model: model, cornerRadius: ReaderTheme.Radius.field)

            SourcesGroup(model: model, integrations: integrations)
                .settingsAnchor(.sources, model: model, cornerRadius: ReaderTheme.Radius.field)
        }
        .task {
            model.refreshSubscriptionStatuses()
            await integrations.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshSubscriptionStatuses()
        }
        .onChange(of: model.configGeneration) { _, _ in
            Task { await integrations.refresh() }
        }
    }
}

// MARK: - A provider glyph

/// The small bordered square in front of a connection's name: the service's own mark when it
/// has one, a symbol otherwise.
struct ConnectionGlyph: View {
    private let systemName: String?
    private let brand: BrandMark?

    init(systemName: String) {
        self.systemName = systemName
        brand = nil
    }

    init(brand: BrandMark) {
        systemName = nil
        self.brand = brand
    }

    var body: some View {
        Group {
            if let brand {
                Image(nsImage: brand.image)
                    .resizable()
                    .renderingMode(brand.isTemplate ? .template : .original)
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 18, height: 18)
                    .foregroundStyle(ReaderTheme.text)
            } else if let systemName {
                Image(systemName: systemName)
                    .font(ReaderTheme.Size.control)
                    .foregroundStyle(ReaderTheme.muted)
            }
        }
        .frame(width: 30, height: 30)
        .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.field).fill(ReaderTheme.canvas))
        .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.field).strokeBorder(ReaderTheme.line))
        .accessibilityHidden(true)
    }
}

// MARK: - Use Daytrace from Claude or Codex

/// Claude Desktop, Claude Code or Codex: whether Daytrace is in its MCP configuration. Connect
/// writes the client's own file after copying it aside. Disconnect for Claude Code and Codex
/// acts at once, with Undo; Claude Desktop's asks first, inline, because Undo cannot write the
/// entry back while that app is open. Pressed while it is open, Claude Desktop's Connect and
/// Disconnect wait for it to quit, with Cancel (UX 41); Daytrace never quits it.
private struct AssistantRow: View {
    @ObservedObject var model: AppModel
    @ObservedObject var client: MCPClientModel
    @State private var confirmingDisconnect = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var connected: Bool { client.canDisconnect }

    private var pointsHere: Bool {
        if case .pointsHere = client.health { return true }
        return false
    }

    /// Not installed, Connected (a check under it keeps the pill and spins in the gap ahead of
    /// it, so nothing shifts, D4), or Needs reconnecting for an entry of ours that points at
    /// another copy. None when a Connect button says it already (UX 43).
    @ViewBuilder
    private var clientPill: some View {
        if !client.claudeInstalled {
            SettingsPill(text: String(localized: "Not installed", comment: "Pill"), kind: .off)
        } else if connected {
            let status: StatusWord = pointsHere ? .connected : .needsReconnecting
            SettingsPill(text: status.text, kind: status.tone)
                .pillSpinner(pointsHere && client.busy)
                .transition(.opacity)
        }
    }

    var body: some View {
        ConnectionRowStack {
            SettingsRow(
                client.client.title,
                detail: detail,
                note: rowNote,
                detailTone: client.justConnected && client.wish == nil ? .ok : .muted,
                leading: { ConnectionGlyph(brand: client.client == .codex ? .openAI : .claude) }
            ) {
                clientPill
                if !client.claudeInstalled {
                    if let download = client.client.downloadURL {
                        Link(L10n.format("Get %@", client.client.title), destination: download)
                            .font(ReaderTheme.Size.control)
                            .foregroundStyle(ReaderTheme.accentInk)
                    }
                } else if client.wish != nil {
                    Button(String(localized: "Cancel", comment: "Button")) { client.cancelWish() }
                        .buttonStyle(SummaryQuietButtonStyle())
                        .transition(.opacity)
                } else if connected {
                    if !pointsHere {
                        // An entry of ours that points at another copy, an older build or a path
                        // that moved: say so, and offer the one fix.
                        connectButton(client.actionTitle)
                    }
                    more.transition(.opacity)
                } else {
                    connectButton(String(localized: "Connect", comment: "Button"))
                        .help(String(localized: "Daytrace copies that app's settings file aside, then adds only its own entry. Nothing else in it changes.", comment: "Alert body"))
                }
            }
            .animation(Theme.Motion.crossfade, value: client.wish)
            .animation(Theme.Motion.crossfade, value: connected)
        } tail: {
            if client.offersOpen, connected, !client.claudeRunning {
                Button(L10n.format("Open %@", client.client.title)) { client.openClient() }
                    .buttonStyle(.settingsLink)
                    .padding(.leading, 42)
                    .padding(.bottom, 12)
                    .transition(.connectionReveal(reduceMotion: reduceMotion))
            }
            if confirmingDisconnect {
                ConnectionConfirmStrip(
                    question: L10n.format("Disconnect Daytrace from %@?", client.client.title),
                    cancel: { setConfirming(false) },
                    confirm: {
                        setConfirming(false)
                        Task {
                            if await client.disconnect() {
                                model.settingsToast(L10n.format("%@ disconnected", client.client.title))
                            }
                        }
                    }
                )
            }
        }
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: client.offersOpen)
        .task { client.arrive() }
    }

    /// Connect or Reconnect, live whether Claude Desktop is open or not (UX 41), with a spinner
    /// inside it, at its own size, while it writes.
    private func connectButton(_ title: String) -> some View {
        Button {
            Task { await client.install() }
        } label: {
            BusyButtonLabel(title: title, busy: client.busy)
        }
        .buttonStyle(.settingsPrimary)
        .disabled(client.busy)
        .transition(.opacity)
    }

    private var more: some View {
        ConnectionMoreMenu(name: client.client.title) {
            if client.configFileExists {
                Button(String(localized: "Show its settings file", comment: "Menu item")) { client.showFile() }
            }
            if case .pointsHere = client.health {
                Button(client.actionTitle) { Task { await client.check() } }
            }
            Divider()
            Button(String(localized: "Disconnect", comment: "Button")) { disconnect() }
                .disabled(client.busy)
        }
    }

    private func setConfirming(_ value: Bool) {
        withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) { confirmingDisconnect = value }
    }

    private func disconnect() {
        guard client.client != .claudeDesktop else { return setConfirming(true) }
        Task {
            guard await client.disconnect() else { return }
            let client = client
            model.settingsToast(L10n.format("%@ disconnected", client.client.title)) {
                Task { await client.install() }
                // It has not finished; connecting says so itself when it does.
                return false
            }
        }
    }

    private var detail: String {
        if let wish = client.wish { return wish.line(client.client.title) }
        if client.justConnected { return String(localized: "Connected just now", comment: "Setting detail") }
        switch (client.client, connected) {
        case (.claudeDesktop, true):
            return String(localized: "Available in every new chat.", comment: "Setting detail")
        case (.claudeCode, true), (.codex, true):
            return String(localized: "Available in every new session.", comment: "Setting detail")
        case (.claudeDesktop, false):
            return String(localized: "Adds Daytrace to your Claude Desktop settings.", comment: "Setting detail")
        case (.claudeCode, false):
            return String(localized: "Adds Daytrace to your Claude Code settings.", comment: "Setting detail")
        case (.codex, false):
            return String(localized: "Adds Daytrace to your Codex settings.", comment: "Setting detail")
        }
    }

    /// What the client model has to say, most important first: a failure, then what to do next.
    /// "Open Claude Desktop to use it." is the Open button under the row instead (B6).
    private var rowNote: SettingsRowNote? {
        if let problem = client.problem { return SettingsRowNote(text: problem, tone: .attention) }
        if client.offersOpen, !client.claudeRunning { return nil }
        if let note = client.note { return SettingsRowNote(text: note) }
        return nil
    }
}

// MARK: - Sources

/// Granola and Google Calendar, then the Google account Calendar signs in with.
private struct SourcesGroup: View {
    @ObservedObject var model: AppModel
    @ObservedObject var integrations: IntegrationsModel
    @State private var setupSource: ContextSource?
    @State private var deletePlan: IntegrationRemoval.Plan?
    /// The source whose Disconnect is asking, inline, under its row (B4).
    @State private var confirming: ContextSource?
    /// The source being disconnected, once that has run past the quiet delay (UX 43).
    @State private var disconnecting: ContextSource?
    /// The source whose Disconnect failed: its row says so and offers it again.
    @State private var disconnectFailed: ContextSource?
    /// For a moment after the browser said yes, the Calendar row's new line is green (B5).
    @State private var googleJustConnected = false
    @State private var googleJustConnectedReset: Task<Void, Never>?
    /// The source whose key field is open under its row (B3).
    @State private var keyEntry: ContextSource?
    /// A saved key being asked again from ⋯ → Test key (B3), and what the source said.
    @State private var testingKey: ContextSource?
    @State private var keyCheck: KeyCheck?
    @State private var keyCheckReset: Task<Void, Never>?
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SettingsGroup(
            String(localized: "Sources", comment: "Settings group"),
            note: String(localized: "Meetings and notes that make your timeline more specific.", comment: "Settings note")
        ) {
            ForEach(integrations.cards) { card in
                sourceRow(card)
            }
        }
        .onChange(of: integrations.google) { old, new in
            guard old == .connecting, case .connected = new else { return }
            flashGoogleConnected()
        }
        // A refused Test key stays under the row only until a sync answers for that key again.
        .onChange(of: integrations.justSynced) { _, synced in
            if let synced, keyCheck?.source == synced { clearKeyCheck() }
            if let synced, disconnectFailed == synced { disconnectFailed = nil }
        }
        .sheet(item: $setupSource) { source in
            IntegrationSetupSheet(model: model, integrations: integrations, source: source)
        }
        .confirmationDialog(
            String(localized: "Delete everything Daytrace synced from this source?", comment: "Alert"),
            isPresented: Binding(get: { deletePlan != nil }, set: { if !$0 { deletePlan = nil } }),
            presenting: deletePlan
        ) { plan in
            Button(L10n.format("Delete %@", plan.summary), role: .destructive) {
                Task { await integrations.deleteSyncedData(plan) }
                deletePlan = nil
            }
            Button(String(localized: "Cancel", comment: "Button"), role: .cancel) { deletePlan = nil }
        } message: { plan in
            Text(L10n.format("This removes %@ from this Mac and redraws those days. It does not disconnect the source.", plan.summary))
        }
    }

    private func glyph(_ source: ContextSource) -> String {
        source == .calendar ? "calendar" : "note.text"
    }

    private func sourceRow(_ card: IntegrationCard) -> some View {
        let calendar = card.source == .calendar ? calendarRow(card) : nil
        return ConnectionRowStack {
            SettingsRow(
                // B5: "Calendar" above a line that names where it reads, not "Google Calendar"
                // above "This Mac's calendars".
                rowName(card),
                detail: calendar?.detail ?? detail(card),
                note: showsDisconnectFailed(card)
                    ? nil
                    : calendar.map { row in row.note.map { SettingsRowNote(text: $0, tone: .attention) } ?? note(card) } ?? note(card),
                detailTone: justWorked(card) ? .ok : .muted,
                leading: { ConnectionGlyph(systemName: glyph(card.source)) }
            ) {
                if disconnecting == card.source {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                        .frame(width: 12, height: 12)
                        .transition(.opacity)
                        .accessibilityLabel(String(localized: "Working", comment: "VoiceOver"))
                }
                if let calendar {
                    calendarControls(card, calendar)
                } else {
                    sourceControls(card)
                }
            }
            .animation(Theme.Motion.crossfade, value: disconnecting)
            .animation(Theme.Motion.crossfade, value: card.isConfigured)
        } tail: {
            if showsDisconnectFailed(card) {
                ControlsRow {
                    Text(IntegrationRemoval.failedLine(card.source))
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                } controls: {
                    Button(String(localized: "Try again", comment: "Button")) { Task { await disconnect(card) } }
                        .buttonStyle(.settingsLink)
                }
                .padding(.leading, 42)
                .padding(.bottom, 12)
                .transition(.connectionReveal(reduceMotion: reduceMotion))
            }
            if let calendar, calendar.waiting {
                GoogleWaitingStrip(
                    reopen: { Task { await integrations.reopenGoogleConsent() } },
                    cancel: { Task { await integrations.cancelGoogleConnect() } }
                )
                .transition(.connectionReveal(reduceMotion: reduceMotion))
            }
            if keyEntry == card.source, let field = inlineField(card) {
                SourceKeyField(
                    model: model, integrations: integrations, source: card.source, field: field,
                    replacing: card.isConfigured, close: { setKeyEntry(nil) }
                )
                .transition(.connectionReveal(reduceMotion: reduceMotion))
            }
            if confirming == card.source {
                ConnectionConfirmStrip(
                    question: disconnectQuestion(card),
                    cancel: { setConfirming(nil) },
                    confirm: {
                        setConfirming(nil)
                        Task { await disconnect(card) }
                    }
                )
            }
        }
        // The sign-in moving on (the strip opening, the pill and the address arriving) springs
        // into place, or only fades under Reduce Motion.
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: integrations.google)
    }

    /// The failure line stands only while the source is still connected: gone by another route, its
    /// "still saved" would be wrong.
    private func showsDisconnectFailed(_ card: IntegrationCard) -> Bool {
        disconnectFailed == card.source && card.isConfigured
    }

    /// Disconnect answers like every other one (UX 43): a toast once it is out, a line and Try
    /// again when it is not, and a spinner only when it takes a while.
    private func disconnect(_ card: IntegrationCard) async {
        let layout = Theme.Motion.animation(.layout, reduceMotion: reduceMotion)
        withAnimation(layout) { disconnectFailed = nil }
        let slow = Task {
            try? await Task.sleep(for: .seconds(MotionToken.quietDelay))
            if !Task.isCancelled { disconnecting = card.source }
        }
        let outcome = await integrations.disconnect(card.source)
        slow.cancel()
        disconnecting = nil
        switch outcome {
        case .disconnected:
            model.settingsToast(L10n.format("%@ disconnected", rowName(card)))
        case .failed:
            withAnimation(layout) { disconnectFailed = card.source }
            model.settingsAnnounce(IntegrationRemoval.failedLine(card.source))
        case .elsewhere:
            break
        }
    }

    private func justWorked(_ card: IntegrationCard) -> Bool {
        integrations.justSynced == card.source
            || keyCheck?.worked(card.source) == true
            || (card.source == .calendar && googleJustConnected)
    }

    private static func pillWord(_ card: IntegrationCard) -> (text: String, kind: SettingsPill.Kind) {
        switch card.state {
        case .notSetUp: return (StatusWord.notConnected.text, StatusWord.notConnected.tone)
        case .connected: return (StatusWord.connected.text, StatusWord.connected.tone)
        default: return (card.statusText, .need)
        }
    }

    private static func pillWord(_ row: CalendarRow) -> (text: String, kind: SettingsPill.Kind) {
        switch row.pill {
        case .connected: return (StatusWord.connected.text, StatusWord.connected.tone)
        case .notConnected: return (StatusWord.notConnected.text, StatusWord.notConnected.tone)
        case let .needs(text): return (text, .need)
        }
    }

    @ViewBuilder
    private func sourceControls(_ card: IntegrationCard) -> some View {
                // F6: one pill for the source's state, so a change crossfades. None beside a
                // Connect button, which says it already (UX 43).
                if card.state != .notSetUp {
                    let word = Self.pillWord(card)
                    SettingsPill(text: word.text, kind: word.kind)
                        .transition(.opacity)
                }
                switch card.state {
                case .notSetUp:
                    if inlineField(card) != nil {
                        // The key goes in right here, under the row; no window follows, so no
                        // ellipsis (B3). The button steps aside while the field is open.
                        let open = keyEntry == card.source
                        Button(String(localized: "Connect", comment: "Button")) { setKeyEntry(card.source) }
                            .buttonStyle(.settingsPrimary)
                            .opacity(open ? 0 : 1)
                            .scaleEffect(open && !reduceMotion ? 0.96 : 1)
                            .disabled(open)
                            .accessibilityHidden(open)
                            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: open)
                    } else {
                        // A key set outside Daytrace: the sheet says where it comes from.
                        Button(String(localized: "Connect…", comment: "Button")) { setupSource = card.source }
                            .buttonStyle(.settingsPrimary)
                    }
                default:
                    syncButton(card)
                    more(card)
                }
    }

    // MARK: Calendar, one row whichever way it reads (B5)

    private func calendarRow(_ card: IntegrationCard) -> CalendarRow {
        let grant: CalendarRow.Grant
        switch integrations.google {
        case .notConfigured: grant = .notConfigured
        case .disconnected: grant = .disconnected
        case .connecting: grant = .connecting
        case let .connected(email): grant = .connected(email: email)
        case let .failed(message): grant = .failed(message)
        }
        return CalendarRow.make(
            card: card, macGranted: integrations.macCalendar == .granted,
            grant: grant, needsReconnect: integrations.googleNeedsReconnect
        )
    }

    /// The pill, the one action the path needs (or Sync now), and ⋯. While the browser is open
    /// the action steps aside for the strip under the row.
    @ViewBuilder
    private func calendarControls(_ card: IntegrationCard, _ row: CalendarRow) -> some View {
        // F6: one pill whose words follow the row, so a change crossfades. None beside a Connect
        // button, which says it already (UX 43).
        if !(row.pill == .notConnected && !row.waiting && (row.action == .setUp || row.action == .connectGoogle)) {
            let word = Self.pillWord(row)
            SettingsPill(text: word.text, kind: word.kind)
                .transition(.opacity)
        }
        if !row.waiting {
            switch row.action {
            case .setUp:
                Button(String(localized: "Connect…", comment: "Button")) { setupSource = card.source }
                    .buttonStyle(.settingsPrimary)
            case .connectGoogle:
                Button(String(localized: "Connect Google…", comment: "Button")) { Task { await integrations.connectGoogle() } }
                    .buttonStyle(.settingsPrimary)
                    .transition(.opacity)
            case .reconnect:
                Button(String(localized: "Reconnect", comment: "Button")) { Task { await integrations.connectGoogle() } }
                    .buttonStyle(.settingsPrimary)
                    .transition(.opacity)
            case .tryAgain:
                Button(String(localized: "Try again", comment: "Button")) { Task { await integrations.connectGoogle() } }
                    .buttonStyle(.settings)
                    .transition(.opacity)
            case .none:
                if card.isConfigured { syncButton(card) }
            }
        }
        if card.isConfigured {
            more(card)
        } else if row.action != .setUp {
            // Signed out of Google Cloud: the sheet is still where this Mac's calendars are offered.
            ConnectionMoreMenu(name: CalendarRow.title) {
                Button(card.setUpTitle) { setupSource = card.source }
            }
        }
    }

    private func flashGoogleConnected() {
        googleJustConnected = true
        googleJustConnectedReset?.cancel()
        googleJustConnectedReset = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            googleJustConnected = false
        }
    }

    private func setConfirming(_ source: ContextSource?) {
        withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) {
            confirming = source
            if source != nil {
                keyEntry = nil
                disconnectFailed = nil
            }
        }
    }

    // MARK: A key typed into the row (B3)

    /// The field a row takes its key in, when it has one and Daytrace may write it.
    private func inlineField(_ card: IntegrationCard) -> IntegrationField? {
        guard let field = IntegrationKeyEntry.field(for: card.source),
              model.configProvenance.source(of: field.key).isWritableInApp
        else { return nil }
        return field
    }

    private func setKeyEntry(_ source: ContextSource?) {
        if source != nil { clearKeyCheck() }
        withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) {
            keyEntry = source
            if source != nil { confirming = nil }
        }
    }

    /// What the source said the last time its saved key was asked, for a moment when it worked
    /// and until the next thing you do when it did not.
    struct KeyCheck {
        let source: ContextSource
        let outcome: IntegrationTester.Outcome

        func worked(_ other: ContextSource) -> Bool {
            guard other == source, case .ok = outcome else { return false }
            return true
        }
    }

    private func detail(_ card: IntegrationCard) -> String {
        if testingKey == card.source { return String(localized: "Checking\u{2026}", comment: "Setting detail") }
        if keyCheck?.worked(card.source) == true {
            return String(localized: "Key works · checked just now", comment: "Setting detail")
        }
        return card.rowDetail
    }

    private func note(_ card: IntegrationCard) -> SettingsRowNote? {
        if let keyCheck, keyCheck.source == card.source, !keyCheck.worked(card.source) {
            return SettingsRowNote(text: keyCheck.outcome.line, tone: .attention)
        }
        return card.warnings.first.map { SettingsRowNote(text: $0, tone: .attention) }
    }

    private func clearKeyCheck() {
        keyCheckReset?.cancel()
        keyCheck = nil
    }

    /// ⋯ → Test key: asks the source with the key already saved, so a key that stopped working
    /// can be checked without pasting it again. Nothing is written.
    private func testKey(_ card: IntegrationCard) async {
        guard let field = IntegrationSetup.fields(for: card.source).first,
              let stored = IntegrationSetup.storedValue(field, in: model.config)
        else { return }
        clearKeyCheck()
        testingKey = card.source
        let outcome = await model.testIntegration(card.source, credential: stored)
        testingKey = nil
        keyCheck = KeyCheck(source: card.source, outcome: outcome)
        let said = keyCheck?.worked(card.source) == true
            ? String(localized: "Key works · checked just now", comment: "Setting detail")
            : outcome.line
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: said])
        guard case .ok = outcome else { return }
        keyCheckReset = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            keyCheck = nil
        }
    }

    /// Both forget something Daytrace cannot put back: Granola's key, Calendar's Google sign-in.
    private func disconnectQuestion(_ card: IntegrationCard) -> String {
        switch card.source {
        case .granola:
            return String(localized: "Forget your Granola key? Daytrace stops syncing it.", comment: "Inline confirm")
        case .calendar:
            return String(localized: "Disconnect Calendar? Daytrace stops reading your Google calendars.", comment: "Inline confirm")
        }
    }

    /// Calendar reading this Mac's calendars: no app can take back its own grant, so its last item
    /// opens System Settings instead of pretending to disconnect.
    private func turnsOffInSystemSettings(_ card: IntegrationCard) -> Bool {
        card.source == .calendar && integrations.macCalendar == .granted
    }

    /// Only the row that asked says "Syncing…" (B8). The others wait for it, and say so, because
    /// one sync runs at a time.
    @ViewBuilder
    private func syncButton(_ card: IntegrationCard) -> some View {
        if integrations.isSyncing(card.source) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 12, height: 12)
                Text(String(localized: "Syncing…", comment: "Button"))
            }
            .font(ReaderTheme.Size.control)
            .foregroundStyle(ReaderTheme.muted)
            .transition(.opacity)
            .accessibilityElement(children: .combine)
        } else {
            Button(String(localized: "Sync now", comment: "Button")) {
                Task { await integrations.syncNow(card.source) }
            }
            .buttonStyle(.settingsLink)
            .disabled(integrations.isSyncing, because: syncWaitReason)
            .transition(.opacity)
        }
    }

    private var syncWaitReason: String {
        guard let source = integrations.syncingSource,
              let name = integrations.cards.first(where: { $0.source == source }).map(rowName)
        else { return String(localized: "Waits for the sync that is running to finish", comment: "Tooltip") }
        return L10n.format("Waits for %@ to finish syncing", name)
    }

    /// The name a source's row goes by: the Calendar row's own (B5), the source's for the rest.
    private func rowName(_ card: IntegrationCard) -> String {
        card.source == .calendar ? CalendarRow.title : card.displayName
    }

    private func more(_ card: IntegrationCard) -> some View {
        ConnectionMoreMenu(name: rowName(card)) {
            if IntegrationSetup.isTestable(card.source), card.isConfigured {
                Button(String(localized: "Test key", comment: "Menu item")) { Task { await testKey(card) } }
                    .disabled(testingKey != nil)
            }
            if inlineField(card) != nil {
                Button(String(localized: "Change key", comment: "Menu item")) { setKeyEntry(card.source) }
            } else {
                Button(card.setUpTitle) { setupSource = card.source }
            }
            Button(String(localized: "Delete synced data…", comment: "Button")) {
                Task { await offerDelete(card) }
            }
            if !turnsOffInSystemSettings(card) {
                Button(IntegrationRemoval.revokeTitle(for: card.source)) {
                    openURL(IntegrationRemoval.revokeURL(for: card.source))
                }
            }
            Divider()
            if turnsOffInSystemSettings(card) {
                Button(String(localized: "Turn off in System Settings…", comment: "Menu item")) {
                    Task { await integrations.disconnect(card.source) }
                }
            } else {
                Button(String(localized: "Disconnect", comment: "Button")) { setConfirming(card.source) }
            }
        }
    }

    private func offerDelete(_ card: IntegrationCard) async {
        guard let plan = await integrations.plan(card.source) else {
            model.note(error: "Could not read what \(card.displayName) has synced.")
            return
        }
        guard !plan.isEmpty else {
            model.settingsToast(L10n.format("Nothing synced from %@ to delete", card.displayName))
            return
        }
        deletePlan = plan
    }
}
