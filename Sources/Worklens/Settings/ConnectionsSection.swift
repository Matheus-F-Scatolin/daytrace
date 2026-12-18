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
                SummaryOrderList(model: model) { provider in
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
    /// Connect came back without connecting (D4): the state the row was in when it did, so the
    /// line stays until the state moves away from that one. Kept as a state rather than a flag
    /// because the status update that came with the refusal can reach `onChange` after it.
    @State private var refusedIn: SummaryConnection.State?
    @State private var shakes: CGFloat = 0
    /// A re-check that has run past `MotionToken.quietDelay` (D4), so a quick one never flickers
    /// a line in.
    @State private var showsRecheck = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                note: note(connection),
                leading: {
                    SummaryRankBadge()
                    ConnectionGlyph(brand: provider == .claude ? .claude : .openAI)
                }
            ) {
                // One pill across every state (D4), so Not connected cross-fades into Connected
                // and its check scales in, instead of one pill being swapped for another.
                Group {
                    if let pill = pill(connection) { pill }
                    controls(connection)
                }
                .modifier(ShakeEffect(travel: shakes))
            }
            .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: connection.state)
        }
        .task(id: model.subscriptionStatusTask != nil) { await followRecheck(model.subscriptionStatusTask != nil) }
        .onChange(of: connection.state) { _, state in
            if !connecting, let refusedIn, refusedIn != state { self.refusedIn = nil }
        }
    }

    private func pill(_ connection: SummaryConnection) -> SettingsPill? {
        switch connection.state {
        case .connected:
            return SettingsPill(.connected)
        case .ready:
            return SettingsPill(.notConnected)
        case .signedOut, .notSubscription:
            // A provider Daytrace is still trying has lapsed and needs you; one it is not is
            // simply not connected yet.
            return SettingsPill(StatusWord.account(connected: false, lapsed: connection.listed), pulses: connection.listed)
        case .notInstalled:
            return SettingsPill(text: String(localized: "Not installed", comment: "Pill"), kind: .off)
        case .checking, .needsKey:
            return nil
        }
    }

    @ViewBuilder
    private func controls(_ connection: SummaryConnection) -> some View {
        switch connection.state {
        case .connected:
            more(connection)
        case .ready:
            // The spinner sits inside Connect, at its size, like every other Connect (B8).
            Button(action: connect) {
                BusyButtonLabel(title: String(localized: "Connect", comment: "Button"), busy: connecting)
            }
            .buttonStyle(.settingsPrimary)
            .disabled(connecting)
        case .signedOut, .notSubscription:
            if let command = connection.loginCommand {
                ConnectionCopyButton(
                    title: String(localized: "Copy sign-in command", comment: "Button"), value: command
                )
                .help(command)
            }
            if connection.listed || model.summaryRowProblem(provider)?.help != nil { more(connection) }
        case .notInstalled:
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
            // Only before the first answer, and the row's line already says Checking: a spinner
            // the size of a pill's glyph, not a control-sized one pushing the words aside (D4).
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.7)
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
        }
    }

    /// Looking, then a refusal, then whatever went wrong last time: the freshest news first.
    private func note(_ connection: SummaryConnection) -> SettingsRowNote? {
        if showsRecheck, !connecting, let line = connection.recheckLine {
            return SettingsRowNote(text: line)
        }
        if refusedIn != nil {
            return SettingsRowNote(text: SummaryConnection.refusedLine, tone: .attention)
        }
        return summaryRowNote(model, connection)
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
        refusedIn = nil
        Task {
            let connected = await model.connectSummaryProvider(provider)
            connecting = false
            if !connected { refuse() }
        }
    }

    /// Connect was heard and did not go through: the row's line has already changed to say why,
    /// so the controls shake once and a line says the click landed. Under Reduce Motion the line
    /// is the whole answer.
    private func refuse() {
        refusedIn = connection.state
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [.announcement: SummaryConnection.refusedLine]
        )
        guard !reduceMotion else { return }
        withAnimation(.linear(duration: ShakeEffect.duration)) { shakes += 1 }
    }

    /// Coming back from Terminal re-asks the command (D4). A re-check that runs past the quiet
    /// delay puts "Looking for your … sign-in" under the row; one that ends sooner says nothing.
    private func followRecheck(_ running: Bool) async {
        guard running else {
            showsRecheck = false
            return
        }
        // The old refusal is about a click from before you went away.
        if !connecting { refusedIn = nil }
        try? await Task.sleep(for: .seconds(MotionToken.quietDelay))
        guard !Task.isCancelled else { return }
        showsRecheck = true
    }
}

/// Gemini: a pill and a ⋯ menu with Change key and Disconnect. Change, or Connect with no key yet,
/// opens a full-width field under the row (B8) that saves and verifies in its own button, then
/// closes and says "Verified just now". The key itself is never drawn, masked or not. Saving a
/// key beside a connected plan adds Gemini to the order; Disconnect forgets the key, so it asks
/// first, inline.
private struct ProviderRow: View {
    @ObservedObject var model: AppModel
    let row: AccountRow
    @State private var editing = false
    @State private var confirming = false
    @State private var typed = ""
    @State private var caption: AccountCaption?
    @State private var verifying = false
    @State private var verified = false
    /// So a second key verified inside the flash keeps its own full moment of green.
    @State private var verifiedReset: Task<Void, Never>?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var name: String { "Gemini" }

    var body: some View {
        let connection = SummaryConnection.make(.gemini, config: model.config, status: nil)
        ConnectionRowStack {
            SettingsRow(
                connection.title,
                detail: verified
                    ? String(localized: "Verified just now", comment: "Setting detail")
                    : summaryRowDetail(model, connection),
                note: note ?? summaryRowNote(model, connection),
                detailTone: verified ? .ok : .muted,
                leading: {
                    SummaryRankBadge()
                    ConnectionGlyph(brand: .gemini)
                }
            ) {
                // F6: one pill for the one fact, so Connected crossfades in rather than swapping.
                SettingsPill(row.isSet && connection.isConnected ? .connected : .notConnected)
                if row.isSet {
                    if !connection.isConnected {
                        // A key that is saved but not in the order: one press puts it there.
                        Button(String(localized: "Connect", comment: "Button")) {
                            Task { await model.connectSummaryProvider(.gemini) }
                        }
                        .buttonStyle(.settingsPrimary)
                    }
                    if row.isEditable || row.isStored || connection.listed { more(connection) }
                } else {
                    if row.isEditable {
                        Button(String(localized: "Connect", comment: "Button"), action: begin)
                            .buttonStyle(.settingsPrimary)
                            .disabled(editing)
                    }
                }
            }
        } tail: {
            if editing {
                keyField
                    .transition(.connectionReveal(reduceMotion: reduceMotion))
            }
            if confirming {
                ConnectionConfirmStrip(
                    question: String(localized: "Forget your Gemini key? Daytrace stops using it.", comment: "Inline confirm"),
                    cancel: { animate { confirming = false } },
                    confirm: disconnect
                )
            }
        }
        // A press in the key field or on the confirm is typing, not a drag (B1).
        .preference(key: SummaryRowHoldsInput.self, value: editing || confirming ? [.gemini] : [])
    }

    /// The field, a line about what a key looks like, and Cancel and Save, the width of the row.
    private var keyField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(row.isSet
                ? String(localized: "New Gemini key", comment: "Label")
                : String(localized: "Gemini key", comment: "Label"))
                .font(ReaderTheme.Size.small.weight(.medium))
                .foregroundStyle(ReaderTheme.muted)
            SecureField("AIza…", text: $typed)
                .textFieldStyle(SettingsFieldStyle())
                .focused($focused)
                .onSubmit(save)
                .onExitCommand(perform: cancel)
                .disabled(verifying)
                .accessibilityLabel(L10n.format("%@ key", name))
            let hint = caption ?? Accounts.liveHint(typed, for: row.provider)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: hint.level.hintSymbol).imageScale(.small)
                Text(hint.text).fixedSize(horizontal: false, vertical: true)
            }
            .font(ReaderTheme.Size.small)
            .foregroundStyle(hint.level.hintColor)
            .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: hint)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button(String(localized: "Cancel", comment: "Button"), action: cancel)
                    .buttonStyle(.settings)
                    .disabled(verifying)
                Button(action: save) {
                    BusyButtonLabel(title: String(localized: "Save", comment: "Button"), busy: verifying)
                }
                .buttonStyle(.settingsPrimary)
                .disabled(verifying || typed.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.leading, 42)
        .padding(.bottom, 14)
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
                    animate {
                        editing = false
                        confirming = true
                    }
                }
            }
        }
    }

    /// Under the row while the field is closed: the lock, or what the provider said.
    private var note: SettingsRowNote? {
        if let lock = model.settingLock(row.provider.envKey) { return SettingsRowNote(text: lock) }
        guard !editing, let caption else { return nil }
        return SettingsRowNote(text: caption.text, tone: caption.level == .ok || caption.level == .muted ? .muted : .attention)
    }

    private func animate(_ change: () -> Void) {
        withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), change)
    }

    private func begin() {
        typed = ""
        caption = nil
        animate {
            confirming = false
            editing = true
        }
        focused = true
    }

    /// Cancel and Escape: the field closes the way it opened.
    private func cancel() {
        guard !verifying else { return }
        typed = ""
        caption = nil
        animate { editing = false }
    }

    /// One paste, one step (#246): save, say what the shape looks like, and ask the provider, the
    /// spinner in Save while it answers.
    private func save() {
        guard !verifying else { return }
        let entry = Accounts.entry(typed, for: row.provider)
        guard let value = entry.key else {
            caption = entry.caption
            return
        }
        do {
            try model.setCredential(row.provider, value)
            // The typed value goes as soon as it has been written.
            typed = ""
            caption = entry.caption
            guard entry.verifies else {
                animate { editing = false }
                model.settingsToast(SettingsCopy.saved(L10n.format("%@ key", name)))
                return
            }
            verifying = true
            Task {
                let answer = await model.verifyCredential(row.provider)
                verifying = false
                animate { editing = false }
                guard let answer else { return }
                if answer.verdict == .accepted {
                    caption = nil
                    flashVerified()
                } else {
                    caption = Accounts.verdict(answer)
                }
            }
        } catch {
            caption = AccountCaption("\(error)", .problem)
        }
    }

    /// "Verified just now" in green for a moment, then the row's own line again.
    private func flashVerified() {
        verified = true
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: String(localized: "Verified just now", comment: "Setting detail")]
        )
        verifiedReset?.cancel()
        verifiedReset = Task {
            try? await Task.sleep(for: .seconds(1.9))
            guard !Task.isCancelled else { return }
            verified = false
        }
    }

    private func disconnect() {
        do {
            try model.clearCredential(row.provider)
            animate { confirming = false }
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
    /// One pulse on Connect when Claude Desktop quits and Connect lights up (B6).
    @State private var pulse = false
    /// The detail in green for a moment after a Connect that worked.
    @State private var justConnected = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var connected: Bool { client.canDisconnect }

    private var pointsHere: Bool {
        if case .pointsHere = client.health { return true }
        return false
    }

    /// Not installed, Connected (a check under it keeps the pill and spins in the gap ahead of
    /// it, so nothing shifts, D4), Needs reconnecting for an entry of ours that points at another
    /// copy, or Not connected.
    private func clientPill(connected: Bool) -> some View {
        let word: (text: String, kind: SettingsPill.Kind)
        if !client.claudeInstalled {
            word = (String(localized: "Not installed", comment: "Pill"), .off)
        } else if connected {
            let status: StatusWord = pointsHere ? .connected : .needsReconnecting
            word = (status.text, status.tone)
        } else {
            word = (StatusWord.notConnected.text, StatusWord.notConnected.tone)
        }
        return SettingsPill(text: word.text, kind: word.kind)
            .pillSpinner(connected && pointsHere && client.busy)
    }

    /// B6: Claude Desktop writes its old settings back while it is open, so nothing is written
    /// until it quits. Daytrace never quits it; the button says what it waits for.
    private var waitsForQuit: Bool { client.client == .claudeDesktop && client.claudeRunning }

    private var quitReason: String {
        String(localized: "Quit Claude Desktop to connect", comment: "Setting detail")
    }

    var body: some View {
        ConnectionRowStack {
            SettingsRow(
                client.client.title,
                detail: justConnected
                    ? String(localized: "Connected just now", comment: "Setting detail")
                    : detail,
                note: rowNote,
                detailTone: justConnected ? .ok : .muted,
                leading: { ConnectionGlyph(brand: client.client == .codex ? .openAI : .claude) }
            ) {
                // F6: one pill whose words follow the client, so a change crossfades.
                clientPill(connected: connected)
                if !client.claudeInstalled {
                    if let download = client.client.downloadURL {
                        Link(L10n.format("Get %@", client.client.title), destination: download)
                            .font(ReaderTheme.Size.control)
                            .foregroundStyle(ReaderTheme.accentInk)
                    }
                } else if connected {
                    if !pointsHere {
                        // An entry of ours that points at another copy, an older build or a path
                        // that moved: say so, and offer the one fix.
                        connectButton(client.actionTitle)
                    }
                    more
                } else {
                    // While Claude Desktop is open the hover says why Connect waits (B6), and
                    // only that: two tooltips on one button would race.
                    connectButton(String(localized: "Connect", comment: "Button"))
                        .help(waitsForQuit ? "" : String(localized: "Daytrace copies that app's settings file aside, then adds only its own entry. Nothing else in it changes.", comment: "Alert body"))
                }
            }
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
                            await client.disconnect()
                            if client.problem == nil {
                                model.settingsToast(L10n.format("%@ disconnected", client.client.title))
                            }
                        }
                    }
                )
            }
        }
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: client.offersOpen)
        .task { client.refresh() }
        .onChange(of: client.claudeRunning) { wasRunning, running in
            // Connect lights up with one pulse when Claude Desktop quits; none under Reduce Motion.
            guard client.client == .claudeDesktop, wasRunning, !running, !connected || client.health != .pointsHere,
                  !reduceMotion
            else { return }
            pulse = true
        }
    }

    /// Connect or Reconnect: disabled with its reason while Claude Desktop is open (the reason
    /// shows on hover too), and a spinner inside it, at its own size, while it writes.
    private func connectButton(_ title: String) -> some View {
        Button {
            Task { await connect() }
        } label: {
            BusyButtonLabel(title: title, busy: client.busy)
        }
        .buttonStyle(.settingsPrimary)
        .disabled(client.busy)
        .disabled(waitsForQuit, because: quitReason)
        .background { ConnectPulse(active: $pulse) }
    }

    private func connect() async {
        await client.install()
        guard client.problem == nil, case .pointsHere = client.health else { return }
        justConnected = true
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: L10n.format("%@ connected", client.client.title)]
        )
        try? await Task.sleep(for: .seconds(1.7))
        justConnected = false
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
            if client.health != .pointsHere, client.claudeRunning { return quitReason }
            return String(localized: "Available in every new chat.", comment: "Setting detail")
        case (.claudeCode, true), (.codex, true):
            return String(localized: "Available in every new session.", comment: "Setting detail")
        case (.claudeDesktop, false):
            return client.claudeRunning
                ? quitReason
                : String(localized: "Ready to connect", comment: "Setting detail")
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

/// One accent ring that grows out of Connect and fades, once, when it lights up (B6).
private struct ConnectPulse: View {
    @Binding var active: Bool
    @State private var out = false

    var body: some View {
        RoundedRectangle(cornerRadius: ReaderTheme.Radius.field)
            .stroke(ReaderTheme.accent, lineWidth: 2)
            .scaleEffect(out ? 1.35 : 1)
            .opacity(active ? (out ? 0 : 0.7) : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: active) { _, on in
                guard on else { return }
                out = false
                withAnimation(.easeOut(duration: 0.7)) { out = true }
                Task {
                    try? await Task.sleep(for: .seconds(0.75))
                    active = false
                    out = false
                }
            }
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
                note: calendar.map { row in row.note.map { SettingsRowNote(text: $0, tone: .attention) } ?? note(card) } ?? note(card),
                detailTone: justWorked(card) ? .ok : .muted,
                leading: { ConnectionGlyph(systemName: glyph(card.source)) }
            ) {
                if let calendar {
                    calendarControls(card, calendar)
                } else {
                    sourceControls(card)
                }
            }
        } tail: {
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
                        Task { await integrations.disconnect(card.source) }
                    }
                )
            }
        }
        // The sign-in moving on (the strip opening, the pill and the address arriving) springs
        // into place, or only fades under Reduce Motion.
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: integrations.google)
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
                // F6: one pill for the source's state, so a change crossfades.
                let word = Self.pillWord(card)
                SettingsPill(text: word.text, kind: word.kind)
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
        // F6: one pill whose words follow the row, so a change crossfades.
        let word = Self.pillWord(row)
        SettingsPill(text: word.text, kind: word.kind)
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
            if source != nil { keyEntry = nil }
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
