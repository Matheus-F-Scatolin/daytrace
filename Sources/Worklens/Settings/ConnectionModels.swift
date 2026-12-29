import AppKit
import SwiftUI
import WorklensCore

// #286: the models behind Settings → Connections, and the one sheet it opens, moved out of the old
// Integrations and Claude panes when those views were replaced. Nothing in them changed.

// MARK: - The setup sheet

/// One source's walkthrough: what it needs, numbered steps with the pages they send you to, the
/// credential fields, a Test and a Save.
struct IntegrationSetupSheet: View {
    @ObservedObject var model: AppModel
    /// #139: the Google half of the sheet — Connect, Cancel, the store choice — is the same
    /// controls the pane shows, so it reads the same model rather than a copy of its state.
    @ObservedObject var integrations: IntegrationsModel
    let source: ContextSource

    @Environment(\.dismiss) private var dismiss
    /// What has been typed, per key. Cleared the moment it is written, so nothing holds a
    /// credential in memory for longer than the save takes.
    @State private var typed: [String: String] = [:]
    @State private var caption: String?
    @State private var captionLevel: StatusLevel = .muted
    @State private var testing = false
    /// The test that follows a Save, so the spinner sits in Save rather than in Test.
    @State private var verifying = false
    @State private var outcome: IntegrationTester.Outcome?

    private var fields: [IntegrationField] { IntegrationSetup.fields(for: source) }

    var body: some View {
        if source == .calendar {
            CalendarSetupSheet(model: model, integrations: integrations)
        } else {
            walkthrough
        }
    }

    /// Drawn with the Settings kit (B7), so the sheet looks like the ivory page that opened it: the
    /// glyph beside a serif title, the requirement as a warn line, the steps in a panel, ivory
    /// fields with an accent ring, and a hairline footer with Save in the accent.
    private var walkthrough: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                SetupSheetHeader(
                    systemName: "note.text",
                    title: L10n.format("Set up %@", displayName),
                    subtitle: IntegrationSetup.value(for: source)
                )
                if let requirement = IntegrationSetup.requirement(for: source) {
                    VStack(alignment: .leading, spacing: 4) {
                        SetupSheetLine(text: requirement, level: .attention)
                        Button(String(localized: "Learn more\u{2026}", comment: "Button")) { model.openHelp(.integrations) }
                            .buttonStyle(.settingsLink)
                            .padding(.leading, 18)
                    }
                }
                SetupSheetSteps(steps: IntegrationSetup.steps(for: source))
                credentials
                if let caption {
                    SetupSheetLine(text: caption, level: captionLevel)
                }
                if let outcome {
                    SetupSheetLine(text: outcome.line, level: outcome.level)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 18)
            .setupSheetEntrance()
            footer
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .background(ReaderTheme.canvas)
    }

    // MARK: Pieces

    private var credentials: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(fields) { field in
                VStack(alignment: .leading, spacing: 4) {
                    SetupSheetSecureField(
                        label: field.label, prompt: field.prompt,
                        text: binding(for: field), editable: isEditable(field)
                    )
                    if let note = layer(of: field).lockedNote {
                        SetupSheetLine(text: note)
                    } else if let problem = liveProblem(field) {
                        SetupSheetLine(text: problem, level: .problem)
                    } else if let warning = liveWarning(field) {
                        SetupSheetLine(text: warning, level: .attention)
                    } else if isSet(field) {
                        SetupSheetLine(text: String(localized: "Already set. Paste a new one to replace it.", comment: "Label"))
                    }
                }
            }
        }
    }

    private var footer: some View {
        SetupSheetFooter {
            if IntegrationSetup.isTestable(source) {
                Button(action: test) {
                    BusyButtonLabel(title: String(localized: "Test", comment: "Button"), busy: testing && !verifying)
                }
                .buttonStyle(.settings)
                .disabled(testing || !hasSomethingToTest)
            }
        } trailing: {
            Button(String(localized: "Close", comment: "Button")) { dismiss() }
                .buttonStyle(.settings)
                .keyboardShortcut(.cancelAction)
            Button(action: save) {
                BusyButtonLabel(title: String(localized: "Save", comment: "Button"), busy: verifying)
            }
            .buttonStyle(.settingsPrimary)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSave || testing)
        }
    }

    // MARK: Values

    private var displayName: String {
        ContextSources.all(config: model.config).first { $0.id == source }?.displayName
            ?? source.rawValue.capitalized
    }

    private func binding(for field: IntegrationField) -> Binding<String> {
        Binding(
            get: { typed[field.key] ?? "" },
            set: { value in
                typed[field.key] = value
                outcome = nil
                caption = nil
            }
        )
    }

    private func layer(of field: IntegrationField) -> ConfigLayer {
        model.configProvenance.source(of: field.key)
    }

    private func isEditable(_ field: IntegrationField) -> Bool { layer(of: field).isWritableInApp }

    private func isSet(_ field: IntegrationField) -> Bool {
        !(IntegrationSetup.storedValue(field, in: model.config) ?? "").isEmpty
    }

    /// The shape check as you type: a refusal while the field holds something that cannot be this
    /// credential at all — a bot token, a rotating token, a paste that picked up a line of prose.
    private func liveProblem(_ field: IntegrationField) -> String? {
        let value = typed[field.key] ?? ""
        guard !IntegrationSetup.normalize(value).isEmpty else { return nil }
        return IntegrationSetup.entryError(field, value)
    }

    /// The soft half, live. `shapeNote` rather than `shapeWarning`: nothing has been saved yet,
    /// and the caption under an unsaved field must not say it has (#135).
    private func liveWarning(_ field: IntegrationField) -> String? {
        let value = typed[field.key] ?? ""
        guard !IntegrationSetup.normalize(value).isEmpty else { return nil }
        return IntegrationSetup.shapeNote(field, value)
    }

    /// Every field that has something typed in it, with nothing that cannot be saved.
    private var pending: [(field: IntegrationField, value: String)] {
        fields.compactMap { field in
            let value = IntegrationSetup.normalize(typed[field.key] ?? "")
            guard !value.isEmpty, isEditable(field) else { return nil }
            return (field, value)
        }
    }

    private var canSave: Bool {
        !pending.isEmpty && pending.allSatisfy { IntegrationSetup.entryError($0.field, $0.value) == nil }
    }

    /// Test what is typed, or — when nothing is — what is already stored, so a token that stopped
    /// working can be checked without retyping it.
    private var credentialToTest: String? {
        guard let field = fields.first else { return nil }
        let value = IntegrationSetup.normalize(typed[field.key] ?? "")
        if !value.isEmpty { return value }
        let stored = IntegrationSetup.storedValue(field, in: model.config) ?? ""
        return stored.isEmpty ? nil : stored
    }

    private var hasSomethingToTest: Bool { credentialToTest != nil }

    // MARK: Acting

    /// Writes what is typed. A testable source is then tested with it, and the sheet closes on
    /// its own once the source says yes, so a key that worked never leaves you wondering whether
    /// it took; a refusal, a failure or a shape warning keeps the sheet open to say so.
    private func save() {
        let saved = pending.first?.value
        var warnings: [String] = []
        for (field, value) in pending {
            do {
                try model.applySetting(field.key, value)
                if let warning = IntegrationSetup.shapeWarning(field, value) {
                    warnings.append(warning)
                }
            } catch {
                caption = "\(error)"
                captionLevel = .problem
                return
            }
        }
        // Gone as soon as it is written: nothing holds a credential for longer than the save.
        typed = [:]
        outcome = nil
        if warnings.isEmpty, IntegrationSetup.isTestable(source), let saved {
            saveThenTest(saved)
        } else if warnings.isEmpty {
            caption = "Saved."
            captionLevel = .ok
        } else {
            caption = warnings.joined(separator: " ")
            captionLevel = .attention
        }
    }

    private func saveThenTest(_ credential: String) {
        testing = true
        verifying = true
        caption = nil
        Task {
            let answer = await model.testIntegration(source, credential: credential)
            testing = false
            verifying = false
            if case .ok = answer {
                dismiss()
                model.settingsToast(L10n.format("%@ key saved and verified", displayName))
            } else {
                caption = "Saved."
                captionLevel = .ok
                outcome = answer
            }
        }
    }

    private func test() {
        guard let credential = credentialToTest else { return }
        testing = true
        caption = nil
        Task {
            outcome = await model.testIntegration(source, credential: credential)
            testing = false
        }
    }
}


// MARK: - The model

/// The state behind Settings → Integrations.
///
/// It holds the `AppModel` rather than a `Config` and a scheduler taken in `init` (#135). That
/// snapshot was the bug: `@StateObject` survives the body re-evaluation a reload causes, so the
/// pane went on reading a configuration that had been replaced and calling a scheduler that had
/// been stopped. Everything here re-reads `app.config` and `app.contextSync` at call time, and
/// `AppModel.configGeneration` is what tells the view to call `refresh()` again.
@MainActor
final class IntegrationsModel: ObservableObject {
    /// Where the Google grant stands, for the Connect / Disconnect control.
    enum GoogleState: Equatable, Sendable {
        case notConfigured
        case disconnected
        case connecting
        /// The grant is stored (Keychain or file, per `GOOGLE_TOKEN_STORE`). The address comes
        /// from `app_state`, where `connect` records it; it is nil only for a grant from a connect
        /// that predates #36, since reading it back off the item would mean a decrypt, and a
        /// prompt.
        case connected(String?)
        case failed(String)
    }

    @Published private(set) var cards: [IntegrationCard] = []
    /// One sync at a time, whichever row asked: the scheduler's round is not run twice at once.
    @Published private(set) var isSyncing = false
    /// Which source that one sync is for (B8), so only its row says "Syncing…". Nil while a
    /// sync for every source runs.
    @Published private(set) var syncingSource: ContextSource?
    /// The source whose sync just worked, for the moment its row reads "Synced just now" in green.
    @Published private(set) var justSynced: ContextSource?
    private var justSyncedReset: Task<Void, Never>?
    @Published private(set) var google: GoogleState = .notConfigured
    /// #139: the scheduler saw `invalid_grant`, so Calendar is paused. A typed flag
    /// read off `SourceStatus`, never a match on the sentence beside it.
    @Published private(set) var googleNeedsReconnect = false
    /// Which store the store setting is showing: what the configuration says once someone has
    /// chosen, and the one that works on this binary until they have.
    @Published var tokenStore: GoogleTokenStorage = .keychain
    @Published private(set) var isSwitchingStore = false
    @Published private(set) var storeError: String?
    /// Whether Worklens may read this Mac's calendars. When it may, Calendar reads them instead
    /// of the Calendar API (`CalendarSource.backend`).
    @Published private(set) var macCalendar: MacCalendarAccess.State = .notDetermined

    /// The accounts those calendars belong to, so the setup steps can say whether Google is there.
    @Published private(set) var macAccounts: [MacCalendarAccount] = []

    /// The `GoogleAuth` of the flow that is running, so Cancel and "Open the consent page again"
    /// reach the receiver that is actually listening — a fresh `GoogleAuth(config:)` holds none.
    private var connectingAuth: GoogleAuth?

    /// Weak: the window outlives nothing, but the pane must never be the reason the app model
    /// stays alive.
    private weak var app: AppModel?

    init(app: AppModel?) {
        self.app = app
        tokenStore = IntegrationsModel.preselectedStore(app: app)
    }

    /// The configured store once someone has actually set the key, and otherwise the one that
    /// works on the binary that is running: with no Apple Developer Team ID in the signature the
    /// login keychain re-asks for the login password after every rebuild, and nothing in the app
    /// can pre-authorise it. Connecting uses it without asking (2026-11-02); Settings → Advanced
    /// is where it is changed.
    static func preselectedStore(app: AppModel?) -> GoogleTokenStorage {
        guard let app else { return .keychain }
        // Where a grant already is outranks both: switching the key never moved one, so a grant
        // from before this control existed can sit in a store neither the key nor the signature
        // would point at.
        if let holding = GoogleAuth.storeHoldingGrant(config: app.config) { return holding }
        let layer = app.configProvenance.source(of: "GOOGLE_TOKEN_STORE")
        if layer != .fallback { return app.config.googleTokenStore }
        return GoogleTokenStorage.recommended(teamID: SigningIdentity.runningTeamIdentifier)
    }

    var config: Config { app?.config ?? Config.defaults() }

    /// The configuration with one key pinned: `GoogleAuth` snapshots the store at init, and the
    /// settings write that precedes a connect has not been reloaded yet when it does.
    func config(storing store: GoogleTokenStorage) -> Config {
        var pinned = config
        pinned.googleTokenStore = store
        return pinned
    }

    var syncMinutes: Int { config.contextSyncMinutes }

    func refresh() async {
        macCalendar = MacCalendarAccess.state
        await refreshMacAccounts()
        await refreshGoogle()
        var statuses: [SourceStatus] = []
        if let scheduler = app?.contextSync {
            statuses = await scheduler.statusList
        }
        googleNeedsReconnect = statuses.contains { $0.needsReconnect }
        if !isSwitchingStore { tokenStore = IntegrationsModel.preselectedStore(app: app) }
        cards = IntegrationCards.build(config: config, statuses: statuses)
    }

    // MARK: Google (#22)

    /// Reads the grant's state without touching the network or the Keychain's secret: opening
    /// Settings must never raise a Keychain prompt, `hasStoredGrant` is the one question the item
    /// answers without being decrypted, and the address comes from `app_state` (#36). A flow in
    /// progress, or an address learned from a connect in this process, is left alone.
    func refreshGoogle() async {
        if case .connecting = google { return }
        let auth = GoogleAuth(config: config)
        guard auth.isConfigured else {
            google = .notConfigured
            return
        }
        guard auth.hasStoredGrant else {
            google = .disconnected
            return
        }
        if case .connected = google { return }
        google = .connected(auth.accountOnRecord)
    }

    /// Runs the browser flow, then syncs so the Calendar card fills in straight away.
    ///
    /// Writes the chosen store first, when it is not the one the configuration already holds:
    /// the grant has to land where the store setting says it will, and `applySetting` reloads the
    /// configuration this method then builds its `GoogleAuth` from.
    func connectGoogle() async {
        if !writeStoreIfNeeded(tokenStore) { return }
        // `applySetting` reloads the configuration on an enqueued task, so `config` can still be
        // the old one here — and `GoogleAuth` snapshots its store at init. Pin the chosen store
        // on the copy this flow uses, so the grant lands where the store setting said it would.
        let auth = GoogleAuth(config: config(storing: tokenStore))
        guard auth.isConfigured else {
            google = .notConfigured
            return
        }
        google = .connecting
        connectingAuth = auth
        defer { connectingAuth = nil }
        do {
            let email = try await auth.connect()
            google = .connected(email)
            googleNeedsReconnect = false
            // #139: the browser has been in front for five minutes. Come back, on the pane that
            // asked for this, rather than leaving the answer behind a menu-bar icon.
            app?.openSettings(SettingsTarget(.sources))
            await syncNow(nil)
        } catch {
            google = .failed(ContextSyncScheduler.describe(error))
        }
    }

    /// Cancel, while the listener is still alive. The suspended `connect` throws
    /// `LoopbackReceiver.Failure.cancelled` and lands on `.failed`, which carries Try again.
    func cancelGoogleConnect() async {
        await connectingAuth?.cancelConnect()
    }

    /// The consent tab was closed, or went to a window the user has since lost. Same listener,
    /// same state: the callback that comes back is still the one `connect` is waiting for.
    func reopenGoogleConsent() async {
        await connectingAuth?.reopenConsentPage()
    }

    /// Picking the other store. With a grant on this Mac that is a disconnect and a reconnect, in
    /// that order and in one click — only a disconnect revokes the old grant at Google, and it
    /// has to run while the old store is still the configured one.
    func chooseTokenStore(_ store: GoogleTokenStorage) async {
        guard store != tokenStore else { return }
        storeError = nil
        // The old store is the one the store setting was showing, which is where the grant is —
        // not necessarily the configured one.
        let old = config(storing: tokenStore)
        let hadGrant = GoogleAuth(config: old).hasStoredGrant
        tokenStore = store
        guard hadGrant else {
            _ = writeStoreIfNeeded(store)
            return
        }
        isSwitchingStore = true
        do {
            try await GoogleAuth(config: old).disconnect()
        } catch {
            // The local half happens either way; a revoke that could not reach Google is not a
            // reason to leave the grant in the store the user just moved away from.
            Log.ui.warn("could not revoke the old Google grant while switching stores")
        }
        google = .disconnected
        isSwitchingStore = false
        guard writeStoreIfNeeded(store) else { return }
        await connectGoogle()
    }

    /// Writes `GOOGLE_TOKEN_STORE` when the configuration does not already say this. False when
    /// the write failed, and the caller stops: connecting into a store the user did not pick is
    /// exactly the silent resolution this control exists to avoid.
    private func writeStoreIfNeeded(_ store: GoogleTokenStorage) -> Bool {
        guard config.googleTokenStore != store else { return true }
        do {
            try app?.applySetting("GOOGLE_TOKEN_STORE", store.rawValue)
            storeError = nil
            return true
        } catch {
            storeError = "\(error)"
            return false
        }
    }

    func disconnectGoogle() async {
        do {
            // The store the store setting is showing is the one the grant is in.
            try await GoogleAuth(config: config(storing: tokenStore)).disconnect()
            google = .disconnected
        } catch {
            google = .failed(ContextSyncScheduler.describe(error))
        }
        await refresh()
    }

    // MARK: This Mac's calendars

    /// Off the main actor: EventKit answers from its database.
    func refreshMacAccounts() async {
        let accounts = await Task.detached { EventKitCalendarReader.readableAccounts() }.value
        if accounts != macAccounts { macAccounts = accounts }
    }

    private var hasGoogleGrant: Bool {
        if case .connected = google { return true }
        return false
    }

    /// Daytrace reads your calendar, whichever way. Allowed on a Mac with no calendars of yours is
    /// not that yet, and while this Mac is allowed the Google sign-in is not used.
    var calendarConnected: Bool {
        macCalendar == .granted ? !macAccounts.isEmpty : hasGoogleGrant && !googleNeedsReconnect
    }

    /// Which way in to show, for the sheet and the welcome window's page.
    func calendarPath(choice: CalendarSetupPath.Choice?) -> CalendarSetupPath {
        let clientSaved = IntegrationSetup.fields(for: .calendar)
            .allSatisfy { !(IntegrationSetup.storedValue($0, in: config) ?? "").isEmpty }
        return CalendarSetupPath.make(
            mac: macCalendar, clientSaved: clientSaved, hasGrant: hasGoogleGrant, choice: choice)
    }

    /// The macOS prompt, then a sync so the Calendar card fills in straight away. A menu-bar app
    /// is not frontmost on its own, and a prompt behind another app's window looks like nothing
    /// happened, so Worklens comes forward first.
    func allowMacCalendar() async {
        NSApp.activate(ignoringOtherApps: true)
        macCalendar = await MacCalendarAccess.request()
        // Now, not after the sync: the steps list the accounts the moment macOS says yes.
        await refreshMacAccounts()
        guard macCalendar == .granted else {
            await refresh()
            return
        }
        // The Calendar source is rebuilt with the configuration; the grant itself is read every
        // round, so a sync is all it takes.
        await syncNow(.calendar)
    }

    // MARK: Taking a source back out (#141)

    /// What "Delete synced data…" would remove, counted before it is offered.
    ///
    /// Off the main actor: the count is three SQLite scans over every row a source owns, and a
    /// frozen Settings window is not what "counted first" should cost.
    func plan(_ source: ContextSource) async -> IntegrationRemoval.Plan? {
        guard let db = app?.db else { return nil }
        let config = config
        return await Task.detached {
            try? IntegrationRemoval.plan(source: source, db: db, config: config)
        }.value
    }

    /// Removes the rows, the transcript files and the timeline blocks, then redraws every day
    /// they were on — `rebuildRecentDays()` covers today and yesterday, and this can reach back
    /// years.
    ///
    /// The removal itself runs off the main actor: a source with thousands of transcript files
    /// is a long loop of `FileManager.removeItem`, and Settings has to stay usable through it.
    func deleteSyncedData(_ plan: IntegrationRemoval.Plan) async {
        guard let app, let db = app.db, !plan.isEmpty else { return }
        let config = config
        let source = plan.source
        do {
            let done = try await Task.detached {
                try IntegrationRemoval.deleteSyncedData(source: source, db: db, config: config)
            }.value
            if let writer = app.timeline {
                for day in done.days { _ = try? await writer.rebuild(day: day) }
            }
            // M6/M11: a short menu line rather than the whole sentence, and a delete that works
            // clears the row an earlier failed one left.
            app.resolve(.syncedDelete)
            app.note(
                done: "Deleted \(done.summary).",
                menu: MenuLine(title: L10n.string("Deleted synced data")))
        } catch {
            app.note(
                failed: L10n.string("Couldn't delete synced data"), error: error, origin: .syncedDelete,
                // Held strongly: this model belongs to a Settings page, and "Try again" in the
                // menu can come after the window closed. A weak capture would dismiss the row and
                // run nothing. `AppModel` drops the closure on retry or dismiss.
                retry: { Task { await self.deleteSyncedData(plan) } })
        }
        await refresh()
    }

    /// Stops the syncing: the credential Daytrace itself wrote and the stored status. Never the
    /// events: disconnecting a source is not a request to rewrite your own timeline, and "Delete
    /// synced data…" is the separate item that is.
    ///
    /// Google reuses `disconnectGoogle()` unchanged: its connection is an OAuth grant, and
    /// `GoogleAuth.disconnect()` already revokes it and removes the stored token.
    ///
    /// The answer is for the row (UX 43): out, still there because something failed, or not
    /// Daytrace's alone to end (this Mac's calendars, a key set outside the app), which a notice
    /// has already said.
    @discardableResult
    func disconnect(_ source: ContextSource) async -> IntegrationRemoval.Outcome {
        guard let app, let db = app.db else { return .failed }
        if source == .calendar && MacCalendarAccess.isGranted {
            // No app can take back its own Calendar grant: only System Settings can. Say so, and
            // open the page, rather than a Disconnect that leaves Calendar connected.
            MacCalendarAccess.openPrivacySettings()
            app.note(notice: String(localized: "Turn off Daytrace under Calendars in System Settings to stop reading this Mac's calendars.", comment: "Notice"))
            if GoogleAuth(config: config(storing: tokenStore)).hasStoredGrant { await disconnectGoogle() }
            await refresh()
            return .elsewhere
        }
        if source == .calendar {
            let auth = GoogleAuth(config: config(storing: tokenStore))
            do {
                try await auth.disconnect()
            } catch {
                Log.net.warn("Google disconnect failed")
                return .failed
            }
            // Clearing the store swallows its own error, so the store is asked.
            guard !auth.hasStoredGrant else { return .failed }
            google = .disconnected
            try? IntegrationRemoval.clearState(source: source, db: db)
            await app.contextSync?.forget(source)
            await refresh()
            return .disconnected
        }

        do {
            try IntegrationRemoval.clearState(source: source, db: db)
        } catch {
            Log.ui.warn("disconnect: could not clear \(source.rawValue)'s state")
            return .failed
        }
        await app.contextSync?.forget(source)
        // `clearSetting` reloads the configuration, which rebuilds the scheduler — so the
        // credentials go last, after everything that needed the old one.
        let keys = IntegrationRemoval.credentialKeys(for: source)
        do {
            for key in keys { try app.clearSetting(key) }
        } catch {
            Log.ui.warn("disconnect: could not clear \(source.rawValue)'s key")
            await refresh()
            return .failed
        }

        await refresh()
        // A key can also live in a `.env` or in the environment, and neither is Daytrace's to
        // rewrite. Say so, and open the file — the alternative is a card that says "Not set up"
        // and reconnects itself on the next launch.
        // The notice names no key and no file (copy.md): the Open action is where they are.
        if let card = cards.first(where: { $0.source == source }), card.isConfigured {
            app.note(
                notice: L10n.format(
                    "Your %@ key is also set outside Daytrace. Remove it there too, or it reconnects at next launch.",
                    card.displayName
                ),
                action: .openEnvFile
            )
            return .elsewhere
        }
        return .disconnected
    }

    /// Whether `source`'s row is the one syncing: its own sync, or one for every source.
    func isSyncing(_ source: ContextSource) -> Bool {
        isSyncing && (syncingSource == nil || syncingSource == source)
    }

    func syncNow(_ source: ContextSource?) async {
        guard let scheduler = app?.contextSync, !isSyncing else { return }
        isSyncing = true
        syncingSource = source
        _ = await scheduler.syncNow(source: source)
        await refresh()
        isSyncing = false
        syncingSource = nil
        // A failure leaves the error on the row; only a sync that worked flashes.
        guard let source, cards.first(where: { $0.source == source })?.state == .connected else { return }
        justSynced = source
        justSyncedReset?.cancel()
        justSyncedReset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.7))
            guard !Task.isCancelled else { return }
            self?.justSynced = nil
        }
    }
}

// MARK: - The MCP client model

/// One client's state and the four things a person can do to it. `client` is the only difference
/// between the rows: the file it reads and writes, what the row is called, and how the Mac
/// says whether that client is here at all.
@MainActor
final class MCPClientModel: ObservableObject {
    /// The download page, opened in the user's own browser. Daytrace sends it nothing; it is the
    /// same row `PRIVACY.md` gives the other setup links. Claude Desktop's, for the setup flow,
    /// which asks for it by name.
    static let downloadURL = MCPClientConfig.Client.claudeDesktop.downloadURL!

    @Published private(set) var health: MCPClientConfig.Health = .notInstalled
    /// Whether this client is on the Mac. Named for the first one there was; true for either.
    @Published private(set) var claudeInstalled = false
    @Published private(set) var claudeRunning = false
    @Published private(set) var configFileExists = false
    @Published private(set) var note: String?
    @Published private(set) var problem: String?
    @Published private(set) var busy = false
    @Published private(set) var copied = false

    let client: MCPClientConfig.Client
    let configURL: URL
    let plan: MCPClientConfig.Plan
    /// The app, not the directory it had when this row was built: a `@StateObject` outlives a
    /// configuration reload, and a snapshot taken in `init` would have the smoke test comparing
    /// the client's `DATA_DIR` against one this app stopped using (#140).
    private let app: AppModel
    private var appDataDir: URL { app.config.dataDir }
    /// What the app itself was launched with, if anything. `scripts/update.sh` sets it; the
    /// client sets nothing, which is exactly why it has to be written into the entry.
    private let envFile: URL?
    /// Puts the Copy button's label back, so a second copy can say "Copied" too.
    private var copiedReset: Task<Void, Never>?
    /// B6: true from a Connect that worked until Claude Desktop opens, for the row's "Open Claude
    /// Desktop". Daytrace opens it only when you press that; it never quits it.
    @Published private(set) var offersOpen = false
    /// Connect or Disconnect pressed while Claude Desktop was open, waiting for it to quit (UX 41).
    @Published private(set) var wish: QuitWish?
    /// For a moment after a Connect that worked, the row's green "Connected just now".
    @Published private(set) var justConnected = false
    private var justConnectedReset: Task<Void, Never>?
    private var settling: Task<Void, Never>?
    /// Watches the client app open and quit, which is what carries out a waiting `wish`.
    private var launchWatch: LaunchWatch?

    init(app: AppModel, client: MCPClientConfig.Client = .claudeDesktop) {
        self.app = app
        self.client = client
        configURL = client.configURL()
        envFile = ProcessInfo.processInfo.environment["WORKLENS_ENV_FILE"].map {
            URL(fileURLWithPath: $0)
        }
        let executable = Bundle.main.executableURL
            ?? URL(fileURLWithPath: CommandLine.arguments.first ?? "Worklens")
        plan = MCPClientConfig.plan(executable: executable, envFile: envFile)
        if let bundleID = client.bundleID {
            launchWatch = LaunchWatch(bundleID: bundleID) { [weak self] launched in
                guard let self else { return }
                if launched { self.offersOpen = false }
                self.refresh()
                // The notification is the fact; the running-apps list can lag it by a beat.
                self.claudeRunning = launched
                self.settling?.cancel()
                if !launched, self.wish != nil { self.settle() }
            }
        }
    }

    // MARK: What is there now

    func refresh() {
        health = MCPClientConfig.health(entry: MCPClientConfig.read(at: configURL), expecting: plan)
        configFileExists = FileManager.default.fileExists(atPath: configURL.path)
        if let bundleID = client.bundleID {
            claudeInstalled = NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: bundleID
            ) != nil
            claudeRunning = Self.isRunning(bundleID)
        } else {
            // A command, not an application: its own files are what say it is here, and there is
            // no "it is open" to warn about.
            claudeInstalled = client.presencePaths().contains {
                FileManager.default.fileExists(atPath: $0.path)
            }
            claudeRunning = false
        }
        if case .pointsHere = health { app.noteMCPConnected(client) }
    }

    /// A quit is announced before the list forgets the app, so a terminated one is not counted
    /// as open.
    private static func isRunning(_ bundleID: String) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains { !$0.isTerminated }
    }

    /// The row came on screen: what the file says now, without the last visit's "Working."
    func arrive() {
        if !busy { note = nil }
        refresh()
    }

    /// One clause, about forty characters: what the file says, without the path in it.
    var statusText: String {
        switch health {
        case .notInstalled:
            return String(localized: "Not connected", comment: "Status")
        case .pointsHere:
            // F6: the account word every pill uses; "to this app" was a second way to say it.
            return StatusWord.connected.text
        case .pointsElsewhere:
            return String(localized: "Connected to another build", comment: "Status")
        case .outOfDate:
            return String(localized: "Connected, with other settings", comment: "Status")
        case .stalePath:
            return String(localized: "Points at a build that is gone", comment: "Status")
        case .unparseable:
            return String(localized: "Its configuration file cannot be read", comment: "Status")
        }
    }

    /// The path the entry launches, for the three states where it is the useful fact. Kept out of
    /// the status row, which is read at a glance, and out of every log.
    var commandNote: String? {
        switch health {
        case .pointsElsewhere(let command), .outOfDate(let command), .stalePath(let command):
            return String(
                format: String(localized: "It launches %@.", comment: "Label"), command)
        case .notInstalled, .pointsHere:
            return nil
        case .unparseable(let why):
            return why
        }
    }

    var level: StatusLevel {
        switch health {
        case .pointsHere: return .ok
        case .notInstalled, .pointsElsewhere, .outOfDate: return .attention
        case .stalePath, .unparseable: return .problem
        }
    }

    var actionTitle: String {
        switch health {
        case .notInstalled, .unparseable: return String(localized: "Connect", comment: "Button")
        case .pointsHere: return String(localized: "Check it works", comment: "Button")
        case .pointsElsewhere, .outOfDate, .stalePath:
            return String(localized: "Reconnect", comment: "Button")
        }
    }

    /// There is an entry of ours in that file to take out.
    var canDisconnect: Bool {
        switch health {
        case .pointsHere, .pointsElsewhere, .outOfDate, .stalePath: return true
        case .notInstalled, .unparseable: return false
        }
    }

    /// Said when the client is not on this Mac: the entry is still worth copying elsewhere.
    var missingClientNote: String {
        switch client {
        case .claudeDesktop:
            return String(
                localized: "Claude Desktop is not on this Mac. The entry to paste elsewhere is under Another MCP client, below.",
                comment: "Label")
        case .claudeCode:
            return String(
                localized: "Claude Code is not set up on this Mac yet. The entry to paste elsewhere is under Another MCP client, below.",
                comment: "Label")
        case .codex:
            return String(
                localized: "Codex is not set up on this Mac yet. The entry to paste elsewhere is under Another MCP client, below.",
                comment: "Label")
        }
    }

    // MARK: Acting

    func copyJSON() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(plan.json, forType: .string)
        copied = true
        copiedReset?.cancel()
        copiedReset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(MotionToken.copiedDwell))
            guard !Task.isCancelled else { return }
            self?.copied = false
        }
    }

    func showFile() {
        NSWorkspace.shared.activateFileViewerSelecting([configURL])
    }

    func install() async {
        refresh()
        // Claude Desktop keeps its settings in memory and writes the file back out while it is
        // open, so an entry written now is undone within minutes and the link "breaks" again
        // (2026-10-09: three Reconnects in a row, each reverted). Written while it is closed, the
        // entry is what it reads at its next launch, so the press waits for the quit (UX 41).
        if keepForQuit(.connect) { return }
        busy = true
        problem = nil
        note = nil
        do {
            // The row already says it is connected; the note is only what to do next. The
            // backup is still written beside the file, it just is not read out here.
            try MCPClientConfig.install(plan, at: configURL)
            note = restartLine
            offersOpen = client == .claudeDesktop
        } catch {
            problem = "Nothing was written. \(error)"
            busy = false
            refresh()
            return
        }
        await runSmokeTest()
        busy = false
        refresh()
        if problem == nil, case .pointsHere = health { flashConnected() }
    }

    /// Keeps a press for when Claude Desktop has quit; false when there is nothing to wait for.
    private func keepForQuit(_ wanted: QuitWish) -> Bool {
        guard client == .claudeDesktop, !QuitWish.mayWrite(clientRunning: claudeRunning) else { return false }
        note = nil
        problem = nil
        wish = wanted
        app.settingsAnnounce(wanted.line(client.title))
        return true
    }

    /// Cancel on a waiting press: nothing was written, so there is nothing to undo.
    func cancelWish() {
        settling?.cancel()
        wish = nil
    }

    /// Claude Desktop said it quit: once its process is really gone, do what was waiting. Opened
    /// again meanwhile, the wish goes on waiting for the next quit.
    private func settle() {
        guard let bundleID = client.bundleID else { return }
        settling = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: .seconds(QuitWish.settle))
                guard !Task.isCancelled else { return }
            } while !QuitWish.mayWrite(clientRunning: Self.isRunning(bundleID))
            guard let self, let wish = self.wish else { return }
            self.wish = nil
            // On a task of its own: a relaunch cancels the waiting, never a write under way.
            Task {
                switch wish {
                case .connect: await self.install()
                case .disconnect:
                    if await self.disconnect() {
                        self.app.settingsToast(L10n.format("%@ disconnected", self.client.title))
                    }
                }
            }
        }
    }

    private func flashConnected() {
        justConnected = true
        app.settingsAnnounce(L10n.format("%@ connected", client.title))
        justConnectedReset?.cancel()
        justConnectedReset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.7))
            guard !Task.isCancelled else { return }
            self?.justConnected = false
        }
    }

    /// Takes our own entry back out, under whatever name it is in there — the mirror of
    /// `install`, with the same backup and the same promise about everything else in the file.
    /// True once the entry is out; false when it failed, or waits for Claude Desktop to quit.
    @discardableResult
    func disconnect() async -> Bool {
        refresh()
        if keepForQuit(.disconnect) { return false }
        busy = true
        problem = nil
        note = nil
        defer {
            busy = false
            refresh()
        }
        guard let key = MCPClientConfig.installedKey(at: configURL) else { return true }
        do {
            try MCPClientConfig.remove(key: key, at: configURL)
        } catch {
            problem = "Nothing was written. \(error)"
            return false
        }
        justConnected = false
        offersOpen = false
        return true
    }

    /// "Open Claude Desktop" after a Connect (B6): the app, by its bundle id, as Finder would.
    func openClient() {
        guard let bundleID = client.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        offersOpen = false
    }

    /// The "Check it works" button: the same round trip with no write in front of it.
    func check() async {
        busy = true
        problem = nil
        note = nil
        await runSmokeTest()
        busy = false
        refresh()
    }

    /// Each client reads that file when it starts, and neither is restarted by Daytrace.
    private var restartLine: String {
        switch client {
        case .claudeDesktop:
            return String(localized: "Open Claude Desktop to use it.", comment: "Label")
        case .claudeCode, .codex:
            return String(localized: "Start a new session to use it.", comment: "Label")
        }
    }

    /// Resolves configuration the way the client will — no inherited environment, cwd `/` — and
    /// runs `initialize` + `tools/list` in process, off the main actor because it opens the
    /// database.
    private func runSmokeTest() async {
        let envFile = envFile
        let appDataDir = appDataDir
        let outcome: (summary: String?, mismatch: String?, failure: String?) =
            await Task.detached {
                do {
                    let config = try MCPSmokeTest.clientConfig(envFile: envFile)
                    let result = try MCPSmokeTest.run(config: config, appDataDir: appDataDir)
                    return (result.summary, result.mismatchNote, nil)
                } catch {
                    return (nil, nil, "\(error)")
                }
            }.value

        // A server that came up is the expected outcome, so only a failure is worth a line;
        // "Check it works" with nothing to report says so in one.
        if outcome.summary != nil, note == nil {
            note = String(localized: "Working.", comment: "Label")
        }
        if let mismatch = outcome.mismatch {
            problem = mismatch
        }
        if let failure = outcome.failure {
            problem = "The server did not come up: \(failure)"
        }
    }
}

/// The name the setup flow's ready page asks for (`Sources/Worklens/Setup/SetupPages.swift`),
/// which another issue owns this wave. One client, its own default, same model.
typealias ClaudeDesktopModel = MCPClientModel

// MARK: - Watching a client app open and quit

/// B6: calls back on the main actor when the app with `bundleID` launches (`true`) or quits
/// (`false`). Removes its observers when it goes, with the model that owns it.
private final class LaunchWatch {
    private var tokens: [NSObjectProtocol] = []

    init(bundleID: String, changed: @escaping @MainActor (Bool) -> Void) {
        let center = NSWorkspace.shared.notificationCenter
        for (name, launched) in [
            (NSWorkspace.didLaunchApplicationNotification, true),
            (NSWorkspace.didTerminateApplicationNotification, false),
        ] {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == bundleID else { return }
                MainActor.assumeIsolated { changed(launched) }
            })
        }
    }

    deinit {
        let center = NSWorkspace.shared.notificationCenter
        tokens.forEach(center.removeObserver)
    }
}
