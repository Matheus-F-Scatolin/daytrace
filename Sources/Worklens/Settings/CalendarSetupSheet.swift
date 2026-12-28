import AppKit
import SwiftUI
import WorklensCore

/// The Calendar setup sheet (B2): only the path that applies. This Mac's calendars granted is a
/// short card and Done; not asked yet is one button that asks macOS; Google Cloud is a three-step
/// stepper that folds each step as it is finished. The content crossfades between them and the
/// sheet takes the height of what it shows; AppKit animates the window's own resize, so the
/// motion is on the content, not on the window.
struct CalendarSetupSheet: View {
    @ObservedObject var model: AppModel
    @ObservedObject var integrations: IntegrationsModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The way picked here, which outranks what is saved until the sheet closes.
    @State private var choice: CalendarSetupPath.Choice?
    /// The setup prompt was copied or something was typed: step one is behind you.
    @State private var started = false
    /// The saved client open again under Change.
    @State private var editingClient = false
    @State private var showsSteps = false
    @State private var asking = false
    /// What has been typed, per key. Cleared the moment it is written, so nothing holds a
    /// credential in memory for longer than the save takes.
    @State private var typed: [String: String] = [:]
    @State private var caption: String?
    @State private var captionLevel: StatusLevel = .muted

    private let source = ContextSource.calendar
    private var fields: [IntegrationField] { IntegrationSetup.fields(for: source) }

    // MARK: Where things stand

    private var clientSaved: Bool { fields.allSatisfy(isSet) }

    private var hasGrant: Bool {
        if case .connected = integrations.google { return true }
        return false
    }

    private var signedIn: Bool { hasGrant && !integrations.googleNeedsReconnect }

    private var path: CalendarSetupPath {
        CalendarSetupPath.make(
            mac: integrations.macCalendar, clientSaved: clientSaved, hasGrant: hasGrant, choice: choice
        )
    }

    private var steps: CalendarCloudSteps {
        CalendarCloudSteps.make(
            started: started, clientSaved: clientSaved, editingClient: editingClient, signedIn: signedIn
        )
    }

    /// Which of the three pages is up, for the crossfade: a change inside a page is not a new page.
    private enum Page: Hashable { case granted, ask, cloud }

    private var page: Page {
        switch path {
        case .granted: return .granted
        case .askMac: return .ask
        case .googleCloud: return .cloud
        }
    }

    private var displayName: String {
        ContextSources.all(config: model.config).first { $0.id == source }?.displayName ?? "Calendar"
    }

    // MARK: The sheet

    var body: some View {
        let path = path
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 20) {
                SetupSheetHeader(
                    systemName: "calendar",
                    title: L10n.format("Set up %@", displayName),
                    subtitle: IntegrationSetup.value(for: source)
                )
                ZStack(alignment: .topLeading) {
                    content(path)
                        .id(page)
                        .transition(.opacity)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(24)
            // Arrives like the Granola sheet (B7): settles a few points after macOS slides it in.
            .setupSheetEntrance()
            footer(path)
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .background(ReaderTheme.canvas)
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: page)
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: steps)
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: integrations.google)
        .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: hasGrant)
        // Back from System Settings with Calendars turned on: the card is the news.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await integrations.refresh() }
        }
    }

    @ViewBuilder
    private func content(_ path: CalendarSetupPath) -> some View {
        switch path {
        case let .granted(staleGrant): granted(staleGrant: staleGrant)
        case let .askMac(denied): askMac(denied: denied)
        case let .googleCloud(restricted): googleCloud(macRestricted: restricted)
        }
    }

    @ViewBuilder
    private func footer(_ path: CalendarSetupPath) -> some View {
        SetupSheetFooter {
            if path.endsWithDone(steps: page == .cloud ? steps : nil) {
                Button(String(localized: "Done", comment: "Button")) { dismiss() }
                    .buttonStyle(.settingsPrimary)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(String(localized: "Close", comment: "Button")) { dismiss() }
                    .buttonStyle(.settings)
                    .keyboardShortcut(.cancelAction)
                if page == .cloud, steps.takesClient {
                    Button(String(localized: "Save", comment: "Button"), action: save)
                        .buttonStyle(.settingsPrimary)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canSave)
                }
            }
        }
    }

    // MARK: A — this Mac's calendars are read

    private func granted(staleGrant: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(ReaderTheme.Size.rowTitle)
                    .imageScale(.large)
                    .foregroundStyle(ReaderTheme.ok)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Reading this Mac's calendars", comment: "Status"))
                        .font(ReaderTheme.Size.rowTitle)
                        .foregroundStyle(ReaderTheme.text)
                    Text(String(localized: "Any Google account in Internet Accounts with Calendars on shows up here.", comment: "Label"))
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel).fill(ReaderTheme.okSoft))
            .accessibilityElement(children: .combine)
            Button(String(localized: "Open Internet Accounts", comment: "Button")) {
                MacCalendarAccess.openInternetAccounts()
            }
            .buttonStyle(.settings)
            if staleGrant {
                // The Settings row no longer carries a second "Google account" row for this (B5):
                // a sign-in Calendar no longer reads is tidied here.
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "info.circle").imageScale(.small)
                    Text(String(localized: "A Google Cloud sign-in is also saved and no longer used", comment: "Label"))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: "\u{b7}")
                    Button(String(localized: "Disconnect", comment: "Button"), action: disconnectStaleGrant)
                        .buttonStyle(.settingsLink)
                }
                .font(ReaderTheme.Size.small)
                .foregroundStyle(ReaderTheme.muted)
                .transition(.connectionReveal(reduceMotion: reduceMotion))
            }
        }
    }

    private func disconnectStaleGrant() {
        Task {
            await integrations.disconnectGoogle()
            if case .disconnected = integrations.google {
                model.settingsToast(String(localized: "Google disconnected", comment: "Toast"))
            }
        }
    }

    // MARK: B — not asked yet, or turned off

    private func askMac(denied: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "Add your Google account in Internet Accounts with Calendars on; no Google Cloud project and no weekly sign-in.", comment: "Label"))
                    .font(ReaderTheme.Size.control)
                    .foregroundStyle(ReaderTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Button(String(localized: "Learn more\u{2026}", comment: "Button")) { model.openHelp(.integrations) }
                    .buttonStyle(.settingsLink)
            }
            if denied {
                SetupSheetLine(
                    text: String(localized: "Calendar access is off for Daytrace. Turn it on in System Settings, then come back here.", comment: "Label"),
                    level: .attention
                )
            }
            HStack(spacing: 10) {
                Button(String(localized: "Open Internet Accounts", comment: "Button")) {
                    MacCalendarAccess.openInternetAccounts()
                }
                .buttonStyle(.settings)
                if denied {
                    Button(String(localized: "Open Calendar privacy settings", comment: "Button")) {
                        MacCalendarAccess.openPrivacySettings()
                    }
                    .buttonStyle(.settingsPrimary)
                } else {
                    Button(action: askMacOS) {
                        BusyButtonLabel(
                            title: String(localized: "Ask macOS for calendar access\u{2026}", comment: "Button"),
                            busy: asking
                        )
                    }
                    .buttonStyle(.settingsPrimary)
                    .disabled(asking)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(String(localized: "Can't use Internet Accounts?", comment: "Label"))
                    .font(ReaderTheme.Size.small)
                    .foregroundStyle(ReaderTheme.muted)
                Button(String(localized: "Connect through Google Cloud", comment: "Button")) { choice = .googleCloud }
                    .buttonStyle(.settingsLink)
            }
            .padding(.top, 4)
        }
    }

    private func askMacOS() {
        asking = true
        Task {
            await integrations.allowMacCalendar()
            asking = false
        }
    }

    // MARK: C — the Google Cloud stepper

    private func googleCloud(macRestricted: Bool) -> some View {
        let steps = steps
        return VStack(alignment: .leading, spacing: 0) {
            if macRestricted {
                SetupSheetLine(
                    text: String(localized: "This Mac does not allow apps to read calendars. Use Google Cloud below instead.", comment: "Label"),
                    level: .attention
                )
                .padding(.bottom, 16)
            }
            CloudStep(
                number: 1, state: steps.create,
                title: String(localized: "Create a Google Cloud client", comment: "Label"),
                railFilled: steps.railFilled(below: 0)
            ) {
                if !clientSaved { createClient }
            }
            CloudStep(
                number: 2, state: steps.paste,
                title: String(localized: "Paste the client", comment: "Label"),
                railFilled: steps.railFilled(below: 1)
            ) {
                pasteClient(folded: steps.paste == .done)
            }
            CloudStep(
                number: 3, state: steps.connect,
                title: String(localized: "Connect your Google account", comment: "Label"),
                railFilled: nil
            ) {
                if steps.connect != .todo { connectAccount }
            }
            if !macRestricted {
                Button(String(localized: "Use this Mac's calendars instead", comment: "Button")) { choice = .thisMac }
                    .buttonStyle(.settingsMutedLink)
                    .padding(.top, 18)
            }
        }
    }

    /// Step one: the prompt for an agent, and the steps it stands in for one click away.
    @ViewBuilder
    private var createClient: some View {
        Text(String(localized: "Paste this prompt into Claude Code or Codex; it sets up Google Cloud and tells you what to paste.", comment: "Label"))
            .font(ReaderTheme.Size.control)
            .foregroundStyle(ReaderTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 14) {
            if let prompt = IntegrationSetup.agentPrompt(for: source) {
                ConnectionCopyButton(
                    title: String(localized: "Copy setup prompt", comment: "Button"), value: prompt,
                    onCopy: { started = true }
                )
            }
            SettingsDisclosureButton(
                title: String(localized: "Or do it yourself", comment: "Disclosure"),
                isOpen: Binding(
                    get: { showsSteps },
                    set: { open in
                        withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) { showsSteps = open }
                    }
                )
            )
        }
        if showsSteps {
            SettingsPanel {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(IntegrationSetup.steps(for: source)) { step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(verbatim: "\(step.number).")
                                .monospacedDigit()
                            VStack(alignment: .leading, spacing: 2) {
                                Text(step.text)
                                    .foregroundStyle(ReaderTheme.text)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let link = step.link, let label = step.linkLabel {
                                    Link(label, destination: link)
                                        .foregroundStyle(ReaderTheme.accentInk)
                                }
                            }
                        }
                    }
                }
            }
            .transition(.connectionReveal(reduceMotion: reduceMotion))
        }
    }

    /// Step two: the two fields, or "Client saved · Change" once both are stored.
    @ViewBuilder
    private func pasteClient(folded: Bool) -> some View {
        if folded {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(localized: "Client saved", comment: "Label"))
                if fields.allSatisfy(isEditable) {
                    Text(verbatim: "\u{b7}")
                    Button(String(localized: "Change", comment: "Button")) { editingClient = true }
                        .buttonStyle(.settingsLink)
                }
            }
            .font(ReaderTheme.Size.control)
            .foregroundStyle(ReaderTheme.muted)
        } else {
            ForEach(fields) { field in
                VStack(alignment: .leading, spacing: 4) {
                    SetupSheetSecureField(
                        label: field.label, prompt: field.prompt,
                        text: binding(for: field), editable: isEditable(field)
                    )
                    if let hint = hint(for: field) {
                        SetupSheetLine(text: hint.text, level: hint.level)
                    }
                }
            }
        }
        if let caption {
            SetupSheetLine(text: caption, level: captionLevel)
        }
    }

    /// Step three: the browser, the wait for it, then the address.
    @ViewBuilder
    private var connectAccount: some View {
        switch integrations.google {
        case .notConfigured:
            EmptyView()
        case .disconnected:
            if let problem = integrations.storeError {
                SetupSheetLine(text: problem, level: .problem)
            }
            Text(String(localized: "While your project is in Testing, Google asks you to sign in again every 7 days.", comment: "Label"))
                .font(ReaderTheme.Size.small)
                .foregroundStyle(ReaderTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(String(localized: "Connect Google\u{2026}", comment: "Button")) { Task { await integrations.connectGoogle() } }
                .buttonStyle(.settingsPrimary)
        case .connecting:
            GoogleWaitingStrip(
                reopen: { Task { await integrations.reopenGoogleConsent() } },
                cancel: { Task { await integrations.cancelGoogleConnect() } },
                inset: 0
            )
        case let .connected(email):
            HStack(spacing: 8) {
                SettingsPill(integrations.googleNeedsReconnect ? .needsReconnecting : .connected, subject: "Google")
                    .fixedSize()
                if let email {
                    Text(email)
                        .font(ReaderTheme.Size.control)
                        .foregroundStyle(ReaderTheme.muted)
                        // A long address is cut in the middle, never broken over lines.
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(email)
                        .textSelection(.enabled)
                        .transition(Theme.Motion.transition(
                            .move(edge: .leading).combined(with: .opacity), reduceMotion: reduceMotion
                        ))
                }
                if integrations.googleNeedsReconnect || email == nil {
                    Button(String(localized: "Reconnect", comment: "Button")) { Task { await integrations.connectGoogle() } }
                        .buttonStyle(.settingsPrimary)
                }
            }
            if integrations.googleNeedsReconnect {
                SetupSheetLine(
                    text: String(localized: "Your Google sign-in expired, so Calendar is paused.", comment: "Label"),
                    level: .attention
                )
            } else if email == nil {
                // `connect` records the address in app_state; a grant from before it did has none,
                // and reading it off the item would prompt on a rebuilt binary (#36).
                SetupSheetLine(text: GoogleGrantStatus.addressUnknownNote)
            }
        case let .failed(message):
            SetupSheetLine(text: message, level: .problem)
            Button(String(localized: "Try again", comment: "Button")) { Task { await integrations.connectGoogle() } }
                .buttonStyle(.settings)
        }
    }

    // MARK: The client fields

    private func binding(for field: IntegrationField) -> Binding<String> {
        Binding(
            get: { typed[field.key] ?? "" },
            set: { value in
                typed[field.key] = value
                caption = nil
                if !value.isEmpty { started = true }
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

    /// The line under a field: where a locked value comes from, a paste that cannot be this
    /// credential, a shape worth a second look, "Looks right", or that one is already saved.
    private func hint(for field: IntegrationField) -> (text: String, level: StatusLevel)? {
        if let locked = layer(of: field).lockedNote { return (locked, .muted) }
        let value = IntegrationSetup.normalize(typed[field.key] ?? "")
        if !value.isEmpty {
            if let problem = IntegrationSetup.entryError(field, value) { return (problem, .problem) }
            // `shapeNote` rather than `shapeWarning`: nothing has been saved yet (#135).
            if let note = IntegrationSetup.shapeNote(field, value) { return (note, .attention) }
            return (String(localized: "Looks right", comment: "Label"), .ok)
        }
        if isSet(field) {
            return (String(localized: "Already set. Paste a new one to replace it.", comment: "Label"), .muted)
        }
        return nil
    }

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

    /// Writes what is typed. Step two folds and Connect opens; a shape worth a second look stays
    /// under it.
    private func save() {
        var warnings: [String] = []
        for (field, value) in pending {
            do {
                try model.applySetting(field.key, value)
                if let warning = IntegrationSetup.shapeWarning(field, value) { warnings.append(warning) }
            } catch {
                caption = "\(error)"
                captionLevel = .problem
                return
            }
        }
        // Gone as soon as it is written: nothing holds a credential for longer than the save.
        typed = [:]
        started = true
        editingClient = false
        if warnings.isEmpty {
            caption = nil
        } else {
            caption = warnings.joined(separator: " ")
            captionLevel = .attention
        }
    }
}

// MARK: - One step of the stepper

/// A numbered dot, the step's title and what it needs, and the rail down to the next step, which
/// fills in the accent once this step is done.
private struct CloudStep<Content: View>: View {
    let number: Int
    let state: CalendarCloudSteps.Step
    let title: String
    /// Nil on the last step, which has no rail under it.
    let railFilled: Bool?
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            StepDot(number: number, state: state)
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(ReaderTheme.Size.rowTitle.weight(state == .current ? .medium : .regular))
                    .foregroundStyle(state == .todo ? ReaderTheme.muted : ReaderTheme.text)
                    .frame(minHeight: 22)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityValue(state == .done ? String(localized: "Done", comment: "VoiceOver") : "")
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, railFilled == nil ? 0 : 20)
        }
        .background(alignment: .topLeading) {
            if let railFilled {
                ZStack(alignment: .top) {
                    Rectangle().fill(ReaderTheme.line)
                    Rectangle().fill(ReaderTheme.accent)
                        .scaleEffect(x: 1, y: railFilled || reduceMotion ? 1 : 0.001, anchor: .top)
                        .opacity(railFilled ? 1 : 0)
                }
                .frame(width: 2)
                .padding(.top, 26)
                .padding(.bottom, 4)
                .padding(.leading, 10)
                .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: railFilled)
                .accessibilityHidden(true)
            }
        }
    }
}

/// 1, 2, 3: muted while ahead, ringed in the accent while it is the one you are on, and a check on
/// the accent once it is done, popping in on the lift spring.
private struct StepDot: View {
    let number: Int
    let state: CalendarCloudSteps.Step
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(state == .done ? ReaderTheme.accent : ReaderTheme.canvas)
            Circle().strokeBorder(state == .todo ? ReaderTheme.line : ReaderTheme.accent, lineWidth: 1.5)
            if state == .done {
                Image(systemName: "checkmark")
                    .font(ReaderTheme.Size.axis.weight(.bold))
                    .foregroundStyle(.white)
                    .transition(.asymmetric(
                        insertion: Theme.Motion.transition(
                            .scale(scale: MotionToken.statusGlyphFrom).combined(with: .opacity),
                            reduceMotion: reduceMotion
                        ),
                        removal: .opacity
                    ))
            } else {
                Text(verbatim: "\(number)")
                    .font(ReaderTheme.Size.axis.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(state == .current ? ReaderTheme.accentInk : ReaderTheme.muted)
                    .transition(.opacity)
            }
        }
        .frame(width: 22, height: 22)
        .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: state)
        .accessibilityHidden(true)
    }
}
