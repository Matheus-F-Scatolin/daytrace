import AppKit
import SwiftUI
import WorklensCore

// MARK: - Page 1: welcome

/// The page that exists so nobody finds out what this app does by reading the database (#131),
/// in the three lines #232 cut it to, and since G1 the first page of all.
///
/// The sample week drawing itself (what you get, before macOS is asked for anything), a small
/// Light, Dark, System control that applies at once, and one sentence each about what is
/// recorded, where it stays and what you get. The whole of it — the four lists whose every
/// sentence also appears in `PRIVACY.md`, checked by `SetupCopyTests` — is one disclosure away
/// for whoever wants it before anything is captured.
struct SetupWelcomePage: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingDetail = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                HStack(alignment: .top, spacing: Theme.Space.section) {
                    SampleWeekMiniature(drawsItself: true)
                        .frame(height: 112)
                        .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(localized: "Appearance", comment: "Label"))
                            .font(ReaderTheme.Size.small)
                            .foregroundStyle(.secondary)
                        // G1: light, dark or the Mac's own, applied as it is picked. A new
                        // install is already showing Light, so the control starts there.
                        SettingsSegmented(
                            label: String(localized: "Appearance", comment: "Label"),
                            options: AppearanceChoice.cards.map { ($0, $0.name) },
                            selection: model.appearance
                        ) { model.chooseSetupAppearance($0) }
                    }
                    .fixedSize()
                }

                VStack(alignment: .leading, spacing: Theme.Space.row) {
                    ForEach(SetupCopy.Welcome.lines, id: \.self) { line in
                        Text(line)
                            .font(Theme.Text.rowBody)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()

                DisclosureGroup(SetupCopy.Welcome.fullDetail, isExpanded: $showingDetail) {
                    VStack(alignment: .leading, spacing: Theme.Space.section) {
                        SetupList(
                            title: SetupCopy.Privacy.recordsHeading,
                            items: SetupCopy.Privacy.records
                        )
                        SetupList(
                            title: SetupCopy.Privacy.neverRecordsHeading,
                            items: SetupCopy.Privacy.neverRecords
                        )
                        SetupList(
                            title: SetupCopy.Privacy.leavesHeading,
                            items: SetupCopy.Privacy.leaves
                        )
                        SetupList(
                            title: SetupCopy.Privacy.controlsHeading,
                            items: SetupCopy.Privacy.controls
                        )
                        Text(SetupCopy.Privacy.footer)
                            .font(Theme.Text.metadata)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(SetupCopy.Welcome.privacyLink) { model.openPrivacyDoc() }
                            .buttonStyle(.link)
                    }
                    .padding(.top, Theme.Space.section)
                }
                .font(Theme.Text.rowBody)
                .animation(
                    Theme.Motion.animation(.layout, reduceMotion: reduceMotion),
                    value: showingDetail
                )
            }
            .padding(Theme.Space.pane)
        }
    }
}

/// The sample week, small and drawn (#357): seven columns, Monday first, each stretch in the
/// colour the Weeks page gives its app and each meeting an outlined chip on top. Plain shapes
/// from `SampleWeek.miniature`, so nothing is shipped as an image and it is the same every time.
///
/// `drawsItself` (G1, the welcome page): the blocks grow down into place a column at a time the
/// first time it appears, on the `entrance` spring. Under Reduce Motion they fade in together.
struct SampleWeekMiniature: View {
    var drawsItself = false
    private let week = SampleWeek.miniature
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    /// Whether the blocks are at rest in place.
    private var settled: Bool { drawn || !drawsItself }

    /// When the block at `index` in day `day` starts to grow: a column at a time, Monday first,
    /// each block a beat after the one above it.
    private func delay(day: Int, index: Int) -> Double {
        reduceMotion ? 0 : Double(day) * 0.09 + Double(index) * 0.025
    }

    /// `M T W T F S S` in this Mac's language, Monday first.
    private var letters: [String] {
        let symbols = Calendar.current.veryShortStandaloneWeekdaySymbols
        guard symbols.count == 7 else { return Array(repeating: "", count: 7) }
        return Array(symbols[1...]) + [symbols[0]]
    }

    var body: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 6
            let labelHeight: CGFloat = 16
            let columns = CGFloat(max(1, week.days.count))
            let width = (proxy.size.width - spacing * (columns - 1)) / columns
            let plot = proxy.size.height - labelHeight
            let span = max(1, week.windowEnd - week.windowStart)
            let y: (Double) -> CGFloat = { CGFloat(($0 - week.windowStart) / span) * plot }
            HStack(alignment: .top, spacing: spacing) {
                ForEach(Array(week.days.enumerated()), id: \.offset) { index, blocks in
                    VStack(spacing: 0) {
                        Text(letters[index])
                            .font(ReaderTheme.Size.chip.weight(.semibold))
                            .foregroundStyle(ReaderTheme.muted)
                            .frame(height: labelHeight, alignment: .top)
                        ZStack(alignment: .topLeading) {
                            RoundedRectangle(cornerRadius: ReaderTheme.Radius.block)
                                .fill(ReaderTheme.canvas)
                            ForEach(Array(blocks.enumerated()), id: \.offset) { blockIndex, block in
                                shape(block)
                                    .frame(
                                        width: width - 6,
                                        height: max(2, y(block.end) - y(block.start) - 1.5)
                                    )
                                    .scaleEffect(
                                        x: 1, y: settled || reduceMotion ? 1 : 0.001, anchor: .top
                                    )
                                    .opacity(settled ? 1 : 0)
                                    .animation(
                                        Theme.Motion.animation(.entrance, reduceMotion: reduceMotion)
                                            .delay(delay(day: index, index: blockIndex)),
                                        value: drawn
                                    )
                                    .offset(x: 3, y: y(block.start))
                                    .zIndex(block.isMeeting ? 1 : 0)
                            }
                        }
                        .frame(width: width, height: plot, alignment: .topLeading)
                    }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(SetupCopy.tourPreviewLabel)
        // After the first frame, so the blocks have somewhere to grow from.
        .task { if drawsItself { drawn = true } }
    }

    @ViewBuilder
    private func shape(_ block: SampleWeek.Miniature.Block) -> some View {
        let corner = RoundedRectangle(cornerRadius: ReaderTheme.Radius.miniatureBlock, style: .continuous)
        if block.isMeeting {
            corner.fill(ReaderTheme.surface).overlay(corner.strokeBorder(ReaderTheme.faint))
        } else {
            corner.fill(block.colorHex.map { Color(hex: $0) } ?? ReaderTheme.others)
        }
    }
}

// MARK: - Page 2: Screen Recording

/// The one grant capture cannot work without, with the catch that costs people their first ten
/// minutes: the answer reaches the next process, not this one (#117).
struct SetupScreenRecordingPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                VStack(alignment: .leading, spacing: Theme.Space.row) {
                    switch model.screenRecording {
                    case .granted:
                        StatusBadge(level: .good, text: "Granted", subject: "Screen Recording")
                    case .denied:
                        StatusBadge(level: .bad, text: "Not granted", subject: "Screen Recording")
                    case .unknown:
                        StatusBadge(level: .unknown, text: "Unknown", subject: "Screen Recording")
                    }
                    if model.screenRecording == .granted {
                        SettingsNote(text: SetupCopy.screenRecordingGranted, level: .ok)
                    } else {
                        SettingsNote(text: SetupCopy.screenRecordingRelaunch, level: .attention)
                    }
                    HStack {
                        if model.screenRecording != .granted {
                            Button(ScreenRecordingCopy.askLabel) { model.requestScreenRecording() }
                        }
                        Button(String(localized: "Open System Settings", comment: "Button")) {
                            ScreenCaptureService.openScreenRecordingSettings()
                        }
                        if model.canRelaunch {
                            Button(ScreenRecordingCopy.relaunchLabel) { model.relaunch() }
                        }
                        Button(String(localized: "Re-check", comment: "Button")) {
                            model.recheckPermissions()
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, Theme.Space.row)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()

                Text(SetupCopy.screenRecordingWhy)
                    .font(Theme.Text.rowBody)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.Space.pane)
        }
    }
}

// MARK: - Page 3: how Daytrace summarizes

/// Three ways to summarize, any one of them enough: a Claude plan through Claude Code, a ChatGPT
/// plan through Codex, or a Gemini key.
///
/// A subscription card walks through its four states (not installed, installed but not signed
/// in, signed in, connected) by asking the command, never by signing it in: the sign-in command
/// is shown with Copy and Open Terminal, and the person runs it. The cards ask again whenever
/// this window comes back to the front, which is when someone returns from Terminal. The Gemini
/// card is `AccountRowView` in its `.setupPage` layout, the same paste, Save and Verify as
/// Settings → Connections.
///
/// G6: the page's heading line says what to do, so the paragraph that said it again is gone,
/// and the cost lines, the sign-in note and the training terms that sat on and under every card
/// are said once, in one disclosure. The training terms are `PRIVACY.md`'s words, verbatim.
struct SetupKeysPage: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copied: SubscriptionTool?
    @State private var connecting: SummaryProvider?
    @State private var showingDetail = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                ForEach(model.summaryConnections) { connection in
                    if connection.provider.tool == nil {
                        gemini(connection)
                    } else {
                        subscription(connection)
                    }
                }
                DisclosureGroup(SetupCopy.keysDetail, isExpanded: $showingDetail) {
                    VStack(alignment: .leading, spacing: Theme.Space.row) {
                        ForEach(
                            [SetupCopy.subscriptionCost, SetupCopy.geminiCost, SetupCopy.signInIsYours,
                             SetupCopy.Privacy.subscriptionTerms],
                            id: \.self
                        ) { line in
                            Text(line)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: Theme.Space.section) {
                            Link(SetupCopy.Privacy.claudeTrainingLink, destination: SetupLinks.claudePrivacy)
                            Link(SetupCopy.Privacy.chatGPTTrainingLink, destination: SetupLinks.chatGPTPrivacy)
                            Spacer(minLength: 0)
                        }
                    }
                    .font(Theme.Text.metadata)
                    .foregroundStyle(.secondary)
                    .padding(.top, Theme.Space.row)
                }
                .font(Theme.Text.rowBody)
                .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: showingDetail)
            }
            .padding(Theme.Space.pane)
        }
        .task { model.refreshSubscriptionStatuses() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshSubscriptionStatuses()
        }
    }

    private func subscription(_ connection: SummaryConnection) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.row) {
            SetupCardHeading(title: connection.title, tag: nil)
            Text(connection.subtitle)
                .font(Theme.Text.rowBody)
                .fixedSize(horizontal: false, vertical: true)
            SettingsNote(text: connection.stateLine, level: connection.level)
            if let expiry = connection.expiryLine(timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent) {
                Text(expiry)
                    .font(Theme.Text.metadata)
                    .foregroundStyle(.secondary)
            }
            if connection.needsSignIn, let tool = connection.provider.tool {
                HStack(spacing: Theme.Space.row) {
                    Text(tool.loginCommand)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: Theme.Layout.cornerRadius).fill(.quaternary))
                    Button(copied == tool ? SetupCopy.copiedLabel : SetupCopy.copyLabel) {
                        model.copySignInCommand(tool.loginCommand)
                        copied = tool
                    }
                    Button(SetupCopy.openTerminalLabel) { model.openTerminal() }
                    Spacer(minLength: 0)
                }
            }
            HStack(spacing: Theme.Space.row) {
                switch connection.state {
                case .notInstalled:
                    if let install = SetupLinks.install(connection.provider) {
                        Link(
                            connection.provider == .claude ? SetupCopy.installClaudeLabel : SetupCopy.installCodexLabel,
                            destination: install
                        )
                    }
                    Button(SetupCopy.checkAgainLabel) { model.refreshSubscriptionStatuses() }
                case .ready:
                    Button(SetupCopy.connectLabel) { connect(connection.provider) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(connecting != nil)
                case .connected:
                    Button(SetupCopy.disconnectLabel) { model.disconnectSummaryProvider(connection.provider) }
                case .signedOut, .notSubscription:
                    Button(SetupCopy.checkAgainLabel) { model.refreshSubscriptionStatuses() }
                    if connection.listed {
                        Button(SetupCopy.disconnectLabel) { model.disconnectSummaryProvider(connection.provider) }
                    }
                case .checking, .needsKey:
                    ProgressView().controlSize(.small)
                }
                if connecting == connection.provider { ProgressView().controlSize(.small) }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func gemini(_ connection: SummaryConnection) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.row) {
            SetupCardHeading(title: connection.title, tag: nil)
            Text(connection.subtitle)
                .font(Theme.Text.rowBody)
                .fixedSize(horizontal: false, vertical: true)
            if let row = model.accountRows.first(where: { $0.provider == .gemini }) {
                AccountRowView(model: model, row: row, layout: .setupPage)
            }
            if case .ready = connection.state {
                HStack {
                    SettingsNote(text: connection.stateLine)
                    Button(SetupCopy.connectLabel) { connect(.gemini) }
                }
            }
            SettingsNote(text: SetupCopy.Privacy.billingCaveat, level: .attention)
            Link(SetupCopy.geminiLinkLabel, destination: SetupLinks.geminiKey)
                .font(Theme.Text.metadata)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// Asks the command once more and connects it only if it is signed in with a plan.
    private func connect(_ provider: SummaryProvider) {
        connecting = provider
        Task {
            // A refusal needs no line of its own: the check behind it has already redrawn the
            // card with what the command said.
            await model.connectSummaryProvider(provider)
            connecting = nil
        }
    }
}

// MARK: - Page 4: ready

/// Where your days show up (#232), and what is still off (G6).
///
/// The heading line counts what was skipped (`SetupProgress.readyLine`), and the checklist
/// shows which: Screen Recording, a way to summarize, and Claude Desktop as the optional third,
/// one click through the same `MCPClientConfig` path Settings → Connections uses. A skipped step
/// is a dash, not a warning: the menu keeps offering it. Under it, one line about where the
/// reader lives once this window is gone.
struct SetupReadyPage: View {
    @ObservedObject var model: AppModel
    @StateObject private var claude: ClaudeDesktopModel
    @State private var confirming = false

    init(model: AppModel) {
        self.model = model
        _claude = StateObject(wrappedValue: ClaudeDesktopModel(app: model))
    }

    private var rows: [SetupChecklistRow] {
        model.setupProgress.readyChecklist(order: SummaryProviders.effective(model.config))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider() }
                        SetupChecklistRowView(row: row) {
                            if row.item == .claudeDesktop { claudeAction }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
                if let note = claude.note { SettingsNote(text: note) }
                if let problem = claude.problem { SettingsNote(text: problem, level: .problem) }
                Text(SetupCopy.readerFromRing)
                    .font(Theme.Text.metadata)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.Space.pane)
        }
        .task { claude.refresh() }
        .confirmationDialog(
            String(localized: "Add Daytrace to Claude Desktop's configuration?", comment: "Alert"),
            isPresented: $confirming
        ) {
            Button(String(localized: "Connect", comment: "Button")) {
                Task { await claude.install() }
            }
            Button(String(localized: "Cancel", comment: "Button"), role: .cancel) {}
        }
    }

    /// Connect… on a file with no entry of ours; Reconnect where the entry points elsewhere.
    private var connectTitle: String {
        if case .notInstalled = claude.health {
            return String(localized: "Connect…", comment: "Button")
        }
        return claude.actionTitle
    }

    /// Connect… while Claude Desktop has no Daytrace entry, its status once it has one, and a
    /// link to get it when it is not on this Mac.
    @ViewBuilder
    private var claudeAction: some View {
        HStack(spacing: Theme.Space.row) {
            if claude.busy { ProgressView().controlSize(.small) }
            if !claude.claudeInstalled {
                Link(
                    String(localized: "Get Claude Desktop", comment: "Link"),
                    destination: ClaudeDesktopModel.downloadURL
                )
            } else if case .pointsHere = claude.health {
                StatusBadge(level: claude.level, text: claude.statusText, subject: "Claude Desktop")
            } else {
                Button(connectTitle) { confirming = true }
                    .buttonStyle(.settings)
                    .disabled(claude.busy)
            }
        }
    }
}

/// One checklist row: a check, a dash or a plus, the title, its one line, and the row's own
/// control at the end. The mark settles in on the `lift` spring when the row's state changes,
/// which is a fade under Reduce Motion.
struct SetupChecklistRowView<Accessory: View>: View {
    let row: SetupChecklistRow
    @ViewBuilder var accessory: () -> Accessory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var symbol: String {
        switch row.kind {
        case .on: "checkmark.circle.fill"
        case .off: "minus.circle"
        case .optional: "plus.circle"
        }
    }

    private var tint: AnyShapeStyle {
        switch row.kind {
        case .on: AnyShapeStyle(ReaderTheme.accent)
        case .off, .optional: AnyShapeStyle(.secondary)
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.row) {
            Image(systemName: symbol)
                .imageScale(.large)
                .foregroundStyle(tint)
                .id(row.kind)
                .transition(Theme.Motion.transition(
                    .scale(scale: MotionToken.statusGlyphFrom).combined(with: .opacity),
                    reduceMotion: reduceMotion))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(Theme.Text.statusTitle)
                Text(row.detail)
                    .font(Theme.Text.metadata)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Theme.Space.row)
            accessory()
        }
        .padding(.vertical, Theme.Space.row)
        .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: row.kind)
    }
}

// MARK: - Shared pieces

/// A card's heading, and the one word that says whether it is required.
struct SetupCardHeading: View {
    let title: String
    let tag: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.row) {
            Text(title)
                .font(Theme.Text.statusTitle)
                .accessibilityAddTraits(.isHeader)
            if let tag {
                Text(tag)
                    .font(Theme.Text.sectionHeader)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

/// The page the key comes from. Opened in the user's own browser: Daytrace sends it nothing,
/// and the host has a row in `PRIVACY.md`'s "What leaves your machine" table.
enum SetupLinks {
    static let geminiKey = URL(string: "https://aistudio.google.com/app/apikey")!
    /// Where each command is installed from.
    static let claudeInstall = URL(string: "https://code.claude.com/docs/en/setup")!
    static let codexInstall = URL(string: "https://openai.com/codex/")!
    /// Where each company keeps the setting that says whether it may train on what you send.
    static let claudePrivacy = URL(string: "https://claude.ai/settings/data-privacy-controls")!
    static let chatGPTPrivacy = URL(string: "https://chatgpt.com/#settings/DataControls")!

    static func install(_ provider: SummaryProvider) -> URL? {
        switch provider {
        case .claude: claudeInstall
        case .codex: codexInstall
        case .gemini: nil
        }
    }
}
