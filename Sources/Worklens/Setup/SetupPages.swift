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
                            .foregroundStyle(ReaderTheme.muted)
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
                    ForEach(
                        SetupCopy.Welcome.lines(
                            deletesAfterSummary: model.config.deleteScreenshotsAfterDescribe,
                            retentionDays: model.config.retentionDays),
                        id: \.self
                    ) { line in
                        Text(line)
                            .font(Theme.Text.rowBody)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .setupCard()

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
                            .foregroundStyle(ReaderTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(SetupCopy.Welcome.privacyLink) { model.openPrivacyDoc() }
                            .buttonStyle(.settingsLink)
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

/// The one grant capture cannot work without, as one button that walks you through it (G2).
///
/// The catch that cost people their first ten minutes is macOS's: the answer reaches the next
/// process, not this one (#117). So the button does not wait for a grant it may never see. It
/// asks macOS, waits while you are in System Settings, and when you come back counts three
/// seconds down to the relaunch that picks the grant up, which you can press to go at once or
/// put off with Not now. `ScreenRecordingFlow` is that state machine, tested in
/// `WorklensCore`; this view only draws it and reports what happened. A grant this process
/// does see (some macOS versions update preflight, and the relaunched copy always does) jumps
/// straight to the banner, whose check draws itself.
///
/// Open System Settings and Check again sit behind **Trouble?**; Skip for now stays in the
/// footer. Under Reduce Motion every change is an instant swap.
struct SetupScreenRecordingPage: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flow: ScreenRecordingFlow
    @State private var showingTrouble = false
    /// The page fading out before the relaunch takes the window away.
    @State private var leaving = false

    init(model: AppModel) {
        self.model = model
        _flow = State(initialValue: ScreenRecordingFlow(
            granted: model.screenRecording == .granted, canRelaunch: model.canRelaunch))
    }

    private var granted: Bool { flow.phase == .granted }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                VStack(alignment: .leading, spacing: Theme.Space.section) {
                    heading
                    ZStack(alignment: .topLeading) {
                        if granted {
                            SetupGrantedBanner(
                                title: ScreenRecordingFlow.grantedTitle, detail: flow.hint)
                                .transition(Theme.Motion.transition(
                                    .scale(scale: MotionToken.statusGlyphFrom, anchor: .leading)
                                        .combined(with: .opacity),
                                    reduceMotion: reduceMotion))
                        } else {
                            action
                                .transition(Theme.Motion.transition(
                                    .opacity.combined(with: .offset(y: 4)),
                                    reduceMotion: reduceMotion))
                        }
                    }
                    .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: granted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .setupCard()

                if !granted {
                    DisclosureGroup(ScreenRecordingFlow.trouble, isExpanded: $showingTrouble) {
                        HStack(spacing: Theme.Space.row) {
                            openSystemSettings
                            Text(verbatim: "\u{00B7}").foregroundStyle(ReaderTheme.muted)
                            Button(SetupCopy.checkAgainLabel) { model.recheckPermissions() }
                            Spacer(minLength: 0)
                        }
                        .buttonStyle(.settingsLink)
                        .font(Theme.Text.metadata)
                        .padding(.top, Theme.Space.row)
                    }
                    .font(Theme.Text.rowBody)
                    .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: showingTrouble)
                }
            }
            .padding(Theme.Space.pane)
        }
        .opacity(leaving ? 0 : 1)
        .scaleEffect(leaving && !reduceMotion ? 0.97 : 1)
        // Coming back from System Settings is what moves the flow on, since the grant itself
        // mostly cannot reach this process before a relaunch.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.recheckPermissions()
            move { flow.cameBack(granted: model.screenRecording == .granted) }
        }
        .onChange(of: model.screenRecording) { _, state in
            move { flow.permissionChanged(granted: state == .granted) }
        }
        // One second per step of the countdown; while waiting, a cheap re-check each second
        // for the macOS versions whose preflight does see a new grant.
        .task(id: flow.phase) {
            switch flow.phase {
            case .countdown:
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                if flow.tick() { relaunchNow() }
            case .waiting:
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    model.recheckPermissions()
                }
            case .idle, .paused, .granted:
                break
            }
        }
    }

    /// The camera, what Screen Recording is for, and the status word.
    private var heading: some View {
        HStack(alignment: .center, spacing: Theme.Space.row) {
            Image(systemName: "camera")
                .imageScale(.large)
                .foregroundStyle(ReaderTheme.muted)
                .frame(width: 32, height: 32)
                .background(ReaderTheme.list, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Screen Recording", comment: "Label"))
                    .font(Theme.Text.statusTitle)
                Text(ScreenRecordingFlow.whatItSees)
                    .font(Theme.Text.metadata)
                    .foregroundStyle(ReaderTheme.muted)
            }
            Spacer(minLength: Theme.Space.row)
            SettingsPill(
                StatusWord.permission(granted: granted, required: true),
                subject: String(localized: "Screen Recording", comment: "Label"))
        }
    }

    /// The one button and the line under it.
    private var action: some View {
        VStack(alignment: .leading, spacing: Theme.Space.row) {
            if let title = flow.buttonTitle {
                Button(action: press) {
                    HStack(spacing: 6) {
                        if flow.phase == .waiting {
                            SetupBreathingDot()
                        }
                        Text(title)
                            .monospacedDigit()
                            .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                    }
                }
                .buttonStyle(.setupPrimary)
                .disabled(!flow.buttonEnabled)
                .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: title)
            }
            ControlsRow(alignment: .firstTextBaseline, minimumText: 360) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(flow.hint)
                        .font(Theme.Text.metadata)
                        .foregroundStyle(ReaderTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    // The way back to the list, where the hint has just asked you to go.
                    if flow.phase == .waiting {
                        openSystemSettings
                            .buttonStyle(.settingsLink)
                            .font(Theme.Text.metadata)
                            .fixedSize()
                    }
                }
            } controls: {
                if flow.offersNotYet {
                    Button(String(localized: "I haven't turned it on yet", comment: "Button")) {
                        move { flow.notYet() }
                    }
                        .buttonStyle(.settingsLink)
                        .font(Theme.Text.metadata)
                }
            }
        }
    }

    private var openSystemSettings: some View {
        Button(String(localized: "Open System Settings", comment: "Button")) {
            ScreenCaptureService.openScreenRecordingSettings()
            move { flow.openedSettings() }
        }
    }

    private func press() {
        if flow.buttonRelaunches {
            relaunchNow()
        } else if flow.phase == .idle {
            move { flow.allow() }
            model.requestScreenRecording()
        }
    }

    /// Fades the page out, then relaunches. The window comes back on this page (#246).
    ///
    /// A relaunch that did not happen (the helper could not start, and `relaunch()` has put its
    /// error in the menu) leaves this process running: the page comes back, paused on
    /// **Relaunch to finish**, rather than staying invisible on "Relaunching in 1…".
    private func relaunchNow() {
        guard model.canRelaunch, !leaving else { return }
        withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) { leaving = true }
        Task {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 280))
            // "I haven't turned it on yet", pressed while the page was fading, still holds.
            guard flow.buttonRelaunches else {
                withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) { leaving = false }
                return
            }
            model.relaunch()
            try? await Task.sleep(for: .seconds(2))
            move { flow.relaunchDidNotHappen() }
            withAnimation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion)) { leaving = false }
        }
    }

    /// A flow change, animated on the foundation spring, or at once under Reduce Motion.
    private func move(_ change: () -> Void) {
        withAnimation(Theme.Motion.animation(.select, reduceMotion: reduceMotion)) { change() }
    }
}

/// The waiting button's dot, breathing while you are in System Settings on the same slow
/// breath as the tour's click ring (`TourClickRing.pulse`). Still under Reduce Motion.
struct SetupBreathingDot: View {
    /// White on the waiting button; the accent where it sits on the page itself.
    var color: Color = .white
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                Circle().fill(color)
            } else {
                AmbientDot(color: color, size: 6, motion: .breath(low: 0.35, half: 1.1))
            }
        }
        .frame(width: 6, height: 6)
        .accessibilityHidden(true)
    }
}

/// The banner that replaces the button once the grant is seen, with a check that draws itself.
struct SetupGrantedBanner: View {
    let title: String
    let detail: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.row) {
            ZStack {
                Circle().fill(ReaderTheme.accent)
                SetupCheckShape()
                    .trim(from: 0, to: drawn || reduceMotion ? 1 : 0)
                    .stroke(.white, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    .padding(7)
            }
            .frame(width: 26, height: 26)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Text.statusTitle)
                Text(detail)
                    .font(Theme.Text.metadata)
                    .foregroundStyle(ReaderTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.row)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ReaderTheme.accentSoft, in: RoundedRectangle(cornerRadius: Theme.Layout.cornerRadius))
        .task {
            guard !reduceMotion else { return }
            try? await Task.sleep(for: .milliseconds(120))
            withAnimation(Theme.Motion.animation(.entrance, reduceMotion: reduceMotion)) { drawn = true }
        }
    }
}

/// A check mark, drawn left to right so `trim` reveals it the way a pen would.
struct SetupCheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.maxY - rect.height * 0.1))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.1))
        return path
    }
}

// MARK: - Page 3: how Daytrace summarizes

/// Which tile the keys page has open, shared by the page and the window's footer (G3), whose
/// primary button names the open tile.
///
/// Until you pick a tile yourself, the choice follows what this Mac has signed in: the status
/// checks land after the page appears, and the ring moves to the plan they find. Once you have
/// picked one, a later check never moves it.
@MainActor
final class SetupKeysChoice: ObservableObject {
    @Published private(set) var selected: SummaryProvider?
    /// The footer's press is connecting the open tile.
    @Published var connecting = false
    /// Google turned down the Gemini key just pasted: the tile says so and the footer will not
    /// use it, though the key stays saved until another is pasted.
    @Published var geminiRefused = false
    private var picked = false

    func follow(_ connections: [SummaryConnection]) {
        guard !picked else { return }
        let preselect = SetupSummaryChoice.preselect(connections)
        guard preselect != selected else { return }
        Theme.Motion.run(.select) { selected = preselect }
    }

    /// A tile's header was clicked: open it, or close it when it is the one open.
    func pick(_ provider: SummaryProvider) {
        picked = true
        Theme.Motion.run(.select) { selected = selected == provider ? nil : provider }
    }
}

/// Three ways to summarize, any one of them enough: a Claude plan through Claude Code, a ChatGPT
/// plan through Codex, or a Gemini key (G3).
///
/// Three compact tiles, each with its mark, one line of price and one status pill. The one already
/// signed in is ringed and open, and the footer's primary button says **Use my Claude plan**.
/// Picking another tile springs it open: the sign-in command for a plan not signed in, the key
/// field already open for Gemini. Cost, sign-in and the training terms sit behind each
/// tile's info button, in `PRIVACY.md`'s words verbatim.
///
/// Daytrace never signs a command in: a tile asks `claude auth status` or `codex login status`,
/// and the page asks again whenever this window comes back to the front, which is when someone
/// returns from Terminal. A plan whose command was copied here then connects by itself (UX 40). The Gemini tile is `AccountRowView` in its `.setupPage` layout, the
/// same paste, save and verify as before.
struct SetupKeysPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var choice: SetupKeysChoice
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.row + 2) {
                ForEach(model.summaryConnections) { connection in
                    SetupSummaryTile(
                        model: model, connection: connection,
                        open: choice.selected == connection.provider,
                        refused: connection.provider.tool == nil && choice.geminiRefused,
                        verdict: { choice.geminiRefused = Self.isRefusal($0) },
                        signedIn: { finish(connection.provider) }
                    ) { choice.pick(connection.provider) }
                }
            }
            .padding(Theme.Space.pane)
            .animation(Theme.Motion.animation(.select, reduceMotion: reduceMotion), value: choice.selected)
        }
        .task {
            choice.follow(model.summaryConnections)
            model.refreshSubscriptionStatuses()
        }
        .onChange(of: model.summaryConnections) { _, connections in choice.follow(connections) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshSubscriptionStatuses()
        }
    }

    /// The plan whose command was copied here is signed in: its line is read for a moment, then it
    /// connects, unless you have left the page, closed the window or the footer's button got there
    /// first.
    private func finish(_ provider: SummaryProvider) {
        Task {
            try? await Task.sleep(for: .seconds(SignInHandoff.hold))
            guard model.setupWindowVisible, model.setupPage == .keys, !choice.connecting else { return }
            choice.connecting = true
            await model.connectSummaryProvider(provider)
            choice.connecting = false
        }
    }

    private static func isRefusal(_ verdict: KeyVerdict?) -> Bool {
        if case .rejected? = verdict { return true }
        return false
    }
}

/// One way to summarize as a tile: the header is a button that opens it, the pill says where it
/// stands, the ⓘ opens what it costs and whose terms apply. Open, it is ringed in the accent and
/// shows the one thing to do next, fading in just after the tile has grown.
struct SetupSummaryTile: View {
    @ObservedObject var model: AppModel
    let connection: SummaryConnection
    let open: Bool
    /// The Gemini key just pasted was turned down (G3): the pill says so.
    var refused = false
    /// The Gemini field's latest verdict, for the footer.
    var verdict: (KeyVerdict?) -> Void = { _ in }
    /// Back from Terminal signed in, with this tile's command copied (UX 40): connect it.
    var signedIn: () -> Void = {}
    let pick: () -> Void

    @State private var showingInfo = false
    /// The sign-in command has been copied from this tile, so it says it is waiting on Terminal,
    /// and coming back signed in connects it (UX 40).
    @State private var copied = false
    /// The pointer is over the tile: it lifts a point with a soft shadow, as the mock's tiles do.
    @State private var hovering = false
    /// A re-check of the sign-in has run past the quiet delay (D4).
    @State private var showsRecheck = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var provider: SummaryProvider { connection.provider }
    private var tileShape: RoundedRectangle { RoundedRectangle(cornerRadius: ReaderTheme.Radius.card) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Space.row) {
                Button(action: pick) {
                    HStack(spacing: 10) {
                        ConnectionGlyph(brand: brand)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(SummaryConnection.name(provider))
                                .font(Theme.Text.statusTitle)
                            Text(SetupSummaryChoice.line(connection))
                                .font(Theme.Text.metadata)
                                .foregroundStyle(ReaderTheme.muted)
                        }
                        Spacer(minLength: Theme.Space.row)
                        let pill = SetupSummaryChoice.pill(connection, refused: refused)
                        SettingsPill(text: pill.text, kind: pill.tone)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(open ? .isSelected : [])
                Button {
                    showingInfo.toggle()
                } label: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(ReaderTheme.muted)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(SetupSummaryChoice.aboutLabel(provider))
                .accessibilityLabel(SetupSummaryChoice.aboutLabel(provider))
                .popover(isPresented: $showingInfo, arrowEdge: .trailing) { info }
            }
            if open {
                detail
                    .padding(.top, Theme.Space.section - 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // The tile grows on the select spring and its content fades in after it, as
                    // the approved mock does; under Reduce Motion it is a plain fade.
                    .transition(.asymmetric(
                        insertion: .opacity.animation(
                            reduceMotion ? Theme.Motion.crossfade : .easeOut(duration: 0.2).delay(0.18)),
                        removal: .opacity.animation(Theme.Motion.crossfade)
                    ))
            }
        }
        .padding(12)
        // G5: the reader's surface and line, so the tiles sit on the ivory like its cards.
        .background(ReaderTheme.surface, in: tileShape)
        .overlay(tileShape.strokeBorder(open ? ReaderTheme.accent : ReaderTheme.line, lineWidth: open ? 2 : 1))
        .clipShape(tileShape)
        .shadow(color: .black.opacity(hovering ? 0.08 : 0), radius: 5, y: 3)
        // Under Reduce Motion the shadow still fades in; the tile does not move.
        .offset(y: hovering && !reduceMotion ? -1 : 0)
        .onHover { hovering = $0 }
        .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: hovering)
        .task(id: model.subscriptionStatusTask != nil) { await followRecheck(model.subscriptionStatusTask != nil) }
        .animation(Theme.Motion.crossfade, value: SignInHandoff.waitsForSignIn(connection.state))
        .onChange(of: connection.state) { old, state in
            if SignInHandoff.connectsByItself(copied: copied, from: old, to: state) { signedIn() }
        }
    }

    /// Coming back from Terminal re-asks the command (D4), as Settings → Connections does: one
    /// that ends within the quiet delay says nothing.
    private func followRecheck(_ running: Bool) async {
        guard running else {
            showsRecheck = false
            return
        }
        try? await Task.sleep(for: .seconds(MotionToken.quietDelay))
        guard !Task.isCancelled else { return }
        showsRecheck = true
    }

    private var brand: BrandMark {
        switch provider {
        case .claude: .claude
        case .codex: .openAI
        case .gemini: .gemini
        }
    }

    // MARK: Open

    @ViewBuilder
    private var detail: some View {
        VStack(alignment: .leading, spacing: Theme.Space.row) {
            if provider.tool == nil {
                gemini
            } else {
                subscription
            }
        }
        .font(Theme.Text.rowBody)
    }

    @ViewBuilder
    private var subscription: some View {
        switch connection.state {
        case .ready, .connected:
            Text(SetupCopy.subscriptionCost)
                .foregroundStyle(ReaderTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let expiry = connection.expiryLine(timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent) {
                Text(expiry).font(Theme.Text.metadata).foregroundStyle(ReaderTheme.muted)
            }
            if connection.isConnected {
                Button(SetupCopy.disconnectLabel) { model.disconnectSummaryProvider(provider) }
                    .buttonStyle(.settings)
            }
        case .signedOut, .notSubscription:
            // D4: back from Terminal, a re-check that runs past the quiet delay says it is
            // looking rather than going on telling you to sign in.
            Text(showsRecheck ? connection.recheckLine ?? connection.stateLine : connection.stateLine)
                .foregroundStyle(ReaderTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .animation(Theme.Motion.crossfade, value: showsRecheck)
            if let command = connection.loginCommand {
                SignInCommand(model: model, command: command, layout: .tile, copied: $copied) { EmptyView() }
            }
        case .notInstalled:
            Text(connection.stateLine)
                .foregroundStyle(ReaderTheme.muted)
            HStack(spacing: Theme.Space.row) {
                if let install = SetupLinks.install(provider) {
                    Link(
                        provider == .claude ? SetupCopy.installClaudeLabel : SetupCopy.installCodexLabel,
                        destination: install
                    )
                    .buttonStyle(.settingsLink)
                }
                Button(SetupCopy.checkAgainLabel) { model.refreshSubscriptionStatuses() }
                    .buttonStyle(.settings)
            }
        case .checking, .needsKey:
            HStack(spacing: Theme.Space.row) {
                ProgressView().controlSize(.small)
                Text(connection.stateLine).foregroundStyle(ReaderTheme.muted)
            }
        }
    }

    @ViewBuilder
    private var gemini: some View {
        if let row = model.accountRows.first(where: { $0.provider == .gemini }) {
            AccountRowView(model: model, row: row, layout: .setupPage, onVerdict: verdict)
        }
        if case .ready = connection.state, !refused {
            SetupNote(text: connection.stateLine)
        }
        // G5: the link style, not a bare `Link`, so it is the accent ink on the ivory rather than
        // the system's blue whatever `.tint` reaches it.
        Link(SetupCopy.geminiLinkLabel, destination: SetupLinks.geminiKey)
            .buttonStyle(.settingsLink)
    }

    // MARK: Info

    /// What it costs, who signs in, whose terms apply: the sentences the page used to say on and
    /// under every card, kept word for word.
    private var info: some View {
        VStack(alignment: .leading, spacing: Theme.Space.row) {
            switch provider {
            case .claude, .codex:
                Text(SetupCopy.subscriptionCost)
                Text(SetupCopy.signInIsYours)
                Text(SetupCopy.Privacy.subscriptionTerms)
                if provider == .claude {
                    Link(SetupCopy.Privacy.claudeTrainingLink, destination: SetupLinks.claudePrivacy)
                        .buttonStyle(.settingsLink)
                } else {
                    Link(SetupCopy.Privacy.chatGPTTrainingLink, destination: SetupLinks.chatGPTPrivacy)
                        .buttonStyle(.settingsLink)
                }
            case .gemini:
                Text(SetupCopy.geminiCost)
                Text(SetupCopy.Privacy.billingCaveat)
            }
        }
        .font(Theme.Text.metadata)
        .foregroundStyle(ReaderTheme.text)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 300, alignment: .leading)
        .padding(Theme.Space.section)
        // G5: the reader's surface rather than the system popover's grey, like the tile under it.
        .presentationBackground(ReaderTheme.surface)
    }
}

// MARK: - Page 4: your calendar

/// Optional: the same two steps the Settings sheet draws, on a page of their own. The Google Cloud
/// way in stays in the sheet, one link away, because few people need it.
struct SetupCalendarPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var integrations: IntegrationsModel
    @State private var sheet: SheetWay?

    /// The sheet, and which way in it opens on.
    private struct SheetWay: Identifiable {
        let choice: CalendarSetupPath.Choice?
        var id: Int { choice == .googleCloud ? 1 : 0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                VStack(alignment: .leading, spacing: 0) {
                    switch integrations.calendarPath(choice: nil) {
                    case .granted, .askMac:
                        MacCalendarStepsView(integrations: integrations) {
                            sheet = SheetWay(choice: .googleCloud)
                        }
                    case .googleCloud: cloud
                    }
                }
                .padding(.vertical, Theme.Space.row)
                .frame(maxWidth: .infinity, alignment: .leading)
                .setupCard()
            }
            .padding(Theme.Space.pane)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await integrations.refresh() }
        }
        .sheet(item: $sheet) { way in
            CalendarSetupSheet(model: model, integrations: integrations, choice: way.choice)
        }
    }

    /// Partway through Google Cloud, signed in through it, or on a Mac that lets no app read its
    /// calendars: one line, and the sheet that has the steps.
    private var cloud: some View {
        HStack(spacing: Theme.Space.row) {
            Text(integrations.calendarConnected
                ? String(localized: "Connected through Google Cloud", comment: "Status")
                : String(localized: "Google Calendar connects through Google Cloud here.", comment: "Label"))
                .font(Theme.Text.statusTitle)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.Space.row)
            Button(String(localized: "Open the steps…", comment: "Button")) { sheet = SheetWay(choice: nil) }
                .buttonStyle(.settings)
        }
    }
}

// MARK: - Page 5: ready

/// Where your days show up (#232), and what is still off (G6).
///
/// The heading line counts what was skipped (`SetupProgress.readyLine`), and the checklist
/// shows which: Screen Recording, a way to summarize, and two optional ones: your calendar, and
/// Claude Desktop, one click through the same `MCPClientConfig` path Settings → Connections uses. A skipped step
/// is a dash, not a warning: the menu keeps offering it. Under it, one line about where the
/// reader lives once this window is gone.
struct SetupReadyPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var claude: ClaudeDesktopModel
    let calendarConnected: Bool
    let calendarAccounts: [String]
    /// G4: how many rows have ticked in, one after another, when the page opens.
    @State private var revealed = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: AppModel, calendarConnected: Bool, calendarAccounts: [String]) {
        self.model = model
        self.calendarConnected = calendarConnected
        self.calendarAccounts = calendarAccounts
        claude = model.claudeDesktop
    }

    private var rows: [SetupChecklistRow] {
        model.setupProgress.readyChecklist(
            order: SummaryProviders.effective(model.config), calendarConnected: calendarConnected,
            calendarAccounts: calendarAccounts,
            claudeDesktopConnected: claudeConnected,
            claudeDesktopLine: claude.wish?.line(claude.client.title)
                ?? (claude.justConnected ? String(localized: "Connected just now", comment: "Setting detail") : nil))
    }

    /// Claude Desktop's configuration points at this app: its row is done, not optional.
    private var claudeConnected: Bool {
        if case .pointsHere = claude.health { return true }
        return false
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { SetupRule() }
                        SetupChecklistRowView(row: row, revealed: index < revealed) {
                            if row.item == .claudeDesktop { claudeAction }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .setupCard()
                if let note = claude.note { SetupNote(text: note) }
                if let problem = claude.problem { SetupNote(text: problem, level: .problem) }
                // H4: on by default, applied by the footer's buttons (SetupOpenAtLogin.swift).
                SetupOpenAtLoginCard(model: model)
                // G8: off by default; turning it on is the one way the welcome asks for notifications.
                SetupFirstSummaryNoticeCard(model: model)
                Text(SetupCopy.readerFromRing)
                    .font(Theme.Text.metadata)
                    .foregroundStyle(ReaderTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.Space.pane)
        }
        .task { claude.arrive() }
        .task { await tickIn() }
    }

    /// G4: the checklist's glyphs tick in one after another, so the last page reads as a list of
    /// what is done. Under Reduce Motion they are simply there.
    private func tickIn() async {
        guard !reduceMotion else { return revealed = rows.count }
        try? await Task.sleep(for: .milliseconds(180))
        for index in rows.indices {
            revealed = index + 1
            try? await Task.sleep(for: .milliseconds(140))
        }
    }

    /// Connect while Claude Desktop has no Daytrace entry, its status once it has one, and a link
    /// to get it when it is not on this Mac. One press, no dialog: the row says what it adds.
    /// Pressed while Claude Desktop is open it waits for the quit, with Cancel (UX 41).
    @ViewBuilder
    private var claudeAction: some View {
        HStack(spacing: Theme.Space.row) {
            if claude.busy { ProgressView().controlSize(.small) }
            if !claude.claudeInstalled {
                Link(
                    String(localized: "Get Claude Desktop", comment: "Link"),
                    destination: ClaudeDesktopModel.downloadURL
                )
                .buttonStyle(.settingsLink)
            } else if claude.wish != nil {
                Button(String(localized: "Cancel", comment: "Button")) { claude.cancelWish() }
                    .buttonStyle(.settings)
            } else if case .pointsHere = claude.health {
                StatusBadge(level: claude.level, text: claude.statusText, subject: "Claude Desktop")
            } else {
                Button(claude.actionTitle) { Task { await claude.install() } }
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
    /// G4: false until the page ticks this row in; its glyph waits small and clear until then.
    var revealed = true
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
        case .off, .optional: AnyShapeStyle(ReaderTheme.muted)
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.row) {
            Image(systemName: symbol)
                .imageScale(.large)
                .foregroundStyle(tint)
                .scaleEffect(revealed ? 1 : MotionToken.statusGlyphFrom)
                .opacity(revealed ? 1 : 0)
                .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: revealed)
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
                    .foregroundStyle(ReaderTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .animation(Theme.Motion.crossfade, value: row.detail)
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
                    .foregroundStyle(ReaderTheme.muted)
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
