import AppKit
import SwiftUI
import WorklensCore

/// The rows of Settings → Connections' Summaries list (A1): only the ways in the order. Each has
/// its grip while there are two or more, its glyph, its name, and one line under it. The row in
/// use carries a small "In use" tag and says what it summarizes with; the others are quieter and
/// say when they step in. A row that stopped working (signed out, not installed) keeps its pill
/// and the one control that fixes it. Disconnect, and Change key for Gemini, show while the
/// pointer is over the row.

// MARK: - The layout every row shares

/// The grip, the glyph, the name with its tag, the line and a note, then the controls; whatever
/// opens under the row (a key field, a confirm) in `tail`.
struct SummaryOrderRowLayout<Trailing: View, Tail: View>: View {
    let provider: SummaryProvider
    /// The row's own fact: what it summarizes with, or what is wrong. The first row's line; below
    /// the first, a note when it is news (the row is not connected).
    let fact: String
    var factTone: SettingsRowNote.Tone = .muted
    let isConnected: Bool
    var note: SettingsRowNote?
    /// For VoiceOver, which cannot point at the row to make its Disconnect show.
    var disconnect: (() -> Void)?
    @ViewBuilder var trailing: (_ revealed: Bool) -> Trailing
    @ViewBuilder var tail: Tail
    @State private var hovered = false
    @Environment(\.summaryOrderPlace) private var place
    @Environment(\.summaryOrderMove) private var move
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let order = place?.order ?? [provider]
        let fallback = SummaryOrder.fallbackLine(provider, in: order)
        let inUse = place?.inUse ?? false
        // With one row there is nothing to be quieter than.
        let quiet = !inUse && (place?.movable ?? false)
        let shownNote = note ?? (fallback != nil && !isConnected ? SettingsRowNote(text: fact, tone: .attention) : nil)
        ConnectionRowStack {
            HStack(alignment: .center, spacing: 20) {
                HStack(alignment: .center, spacing: 12) {
                    SummaryOrderGrip(provider: provider, rowHovered: hovered)
                    HStack(alignment: .center, spacing: 12) {
                        ConnectionGlyph(brand: provider.brand)
                            .opacity(quiet ? 0.7 : 1)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(alignment: .center, spacing: 8) {
                                Text(SummaryConnection.name(provider))
                                    .font(ReaderTheme.Size.rowTitle)
                                    .foregroundStyle(quiet ? ReaderTheme.text.opacity(0.78) : ReaderTheme.text)
                                if inUse {
                                    SummaryInUseTag()
                                        .transition(Theme.Motion.transition(
                                            .scale(scale: 0.85).combined(with: .opacity), reduceMotion: reduceMotion))
                                }
                            }
                            .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: inUse)
                            // "Verified just now" shows on any row; a quiet one goes back to its line.
                            let showsFact = fallback == nil || factTone == .ok
                            let line = showsFact ? fact : fallback ?? fact
                            Text(line)
                                .font(ReaderTheme.Size.rowDetail)
                                .foregroundStyle(SettingsRowNote(text: line, tone: showsFact ? factTone : .muted).color)
                                .fixedSize(horizontal: false, vertical: true)
                                // The line follows the order while a row is dragged: it cross-fades.
                                .contentTransition(.opacity)
                                .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: line)
                            if let shownNote {
                                Text(shownNote.text)
                                    .font(ReaderTheme.Size.rowDetail)
                                    .foregroundStyle(shownNote.color)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.top, 2)
                                    .contentTransition(.opacity)
                                    .transition(.opacity)
                            }
                        }
                        .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: shownNote)
                    }
                    .accessibilityElement(children: .combine)
                    .summaryOrderActions(provider, place: place, move: move)
                    .accessibilityActions {
                        if let disconnect {
                            Button(String(localized: "Disconnect", comment: "Button"), action: disconnect)
                        }
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 10) { trailing(hovered || (place?.held ?? false)) }
                    .fixedSize()
            }
            .padding(.vertical, 12)
            .frame(minHeight: 56)
        } tail: {
            tail
        }
        .onHover { hovered = $0 }
    }
}

extension SummaryOrderRowLayout where Tail == EmptyView {
    init(
        provider: SummaryProvider, fact: String, factTone: SettingsRowNote.Tone = .muted, isConnected: Bool,
        note: SettingsRowNote? = nil, disconnect: (() -> Void)? = nil,
        @ViewBuilder trailing: @escaping (_ revealed: Bool) -> Trailing
    ) {
        self.init(
            provider: provider, fact: fact, factTone: factTone, isConnected: isConnected, note: note,
            disconnect: disconnect, trailing: trailing, tail: { EmptyView() }
        )
    }
}

extension SummaryProvider {
    /// The mark in the row's glyph.
    var brand: BrandMark {
        switch self {
        case .claude: .claude
        case .codex: .openAI
        case .gemini: .gemini
        }
    }
}

/// "In use", with a dot, beside the name of the way Daytrace summarizes with (A1).
struct SummaryInUseTag: View {
    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(ReaderTheme.accent)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(String(localized: "In use", comment: "Tag beside the way Daytrace summarizes with"))
                .font(ReaderTheme.Size.axis.weight(.medium))
                .foregroundStyle(ReaderTheme.accentInk)
        }
        .padding(.leading, 5)
        .padding(.trailing, 6)
        .padding(.vertical, 1)
        .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.chip, style: .continuous).fill(ReaderTheme.accentSoft))
        .fixedSize()
    }
}

// MARK: - Quiet buttons

/// A small text button that washes on hover: "Disconnect" and "Change key" on a row, and
/// "+ Connect ChatGPT or Gemini" under the list (A1). `danger` turns it the warning colour on
/// a soft accent wash while the pointer is on it.
struct SummaryQuietButtonStyle: ButtonStyle {
    var danger = false

    func makeBody(configuration: Configuration) -> some View {
        SummaryQuietButtonBody(danger: danger, label: configuration.label, isPressed: configuration.isPressed)
    }
}

private struct SummaryQuietButtonBody<Label: View>: View {
    let danger: Bool
    let label: Label
    let isPressed: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lit = hovered && isEnabled
        label
            .font(ReaderTheme.Size.rowDetail)
            .lineLimit(1)
            .foregroundStyle(lit ? (danger ? ReaderTheme.warn : ReaderTheme.text) : ReaderTheme.muted)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.segment, style: .continuous)
                    .fill(danger ? ReaderTheme.accentSoft : ReaderTheme.rail)
                    .opacity(lit ? 1 : 0)
            )
            .opacity(isEnabled ? (isPressed ? 0.7 : 1) : 0.5)
            .scaleEffect(Theme.Motion.pressScale(isPressed && isEnabled, reduceMotion: reduceMotion))
            .contentShape(Rectangle())
            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: lit)
            .animation(Theme.Motion.animation(.press, reduceMotion: reduceMotion), value: isPressed)
            .onHover { hovered = $0 }
    }
}

/// A quiet button that shows only while the pointer is over its row, or while it has the keyboard.
struct SummaryRowGhostButton: View {
    let title: String
    let revealed: Bool
    var danger = false
    let action: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(title, action: action)
            .buttonStyle(SummaryQuietButtonStyle(danger: danger))
            .focused($focused)
            .opacity(revealed || focused ? 1 : 0)
            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: revealed)
    }
}

// MARK: - The lines a row says

/// What went wrong the last time, or a sign-in that ends inside the week: the only things worth a
/// note under a row whose line already says where it stands (B4).
@MainActor
func summaryRowNote(_ model: AppModel, _ connection: SummaryConnection) -> SettingsRowNote? {
    if let problem = model.summaryRowProblem(connection.provider) {
        return SettingsRowNote(text: problem.text, tone: .attention)
    }
    if let ends = connection.expiryWarning(timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent) {
        return SettingsRowNote(text: ends, tone: .attention)
    }
    return nil
}

/// The row's own fact (B4): what it summarizes with, and when it last did.
@MainActor
func summaryRowDetail(_ model: AppModel, _ connection: SummaryConnection) -> String {
    connection.shortStateLine(
        lastSummary: model.lastSummaryByProvider[connection.provider.rawValue],
        timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent
    )
}

// MARK: - Claude and ChatGPT

/// Claude or ChatGPT in the order, through the command on this Mac. Disconnect takes it out at
/// once, with Undo, and leaves the command signed in. A sign-in that ran out keeps the row, with
/// its pill and the sign-in command to copy; the sign-in itself is the person's, in Terminal.
struct PlanOrderRow: View {
    @ObservedObject var model: AppModel
    let provider: SummaryProvider
    /// A re-check that has run past `MotionToken.quietDelay` (D4), so a quick one never flickers
    /// a line in.
    @State private var showsRecheck = false

    private var connection: SummaryConnection {
        SummaryConnection.make(
            provider, config: model.config, status: provider.tool.flatMap { model.subscriptionStatuses[$0] }
        )
    }

    var body: some View {
        let connection = connection
        let fact = summaryRowDetail(model, connection)
        SummaryOrderRowLayout(
            provider: provider,
            fact: fact,
            factTone: connection.isConnected || connection.state == .checking ? .muted : .attention,
            isConnected: connection.isConnected || connection.state == .checking,
            note: note(connection),
            disconnect: disconnect
        ) { revealed in
            if let pill = pill(connection) { pill }
            controls(connection)
            if let help = model.summaryRowProblem(provider)?.help {
                Button(String(localized: "Learn more\u{2026}", comment: "Button")) { model.openTroubleshooting(help) }
                    .buttonStyle(.settingsMutedLink)
            }
            SummaryRowGhostButton(
                title: String(localized: "Disconnect", comment: "Button"), revealed: revealed, danger: true,
                action: disconnect
            )
        }
        .task(id: model.subscriptionStatusTask != nil) { await followRecheck(model.subscriptionStatusTask != nil) }
    }

    private func disconnect() {
        model.disconnectSummaryProviderUndoably(provider)
    }

    /// A connected row needs no pill: being in the list, and the tag, say it. One that stopped
    /// working says so.
    private func pill(_ connection: SummaryConnection) -> SettingsPill? {
        switch connection.state {
        case .signedOut, .notSubscription:
            return SettingsPill(StatusWord.account(connected: false, lapsed: true), pulses: true)
        case .notInstalled:
            return SettingsPill(text: String(localized: "Not installed", comment: "Pill"), kind: .off)
        case .checking, .needsKey, .ready, .connected:
            return nil
        }
    }

    @ViewBuilder
    private func controls(_ connection: SummaryConnection) -> some View {
        switch connection.state {
        case .signedOut, .notSubscription:
            if let command = connection.loginCommand {
                ConnectionCopyButton(
                    title: String(localized: "Copy sign-in command", comment: "Button"), value: command
                )
                .help(command)
            }
        case .notInstalled:
            if let install = SetupLinks.install(provider) {
                Link(
                    provider == .claude ? SetupCopy.installClaudeLabel : SetupCopy.installCodexLabel,
                    destination: install
                )
                .font(ReaderTheme.Size.control)
                .foregroundStyle(ReaderTheme.accentInk)
            }
        case .checking:
            // Only before the first answer: a spinner the size of a pill's glyph (D4).
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.7)
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
        case .needsKey, .ready, .connected:
            EmptyView()
        }
    }

    /// Looking, then whatever went wrong last time: the freshest news first.
    private func note(_ connection: SummaryConnection) -> SettingsRowNote? {
        if showsRecheck, let line = connection.recheckLine {
            return SettingsRowNote(text: line)
        }
        return summaryRowNote(model, connection)
    }

    /// Coming back from Terminal re-asks the command (D4). A re-check that runs past the quiet
    /// delay puts "Looking for your … sign-in" under the row; one that ends sooner says nothing.
    private func followRecheck(_ running: Bool) async {
        guard running else {
            showsRecheck = false
            return
        }
        try? await Task.sleep(for: .seconds(MotionToken.quietDelay))
        guard !Task.isCancelled else { return }
        showsRecheck = true
    }
}

// MARK: - Gemini

/// Gemini in the order. Change key opens a full-width field under the row (B8) that asks Google
/// about the key, saves it only when Google knows it, then closes and says "Verified just now". The key itself is never
/// drawn, masked or not. Disconnect forgets the key, so it asks first, inline.
struct GeminiOrderRow: View {
    @ObservedObject var model: AppModel
    let row: AccountRow
    @State private var editing = false
    @State private var confirming = false
    @State private var verified = false
    /// So a second key verified inside the flash keeps its own full moment of green.
    @State private var verifiedReset: Task<Void, Never>?
    @State private var light = 0
    @Environment(\.summaryOrderPlace) private var place
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let connection = SummaryConnection.make(.gemini, config: model.config, status: nil)
        SummaryOrderRowLayout(
            provider: .gemini,
            fact: verified
                ? String(localized: "Verified just now", comment: "Setting detail")
                : summaryRowDetail(model, connection),
            factTone: verified ? .ok : .muted,
            isConnected: connection.isConnected,
            note: note ?? summaryRowNote(model, connection),
            disconnect: row.isStored ? askToDisconnect : nil
        ) { revealed in
            if row.isEditable {
                SummaryRowGhostButton(
                    title: String(localized: "Change key", comment: "Menu item"), revealed: revealed || editing,
                    action: begin
                )
                .disabled(editing)
            }
            if row.isStored {
                SummaryRowGhostButton(
                    title: String(localized: "Disconnect", comment: "Button"), revealed: revealed || confirming,
                    danger: true, action: askToDisconnect
                )
            }
        } tail: {
            if editing {
                GeminiKeyEntry(
                    model: model, row: row,
                    cancel: { animate { editing = false } },
                    done: { accepted in
                        animate { editing = false }
                        if accepted { flashVerified() }
                    }
                )
                // Under the name, past the grip and the glyph.
                .padding(.leading, (place?.movable ?? false) ? 76 : 42)
                .padding(.bottom, 14)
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
        .settingsFlash(light)
        .onAppear(perform: takeVerified)
        .onChange(of: model.settingsVerifiedKey) { _, _ in takeVerified() }
        // A press in the key field or on the confirm is typing, not a drag (B1).
        .preference(key: SummaryRowHoldsInput.self, value: editing || confirming ? [.gemini] : [])
    }

    /// Under the row: the lock, or what Google said about the last key saved.
    private var note: SettingsRowNote? {
        if let lock = model.settingLock(row.provider.envKey) { return SettingsRowNote(text: lock) }
        if let said = model.settingsFailures[row.provider.envKey] { return SettingsRowNote(text: said, tone: .attention) }
        return nil
    }

    private func animate(_ change: () -> Void) {
        withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), change)
    }

    private func begin() {
        animate {
            confirming = false
            editing = true
        }
    }

    private func askToDisconnect() {
        animate {
            editing = false
            confirming = true
        }
    }

    /// The connect panel checked the key this row is now drawn for.
    private func takeVerified() {
        guard model.settingsVerifiedKey == row.provider else { return }
        model.settingsVerifiedKey = nil
        flashVerified()
    }

    /// The row lights up and says "Verified just now" in green for a moment, then its own line again.
    private func flashVerified() {
        verified = true
        // After the row is drawn, or the light has nothing to change from.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            light += 1
        }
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
            model.settingsFailures[row.provider.envKey] = nil
            animate { confirming = false }
            model.settingsToast(String(localized: "Gemini disconnected", comment: "Toast"))
        } catch {
            model.settingsFailures[row.provider.envKey] = "\(error)"
        }
    }
}

/// A Gemini key typed in (#246): the field, a line about what a key looks like, and Save, which
/// asks Google whether it knows the key and writes it only then. Accepted, Save shows a check for
/// a moment and the field closes. Refused, nothing is saved, the field shakes and the reason
/// replaces the hint with the text selected, so the next paste is the next step. With no answer
/// from Google, Save anyway writes it unchecked, so being offline never blocks setup.
///
/// On a row (Change key) it has a label and Cancel; in the connect panel Save sits beside the
/// field. The typed value goes as soon as it is written, and is never drawn, logged or kept.
struct GeminiKeyEntry: View {
    @ObservedObject var model: AppModel
    let row: AccountRow
    /// From the connect panel: Gemini joins the end of the order.
    var joiningAtEnd = false
    /// Nil in the panel, where clicking away or × closes instead.
    var cancel: (() -> Void)?
    /// Escape in the field when there is no Cancel.
    var escape: (() -> Void)?
    /// Saved; true when Google said it knows the key.
    let done: (_ accepted: Bool) -> Void
    @State private var typed = ""
    /// Why the key was not saved, in place of the live hint until you type again.
    @State private var caption: AccountCaption?
    /// Google did not answer: Save anyway is offered beside the reason.
    @State private var unanswered = false
    @State private var checking: Task<Void, Never>?
    @State private var accepted = false
    @State private var shakes: CGFloat = 0
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var busy: Bool { checking != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if cancel != nil {
                Text(row.isSet
                    ? String(localized: "New Gemini key", comment: "Label")
                    : String(localized: "Gemini key", comment: "Label"))
                    .font(ReaderTheme.Size.small.weight(.medium))
                    .foregroundStyle(ReaderTheme.muted)
            }
            HStack(spacing: 8) {
                SecureField("AIza\u{2026}", text: $typed)
                    .textFieldStyle(SettingsFieldStyle())
                    .focused($focused)
                    .onSubmit(save)
                    .onExitCommand { (cancel ?? escape)?() }
                    .disabled(busy)
                    .accessibilityLabel(L10n.format("%@ key", "Gemini"))
                    .modifier(ShakeEffect(travel: shakes))
                if cancel == nil { saveButton }
            }
            let hint = caption ?? Accounts.liveHint(typed, for: row.provider)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: hint.level.hintSymbol).imageScale(.small)
                Text(hint.text).fixedSize(horizontal: false, vertical: true)
                if unanswered {
                    Button(String(localized: "Save anyway", comment: "Button"), action: saveUnchecked)
                        .buttonStyle(.settingsMutedLink)
                        .transition(.opacity)
                }
            }
            .font(ReaderTheme.Size.small)
            .foregroundStyle(hint.level.hintColor)
            .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: hint)
            if let cancel {
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    Button(String(localized: "Cancel", comment: "Button")) {
                        guard !busy else { return }
                        cancel()
                    }
                    .buttonStyle(.settings)
                    .disabled(busy)
                    saveButton
                }
            }
        }
        // The field gives up the caret while Google is asked, so Esc is answered here: not yet.
        .settingsEscapeLayer(isOpen: cancel != nil) { if !busy { cancel?() } }
        .task {
            // The panel slides in first; a field focused mid-slide draws its ring in the wrong place.
            if cancel == nil { try? await Task.sleep(for: .milliseconds(260)) }
            focused = true
        }
        .onChange(of: typed) { _, _ in
            guard !busy else { return }
            caption = nil
            unanswered = false
        }
        // Closed while Google was being asked: nothing is saved.
        .onDisappear { checking?.cancel() }
        .pointerBackAfterTyping()
    }

    /// Save, a spinner while Google answers, then a check for a moment. The width never changes.
    private var saveButton: some View {
        let title = String(localized: "Save", comment: "Button")
        return Button(action: save) {
            ZStack {
                BusyButtonLabel(title: title, busy: busy && !accepted).opacity(accepted ? 0 : 1)
                if accepted {
                    Image(systemName: "checkmark")
                        .fontWeight(.bold)
                        .transition(Theme.Motion.transition(
                            .scale(scale: MotionToken.statusGlyphFrom).combined(with: .opacity),
                            reduceMotion: reduceMotion))
                        .accessibilityLabel(String(localized: "Verified just now", comment: "Setting detail"))
                }
            }
            .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: accepted)
        }
        .buttonStyle(.settingsPrimary)
        .disabled(busy || typed.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    /// Ask Google first, write second (`KeyCheck`), so a mistyped key never replaces a working one.
    private func save() {
        guard !busy else { return }
        let entry = Accounts.entry(typed, for: row.provider)
        guard let value = entry.key else {
            if let caption = entry.caption { refuse(caption) }
            return
        }
        caption = nil
        unanswered = false
        checking = Task {
            let answer = await model.verifyCredential(row.provider, typed: value)
            guard !Task.isCancelled else { return }
            switch answer.map(KeyCheck.init) {
            case .accepted:
                guard write(value) else { return }
                accepted = true
                // Long enough to see the check.
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 200 : 500))
                done(true)
            case let .refused(caption):
                checking = nil
                refuse(caption)
            case let .unreachable(caption):
                checking = nil
                refuse(caption)
                unanswered = true
            case nil:
                checking = nil
            }
        }
    }

    /// Nobody answered and you want the key anyway.
    private func saveUnchecked() {
        guard !busy, let value = Accounts.entry(typed, for: row.provider).key, write(value) else { return }
        if cancel != nil { model.settingsToast(SettingsCopy.saved(L10n.format("%@ key", "Gemini"))) }
        done(false)
    }

    /// Writes the key and drops the typed value. False when the settings file would not take it.
    private func write(_ value: String) -> Bool {
        do {
            try model.setCredential(row.provider, value, joiningAtEnd: joiningAtEnd)
            model.settingsFailures[row.provider.envKey] = nil
            typed = ""
            return true
        } catch {
            checking = nil
            refuse(AccountCaption("\(error)", .problem))
            return false
        }
    }

    /// Nothing was saved: the field shakes, says why, and holds the text selected.
    private func refuse(_ reason: AccountCaption) {
        caption = reason
        model.settingsAnnounce(reason.text)
        // The field was disabled while Google was asked, so it takes the caret a turn later.
        Task { @MainActor in
            focused = true
            try? await Task.sleep(for: .milliseconds(30))
            (NSApp.keyWindow?.firstResponder as? NSText)?.selectAll(nil)
        }
        guard !reduceMotion else { return }
        withAnimation(.linear(duration: ShakeEffect.duration)) { shakes += 1 }
    }
}
