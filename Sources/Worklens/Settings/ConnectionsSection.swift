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
    @StateObject private var desktop: MCPClientModel
    @StateObject private var code: MCPClientModel
    @StateObject private var codex: MCPClientModel

    init(model: AppModel) {
        self.model = model
        _integrations = StateObject(wrappedValue: IntegrationsModel(app: model))
        _desktop = StateObject(wrappedValue: MCPClientModel(app: model, client: .claudeDesktop))
        _code = StateObject(wrappedValue: MCPClientModel(app: model, client: .claudeCode))
        _codex = StateObject(wrappedValue: MCPClientModel(app: model, client: .codex))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            SettingsGroup(
                String(localized: "Summaries", comment: "Settings group"),
                note: String(localized: "How each screenshot gets its one-line summary. Daytrace tries the connected ones in this order.", comment: "Settings note")
            ) {
                ForEach(model.summaryRowOrder, id: \.self) { provider in
                    if provider.tool == nil {
                        if let row = model.accountRows.first(where: { $0.provider == .gemini }) {
                            ProviderRow(model: model, row: row)
                        }
                    } else {
                        SubscriptionRow(model: model, provider: provider)
                    }
                }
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
                    .foregroundStyle(ReaderTheme.ink)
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

// MARK: - Summaries

/// "Try earlier" and "Try later" in a listed provider's ⋯ menu: the order Daytrace tries them in.
/// Only when two or more are listed, and only on a listed row.
private struct SummaryOrderItems: View {
    @ObservedObject var model: AppModel
    let provider: SummaryProvider

    var body: some View {
        let listed = SummaryProviders.listed(model.config)
        if listed.count > 1, let index = listed.firstIndex(of: provider) {
            Button(String(localized: "Try earlier", comment: "Menu item")) { model.moveSummaryProvider(provider, by: -1) }
                .disabled(index == 0)
            Button(String(localized: "Try later", comment: "Menu item")) { model.moveSummaryProvider(provider, by: 1) }
                .disabled(index == listed.count - 1)
        }
    }
}

/// What went wrong the last time, or a sign-in that ends inside the week: the only things worth a
/// second line under a row whose pill and one fact already say where it stands (B4).
@MainActor
private func summaryRowNote(_ model: AppModel, _ connection: SummaryConnection) -> SettingsRowNote? {
    if let problem = model.summaryRowProblem(connection.provider) {
        return SettingsRowNote(text: problem.text, tone: .attention)
    }
    if let ends = connection.expiryWarning(timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent) {
        return SettingsRowNote(text: ends, tone: .attention)
    }
    return nil
}

/// The row's one fact (B4): what it summarizes with, and when it last did.
@MainActor
private func summaryRowDetail(_ model: AppModel, _ connection: SummaryConnection) -> String {
    connection.shortStateLine(
        lastSummary: model.lastSummaryByProvider[connection.provider.rawValue],
        timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent
    )
}

/// Claude or ChatGPT through the command on this Mac. Connect asks the command whether it is
/// signed in with a plan and adds it to `SUMMARY_PROVIDERS`; Disconnect takes it out again at once,
/// with Undo, and leaves the command signed in. The sign-in itself is the person's, in Terminal.
private struct SubscriptionRow: View {
    @ObservedObject var model: AppModel
    let provider: SummaryProvider
    @State private var connecting = false
    @State private var copied = false

    private var connection: SummaryConnection {
        SummaryConnection.make(
            provider, config: model.config, status: provider.tool.flatMap { model.subscriptionStatuses[$0] }
        )
    }

    var body: some View {
        let connection = connection
        ConnectionRowStack {
            SettingsRow(
                connection.title,
                detail: summaryRowDetail(model, connection),
                note: summaryRowNote(model, connection),
                leading: { ConnectionGlyph(brand: provider == .claude ? .claude : .openAI) }
            ) {
                if connecting { ProgressView().controlSize(.small) }
                switch connection.state {
                case .connected:
                    SettingsPill(.connected)
                    more(connection)
                case .ready:
                    SettingsPill(.notConnected)
                    Button(String(localized: "Connect", comment: "Button"), action: connect)
                        .buttonStyle(.settingsPrimary)
                        .disabled(connecting)
                case .signedOut, .notSubscription:
                    // A provider Daytrace is still trying has lapsed and needs you; one it is not
                    // is simply not connected yet.
                    SettingsPill(
                        StatusWord.account(connected: false, lapsed: connection.listed),
                        pulses: connection.listed
                    )
                    if let command = connection.loginCommand {
                        Button(copied
                            ? String(localized: "Copied", comment: "Button")
                            : String(localized: "Copy sign-in command", comment: "Button")) {
                            model.copySignInCommand(command)
                            copied = true
                        }
                        .buttonStyle(.settings)
                        .help(command)
                    }
                    if connection.listed || model.summaryRowProblem(provider)?.help != nil { more(connection) }
                case .notInstalled:
                    SettingsPill(text: String(localized: "Not installed", comment: "Pill"), kind: .off)
                    if let install = SetupLinks.install(provider) {
                        Link(
                            provider == .claude ? SetupCopy.installClaudeLabel : SetupCopy.installCodexLabel,
                            destination: install
                        )
                        .font(ReaderTheme.Size.control)
                        .foregroundStyle(ReaderTheme.accentInk)
                    }
                    if connection.listed { more(connection) }
                case .checking, .needsKey:
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    private func more(_ connection: SummaryConnection) -> some View {
        ConnectionMoreMenu(name: connection.title) {
            if connection.listed { SummaryOrderItems(model: model, provider: provider) }
            if let help = model.summaryRowProblem(provider)?.help {
                Button(String(localized: "Learn more\u{2026}", comment: "Button")) { model.openTroubleshooting(help) }
            }
            if connection.listed {
                Divider()
                Button(String(localized: "Disconnect", comment: "Button")) {
                    model.disconnectSummaryProviderUndoably(provider)
                }
            }
        }
    }

    private func connect() {
        connecting = true
        Task {
            await model.connectSummaryProvider(provider)
            connecting = false
        }
    }
}

/// Gemini: a pill and a ⋯ menu with Change key and Disconnect. The key itself is never drawn,
/// masked or not. Saving a key beside a connected plan adds Gemini to the order; Disconnect
/// forgets the key, so it asks first, inline.
private struct ProviderRow: View {
    @ObservedObject var model: AppModel
    let row: AccountRow
    @State private var editing = false
    @State private var confirming = false
    @State private var typed = ""
    @State private var caption: AccountCaption?
    @State private var verifying = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var name: String { "Gemini" }

    var body: some View {
        let connection = SummaryConnection.make(.gemini, config: model.config, status: nil)
        ConnectionRowStack {
            SettingsRow(
                connection.title,
                detail: summaryRowDetail(model, connection),
                note: note ?? summaryRowNote(model, connection),
                leading: { ConnectionGlyph(brand: .gemini) }
            ) {
                if editing {
                    SecureField("AIza…", text: $typed)
                        .textFieldStyle(SettingsFieldStyle(width: 180))
                        .focused($focused)
                        .onSubmit(save)
                        .onExitCommand(perform: cancel)
                        .accessibilityLabel(L10n.format("%@ key", name))
                    Button(String(localized: "Save", comment: "Button"), action: save)
                        .buttonStyle(.settingsPrimary)
                        .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button(String(localized: "Cancel", comment: "Button"), action: cancel)
                        .buttonStyle(.settings)
                } else if row.isSet {
                    if verifying {
                        ProgressView().controlSize(.small)
                    }
                    if connection.isConnected {
                        SettingsPill(.connected)
                    } else {
                        // A key that is saved but not in the order: one press puts it there.
                        SettingsPill(.notConnected)
                        Button(String(localized: "Connect", comment: "Button")) {
                            Task { await model.connectSummaryProvider(.gemini) }
                        }
                        .buttonStyle(.settingsPrimary)
                    }
                    if row.isEditable || row.isStored || connection.listed { more(connection) }
                } else {
                    SettingsPill(.notConnected)
                    if row.isEditable {
                        Button(String(localized: "Connect", comment: "Button"), action: begin)
                            .buttonStyle(.settingsPrimary)
                    }
                }
            }
        } tail: {
            if confirming {
                ConnectionConfirmStrip(
                    question: String(localized: "Forget your Gemini key? Daytrace stops using it.", comment: "Inline confirm"),
                    cancel: { withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) { confirming = false } },
                    confirm: disconnect
                )
            }
        }
    }

    private func more(_ connection: SummaryConnection) -> some View {
        ConnectionMoreMenu(name: connection.title) {
            if row.isEditable {
                Button(String(localized: "Change key", comment: "Menu item"), action: begin)
            }
            if connection.listed { SummaryOrderItems(model: model, provider: .gemini) }
            if row.isStored {
                Divider()
                Button(String(localized: "Disconnect", comment: "Button")) {
                    withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) { confirming = true }
                }
            }
        }
    }

    private var note: SettingsRowNote? {
        if let lock = model.settingLock(row.provider.envKey) { return SettingsRowNote(text: lock) }
        guard let caption else { return nil }
        return SettingsRowNote(text: caption.text, tone: caption.level == .ok || caption.level == .muted ? .muted : .attention)
    }

    private func begin() {
        typed = ""
        caption = nil
        confirming = false
        editing = true
        focused = true
    }

    private func cancel() {
        typed = ""
        editing = false
        caption = nil
    }

    /// One paste, one step (#246): save, say what the shape looks like, and ask the provider.
    private func save() {
        let entry = Accounts.entry(typed, for: row.provider)
        guard let value = entry.key else {
            caption = entry.caption
            return
        }
        do {
            try model.setCredential(row.provider, value)
            // The typed value goes as soon as it has been written.
            typed = ""
            editing = false
            caption = entry.caption
            if entry.verifies {
                verifying = true
                Task {
                    let answer = await model.verifyCredential(row.provider)
                    verifying = false
                    guard let answer else { return }
                    caption = Accounts.verdict(answer)
                    if answer.verdict == .accepted {
                        caption = nil
                        model.settingsToast(L10n.format("%@ key saved and verified", name))
                    }
                }
            } else {
                model.settingsToast(SettingsCopy.saved(L10n.format("%@ key", name)))
            }
        } catch {
            caption = AccountCaption("\(error)", .problem)
        }
    }

    private func disconnect() {
        do {
            try model.clearCredential(row.provider)
            withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) { confirming = false }
            editing = false
            caption = nil
            model.settingsToast(String(localized: "Gemini disconnected", comment: "Toast"))
        } catch {
            caption = AccountCaption("\(error)", .problem)
        }
    }
}

// MARK: - Use Daytrace from Claude or Codex

/// Claude Desktop, Claude Code or Codex: whether Daytrace is in its MCP configuration. Connect
/// writes the client's own file after copying it aside. Disconnect for Claude Code and Codex
/// acts at once, with Undo; Claude Desktop's asks first, inline, because Undo cannot write the
/// entry back while that app is open.
private struct AssistantRow: View {
    @ObservedObject var model: AppModel
    @ObservedObject var client: MCPClientModel
    @State private var confirmingDisconnect = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var connected: Bool { client.canDisconnect }

    var body: some View {
        ConnectionRowStack {
            SettingsRow(
                client.client.title,
                detail: detail,
                note: rowNote,
                leading: { ConnectionGlyph(brand: client.client == .codex ? .openAI : .claude) }
            ) {
                if client.busy { ProgressView().controlSize(.small) }
                if !client.claudeInstalled {
                    SettingsPill(text: String(localized: "Not installed", comment: "Pill"), kind: .off)
                    if let download = client.client.downloadURL {
                        Link(L10n.format("Get %@", client.client.title), destination: download)
                            .font(ReaderTheme.Size.control)
                            .foregroundStyle(ReaderTheme.accentInk)
                    }
                } else if connected {
                    if case .pointsHere = client.health {
                        SettingsPill(.connected)
                    } else {
                        // An entry of ours that points at another copy, an older build or a path
                        // that moved: say so, and offer the one fix.
                        SettingsPill(.needsReconnecting)
                        Button(client.actionTitle) { Task { await client.install() } }
                            .buttonStyle(.settingsPrimary)
                            .disabled(client.busy)
                    }
                    more
                } else {
                    SettingsPill(.notConnected)
                    Button(String(localized: "Connect", comment: "Button")) { Task { await client.install() } }
                        .buttonStyle(.settingsPrimary)
                        .disabled(client.busy)
                        .help(String(localized: "Daytrace copies that app's settings file aside, then adds only its own entry. Nothing else in it changes.", comment: "Alert body"))
                }
            }
        } tail: {
            if confirmingDisconnect {
                ConnectionConfirmStrip(
                    question: L10n.format("Disconnect Daytrace from %@?", client.client.title),
                    cancel: { setConfirming(false) },
                    confirm: {
                        setConfirming(false)
                        Task {
                            await client.disconnect()
                            if client.problem == nil {
                                model.settingsToast(L10n.format("%@ disconnected", client.client.title))
                            }
                        }
                    }
                )
            }
        }
        .task { client.refresh() }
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
            await client.disconnect()
            guard client.problem == nil else { return }
            let client = client
            model.settingsToast(L10n.format("%@ disconnected", client.client.title)) {
                Task { await client.install() }
            }
        }
    }

    private var detail: String {
        switch (client.client, connected) {
        case (.claudeDesktop, true):
            return String(localized: "Available in every new chat.", comment: "Setting detail")
        case (.claudeCode, true), (.codex, true):
            return String(localized: "Available in every new session.", comment: "Setting detail")
        case (.claudeDesktop, false):
            return String(localized: "Adds Daytrace to Claude Desktop's settings.", comment: "Setting detail")
        case (.claudeCode, false):
            return String(localized: "Adds Daytrace to your Claude Code settings.", comment: "Setting detail")
        case (.codex, false):
            return String(localized: "Adds Daytrace to your Codex settings.", comment: "Setting detail")
        }
    }

    /// What the client model has to say, most important first: a failure, then what to do next.
    private var rowNote: SettingsRowNote? {
        if let problem = client.problem { return SettingsRowNote(text: problem, tone: .attention) }
        if let note = client.note { return SettingsRowNote(text: note) }
        // Not "reopen it afterwards": while it is open it writes its own settings back over the
        // entry, so the order is quit, connect, open (MCPClientModel.install).
        if client.claudeRunning, client.health != .pointsHere, client.client == .claudeDesktop {
            return SettingsRowNote(text: String(localized: "Quit Claude Desktop before connecting, then open it again.", comment: "Setting note"))
        }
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
    @State private var confirmingGoogle = false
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
            googleRow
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
        ConnectionRowStack {
            SettingsRow(
                card.displayName,
                detail: card.rowDetail,
                note: card.warnings.first.map { SettingsRowNote(text: $0, tone: .attention) },
                leading: { ConnectionGlyph(systemName: glyph(card.source)) }
            ) {
                switch card.state {
                case .notSetUp:
                    SettingsPill(.notConnected)
                    Button(String(localized: "Connect…", comment: "Button")) { setupSource = card.source }
                        .buttonStyle(.settingsPrimary)
                case .connected:
                    SettingsPill(.connected)
                    syncButton(card)
                    more(card)
                default:
                    SettingsPill(text: card.statusText, kind: .need)
                    syncButton(card)
                    more(card)
                }
            }
        } tail: {
            if confirming == card.source {
                ConnectionConfirmStrip(
                    question: disconnectQuestion(card),
                    cancel: { setConfirming(nil) },
                    confirm: {
                        setConfirming(nil)
                        Task { await integrations.disconnect(card.source) }
                    }
                )
            }
        }
    }

    private func setConfirming(_ source: ContextSource?) {
        withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) { confirming = source }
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

    private func syncButton(_ card: IntegrationCard) -> some View {
        Button(integrations.isSyncing
            ? String(localized: "Syncing…", comment: "Button")
            : String(localized: "Sync now", comment: "Button")
        ) {
            Task { await integrations.syncNow(card.source) }
        }
        .buttonStyle(.settingsLink)
        .disabled(integrations.isSyncing)
    }

    private func more(_ card: IntegrationCard) -> some View {
        ConnectionMoreMenu(name: card.displayName) {
            Button(card.setUpTitle) { setupSource = card.source }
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

    // MARK: The Google account

    @ViewBuilder
    private var googleRow: some View {
        switch integrations.google {
        case .notConfigured:
            EmptyView()
        case .disconnected where integrations.macCalendar == .granted:
            // Calendar reads this Mac's calendars, so there is nothing to connect here.
            EmptyView()
        case .disconnected:
            SettingsRow(
                String(localized: "Google account", comment: "Setting"),
                detail: String(localized: "Calendar reads your events with it. It opens your browser.", comment: "Setting detail"),
                leading: { ConnectionGlyph(systemName: "person.crop.circle") }
            ) {
                SettingsPill(.notConnected)
                Button(String(localized: "Connect Google…", comment: "Button")) { Task { await integrations.connectGoogle() } }
                    .buttonStyle(.settingsPrimary)
            }
        case .connecting:
            SettingsRow(
                String(localized: "Google account", comment: "Setting"),
                detail: String(localized: "Approve Daytrace in your browser. Google shows an unverified-app screen first: Advanced, then continue.", comment: "Setting detail"),
                leading: { ConnectionGlyph(systemName: "person.crop.circle") }
            ) {
                ProgressView().controlSize(.small)
                Button(String(localized: "Open it again", comment: "Button")) { Task { await integrations.reopenGoogleConsent() } }
                    .buttonStyle(.settingsLink)
                Button(String(localized: "Cancel", comment: "Button")) { Task { await integrations.cancelGoogleConnect() } }
                    .buttonStyle(.settings)
            }
        case let .connected(email):
            ConnectionRowStack {
                SettingsRow(
                    String(localized: "Google account", comment: "Setting"),
                    detail: integrations.googleNeedsReconnect
                        ? String(localized: "Your Google sign-in expired, so Calendar is paused.", comment: "Setting detail")
                        : (email ?? GoogleGrantStatus.addressUnknownNote),
                    leading: { ConnectionGlyph(systemName: "person.crop.circle") }
                ) {
                    if integrations.googleNeedsReconnect || email == nil {
                        Button(String(localized: "Reconnect", comment: "Button")) { Task { await integrations.connectGoogle() } }
                            .buttonStyle(.settingsPrimary)
                    } else {
                        SettingsPill(.connected)
                    }
                    ConnectionMoreMenu(name: String(localized: "Google account", comment: "Setting")) {
                        Button(String(localized: "Disconnect", comment: "Button")) {
                            withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) { confirmingGoogle = true }
                        }
                    }
                }
            } tail: {
                if confirmingGoogle {
                    ConnectionConfirmStrip(
                        question: String(localized: "Disconnect your Google account? Calendar stops syncing.", comment: "Inline confirm"),
                        cancel: {
                            withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) { confirmingGoogle = false }
                        },
                        confirm: {
                            confirmingGoogle = false
                            Task { await integrations.disconnectGoogle() }
                        }
                    )
                }
            }
        case let .failed(message):
            SettingsRow(
                String(localized: "Google account", comment: "Setting"),
                detail: message,
                leading: { ConnectionGlyph(systemName: "person.crop.circle") }
            ) {
                Button(String(localized: "Try again", comment: "Button")) { Task { await integrations.connectGoogle() } }
                    .buttonStyle(.settings)
            }
        }
    }
}
