import AppKit
import SwiftUI
import WorklensCore

/// The ways of summarizing that are not in the order yet (A1), behind the small "+ Connect
/// ChatGPT or Gemini" under the Summaries list, or "Connect a way to summarize" with none. A
/// panel hangs from the top of Settings over a dimmed page: a click outside it, Escape or its ×
/// closes it. It stays open while you go to Terminal to sign in.
///
/// A plan connects by its sign-in command in Terminal: come back signed in, and the card whose
/// command you copied finishes by itself (UX 40). Signed in already, Connect does it. Gemini
/// connects by a key pasted in and checked with Google. A way that connects joins the end of the
/// order and the panel closes.

// MARK: - Opening it

private struct SummaryConnectPanelKey: EnvironmentKey {
    static let defaultValue: Binding<Bool>? = nil
}

extension EnvironmentValues {
    /// Whether the connect panel is open, set by `SettingsPage`, which draws it over the page.
    var summaryConnectPanel: Binding<Bool>? {
        get { self[SummaryConnectPanelKey.self] }
        set { self[SummaryConnectPanelKey.self] = newValue }
    }
}

/// Under the Summaries list: the plain button with nothing in the order, the quiet one naming
/// what is missing otherwise, and nothing once all three are in.
struct SummaryConnectMore: View {
    let rows: [SummaryProvider]
    @Environment(\.summaryConnectPanel) private var panel

    var body: some View {
        if rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(String(localized: "Nothing summarizes your screenshots yet. Any one way is enough.", comment: "Settings empty state"))
                    .font(ReaderTheme.Size.moment)
                    .foregroundStyle(ReaderTheme.text.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                Button(String(localized: "Connect a way to summarize", comment: "Button"), action: open)
                    .buttonStyle(.settings)
            }
            .padding(.top, 18)
            .padding(.bottom, 4)
        } else if let label = SummaryOrder.connectMoreLabel(rows: rows) {
            Button(action: open) {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .imageScale(.small)
                        .fontWeight(.semibold)
                        .accessibilityHidden(true)
                    Text(label)
                }
            }
            .buttonStyle(SummaryQuietButtonStyle())
            .padding(.top, 8)
            .padding(.leading, -8)
        }
    }

    private func open() {
        panel?.wrappedValue = true
    }
}

// MARK: - The layer over the page

/// The dimmed page and the panel hanging from its top, drawn by `SettingsPage` over everything
/// but the toast. Nothing at all while it is closed, so it takes no clicks.
struct SummaryConnectPanelLayer: View {
    @ObservedObject var model: AppModel
    @Binding var shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if shown {
                Color.black
                    .opacity(0.18)
                    .contentShape(Rectangle())
                    .onTapGesture { shown = false }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                SummaryConnectPanel(model: model, isOpen: { shown }) { shown = false }
                    .transition(Theme.Motion.transition(
                        .offset(y: -24).combined(with: .opacity), reduceMotion: reduceMotion))
            }
        }
        .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: shown)
    }
}

// MARK: - The panel

struct SummaryConnectPanel: View {
    @ObservedObject var model: AppModel
    /// Whether the panel is still up, asked at the moment a sign-in is about to connect itself.
    let isOpen: () -> Bool
    let close: () -> Void
    /// What was missing when it opened. Held, so a way that connects from here does not vanish
    /// from under the pointer before the panel closes.
    @State private var offered: [SummaryProvider]?

    var body: some View {
        let rows = SummaryOrder.rows(model.config)
        let offered = offered ?? SummaryOrder.unconnected(rows)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text(SummaryOrder.panelTitle(rows: rows.filter { !offered.contains($0) }))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(ReaderTheme.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .imageScale(.small)
                        .fontWeight(.semibold)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SummaryQuietButtonStyle())
                .padding(.top, -4)
                .padding(.trailing, -10)
                .accessibilityLabel(String(localized: "Close", comment: "Button"))
                .help(String(localized: "Close", comment: "Button"))
            }
            Text(SummaryOrder.panelNote(rows: rows.filter { !offered.contains($0) }))
                .font(ReaderTheme.Size.rowDetail)
                .foregroundStyle(ReaderTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
                .padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(offered, id: \.self) { provider in
                    if provider == .gemini {
                        GeminiOption(model: model, close: close)
                    } else {
                        PlanOption(model: model, provider: provider, isOpen: isOpen, close: close)
                    }
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 14)
        .frame(width: 460)
        .background(
            UnevenRoundedRectangle(
                bottomLeadingRadius: ReaderTheme.Radius.card, bottomTrailingRadius: ReaderTheme.Radius.card,
                style: .continuous
            )
            .fill(ReaderTheme.canvas)
            .shadow(color: .black.opacity(0.16), radius: 20, y: 12)
        )
        .overlay(
            UnevenRoundedRectangle(
                bottomLeadingRadius: ReaderTheme.Radius.card, bottomTrailingRadius: ReaderTheme.Radius.card,
                style: .continuous
            )
            .strokeBorder(ReaderTheme.line)
            .padding(.top, -1)
        )
        // The filled panel takes the clicks on it, so only a click on the dimmed page closes it.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onAppear {
            if self.offered == nil { self.offered = SummaryOrder.unconnected(SummaryOrder.rows(model.config)) }
        }
    }
}

/// One way in the panel: a white card with its name, a line about what it is, and what connects it.
private struct OptionCard<Content: View>: View {
    let title: String
    let blurb: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(ReaderTheme.Size.rowTitle.weight(.medium))
                .foregroundStyle(ReaderTheme.text)
                .accessibilityAddTraits(.isHeader)
            Text(blurb)
                .font(ReaderTheme.Size.rowDetail)
                .foregroundStyle(ReaderTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            content
                .padding(.top, 10)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel, style: .continuous).fill(ReaderTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.panel, style: .continuous).strokeBorder(ReaderTheme.line))
    }
}

/// Claude or ChatGPT: sign in with the command in Terminal and come back, and it connects by
/// itself if the command was copied here (UX 40). Connect asks the command again and adds the
/// plan only if it is signed in with one. Signed in already, Connect alone.
private struct PlanOption: View {
    @ObservedObject var model: AppModel
    let provider: SummaryProvider
    let isOpen: () -> Bool
    let close: () -> Void
    @State private var connecting = false
    /// This card's command was copied while the panel was up.
    @State private var copied = false
    /// The sign-in was just seen and connects by itself after a moment, so Connect steps aside.
    @State private var finishing = false
    /// Connect came back without connecting (D4): the state it was in when it did, so the line
    /// stays until the state moves on.
    @State private var refusedIn: SummaryConnection.State?
    @State private var shakes: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var connection: SummaryConnection {
        SummaryConnection.make(
            provider, config: model.config, status: provider.tool.flatMap { model.subscriptionStatuses[$0] }
        )
    }

    var body: some View {
        let connection = connection
        OptionCard(title: title, blurb: blurb) {
            VStack(alignment: .leading, spacing: 0) {
                // Over each other, so signed out crossfades to signed in without a jump.
                ZStack(alignment: .topLeading) {
                    steps(connection)
                        .id(SignInHandoff.waitsForSignIn(connection.state))
                        .transition(.opacity)
                }
                .modifier(ShakeEffect(travel: shakes))
                if let refusedIn {
                    Text(SignInHandoff.refusal(refusedIn))
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                        .transition(.connectionReveal(reduceMotion: reduceMotion))
                }
            }
            .animation(Theme.Motion.status(reduceMotion: reduceMotion), value: refusedIn != nil)
            .animation(Theme.Motion.crossfade, value: SignInHandoff.waitsForSignIn(connection.state))
        }
        .onChange(of: connection.state) { old, state in
            if !connecting, let refusedIn, refusedIn != state { self.refusedIn = nil }
            if !connecting, SignInHandoff.connectsByItself(copied: copied, from: old, to: state) { finish() }
        }
    }

    /// The command and its button while there is a sign-in to do; one line and Connect otherwise.
    @ViewBuilder
    private func steps(_ connection: SummaryConnection) -> some View {
        if SignInHandoff.waitsForSignIn(connection.state), let command = connection.loginCommand {
            SignInCommand(model: model, command: command, layout: .panel, copied: copiedHere) {
                connectButton(connection).buttonStyle(.settings)
            }
        } else {
            HStack(spacing: 8) {
                how(connection)
                Spacer(minLength: 0)
                if connection.state != .notInstalled {
                    connectButton(connection)
                        .buttonStyle(.settingsPrimary)
                        .opacity(finishing ? 0 : 1)
                        .accessibilityHidden(finishing)
                }
            }
        }
    }

    /// Every copy, not only the first, takes the "Not signed in yet" line away.
    private var copiedHere: Binding<Bool> {
        Binding(get: { copied }, set: { copied = $0; refusedIn = nil })
    }

    private func connectButton(_ connection: SummaryConnection) -> some View {
        Button(action: connect) {
            BusyButtonLabel(title: String(localized: "Connect", comment: "Button"), busy: connecting)
        }
        .disabled(connecting || finishing || connection.state == .checking)
    }

    private var title: String {
        provider == .claude
            ? String(localized: "Your Claude plan", comment: "Connect panel option")
            : String(localized: "Your ChatGPT plan", comment: "Connect panel option")
    }

    private var blurb: String {
        provider == .claude
            ? String(localized: "Through Claude Code on this Mac. No extra cost.", comment: "Connect panel option")
            : String(localized: "Through Codex on this Mac. No extra cost.", comment: "Connect panel option")
    }

    /// What it takes: the command to sign in, the install link, or nothing more than Connect.
    @ViewBuilder
    private func how(_ connection: SummaryConnection) -> some View {
        switch connection.state {
        case .ready:
            Text(connection.shortStateLine(timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent))
                .font(ReaderTheme.Size.rowDetail)
                .foregroundStyle(ReaderTheme.ok)
        case .notInstalled:
            Text(connection.shortStateLine())
                .font(ReaderTheme.Size.rowDetail)
                .foregroundStyle(ReaderTheme.muted)
            if let install = SetupLinks.install(provider) {
                Link(
                    provider == .claude ? SetupCopy.installClaudeLabel : SetupCopy.installCodexLabel,
                    destination: install
                )
                .font(ReaderTheme.Size.control)
                .foregroundStyle(ReaderTheme.accentInk)
            }
        case .checking, .needsKey:
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.7)
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
        case .signedOut, .notSubscription, .connected:
            EmptyView()
        }
    }

    /// Back from Terminal, signed in, with this card's command copied: the green line is read for
    /// a moment and the plan connects, unless the panel was closed meanwhile.
    private func finish() {
        finishing = true
        model.settingsAnnounce(connection.shortStateLine())
        Task {
            try? await Task.sleep(for: .seconds(SignInHandoff.hold))
            guard isOpen(), !connecting else { return finishing = false }
            connect()
        }
    }

    private func connect() {
        connecting = true
        refusedIn = nil
        Task {
            let connected = await model.connectSummaryProvider(provider, atEnd: true)
            connecting = false
            finishing = false
            if connected {
                close()
            } else {
                refuse()
            }
        }
    }

    /// Connect was heard and did not go through: the controls shake once and a line says so.
    /// Under Reduce Motion the line is the whole answer.
    private func refuse() {
        let state = connection.state
        refusedIn = state
        model.settingsAnnounce(SignInHandoff.refusal(state))
        guard !reduceMotion else { return }
        withAnimation(.linear(duration: ShakeEffect.duration)) { shakes += 1 }
    }
}

/// Gemini: a key pasted in and checked with Google, or, with a key saved but not in use, Connect.
private struct GeminiOption: View {
    @ObservedObject var model: AppModel
    let close: () -> Void
    @State private var connecting = false

    var body: some View {
        let connection = SummaryConnection.make(.gemini, config: model.config, status: nil)
        let row = model.accountRows.first { $0.provider == .gemini }
        OptionCard(
            title: String(localized: "A Gemini API key", comment: "Connect panel option"),
            blurb: String(
                localized: "From aistudio.google.com, on a paid project. You pay Google per screenshot, about $3 a month.",
                comment: "Connect panel option")
        ) {
            if let lock = model.settingLock(KeyProvider.gemini.envKey) {
                Text(lock)
                    .font(ReaderTheme.Size.rowDetail)
                    .foregroundStyle(ReaderTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if case .ready = connection.state {
                HStack(spacing: 8) {
                    Text(connection.shortStateLine())
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.muted)
                    Spacer(minLength: 0)
                    Button(action: connectSavedKey) {
                        BusyButtonLabel(title: String(localized: "Connect", comment: "Button"), busy: connecting)
                    }
                    .buttonStyle(.settingsPrimary)
                    .disabled(connecting)
                }
            } else if let row, row.isEditable {
                GeminiKeyEntry(model: model, row: row, joiningAtEnd: true, escape: close) { accepted in
                    if accepted { model.settingsVerifiedKey = .gemini }
                    model.settingsToast(L10n.format("%@ connected", SummaryConnection.name(.gemini)))
                    close()
                }
            }
        }
    }

    /// A key that is saved and not in the order: one press puts it at the end.
    private func connectSavedKey() {
        connecting = true
        Task {
            let connected = await model.connectSummaryProvider(.gemini, atEnd: true)
            connecting = false
            if connected { close() }
        }
    }
}
