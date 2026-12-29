import SwiftUI
import WorklensCore

/// The welcome window: the five steps of a new install (#131, #232, #352, #357, G1).
///
/// Before it, a new install's first act was a notifications dialog nobody had asked for, and
/// capture started by default before anything had said what is recorded. Now Daytrace starts
/// nothing of its own accord: the launch gate in `AppModel.startSetupIfNeeded()` holds the
/// scheduler, and it is released when the last page's **Show me around** or **Skip tour** is
/// pressed — or by the menu's "Start capturing", which does the same thing from the other side.
///
/// **What G1 changed.** Six pages became four: Welcome, Screen Recording, How Daytrace
/// summarizes, Ready. #357 had put a light-or-dark page first and a tour page third that could
/// only be left through a seven-card tour, so Screen Recording was the eleventh screen. The
/// appearance choice is a small Light, Dark, System control on the Welcome page now, beside the
/// sample week drawing itself, and the tour is offered on the last page, after setup is done.
///
/// **What #232 changed.** None of the pages is a `Form`: a grouped settings form is what you
/// show somebody who already uses the app, not somebody meeting it. The optional grants are one
/// sentence on the last page, pointing at Settings.
///
/// The window is the same idiom as the reader (#134): a `Window(id:)` scene in `WorklensApp`,
/// fronted through `AppModel.openWindow(id:)`. Nothing here is an `NSWindowController`.
struct SetupWindowView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// G3: the keys page's open tile, which the footer's primary button names.
    @StateObject private var keysChoice = SetupKeysChoice()
    /// G4: the window this view is in, so finishing can fade it out over the reader.
    @State private var window: NSWindow?
    /// The calendar page's, held here because the footer and the Ready page read it too.
    @StateObject private var integrations: IntegrationsModel
    /// G5: which way the last move went, `1` for Continue and `-1` for Back, so the pages push
    /// the right way. Set a turn before the page changes (see `step(to:)`).
    @State private var direction = 1
    /// H4: the Login Items sheet after the Ready page's buttons, when macOS holds the new login
    /// item off, and the finish it holds back until the sheet is answered.
    @State private var askingLoginItems = false
    @State private var pendingFinish: (() -> Void)?

    init(model: AppModel) {
        self.model = model
        _integrations = StateObject(wrappedValue: IntegrationsModel(app: model))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            SetupRule()
            // G5: the page pushes in from the side it comes from. The ZStack keeps the leaving
            // page and the arriving one on top of each other while they cross.
            ZStack {
                page
                    .id(model.setupPage)
                    .transition(push(lag: SetupPageMotion.bodyLag))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            SetupRule()
            footer
        }
        // G5: the reader's ivory, not the system's grey: the window is the first thing a new
        // user sees, and the reader is what it introduces. Links, disclosure chevrons and
        // spinners take the accent ink rather than system blue.
        .background(ReaderTheme.canvas)
        .foregroundStyle(ReaderTheme.text)
        .tint(ReaderTheme.accentInk)
        // Fixed, not resizable: five pages of one column each, sized so page 1 needs no
        // scrolling on a laptop screen. `Theme.SetupWindow` owns both numbers.
        .frame(width: Theme.SetupWindow.minWidth, height: Theme.SetupWindow.idealHeight)
        .task {
            model.setupWindow(isVisible: true)
            // Every page reads a live permission state, and the window can have been open while
            // the user answered a dialog in System Settings.
            model.recheckPermissions()
            await integrations.refresh()
        }
        .onDisappear { model.setupWindow(isVisible: false) }
        .background(SetupWindowFinder(window: $window))
    }

    /// G4: the last page's two buttons fade the window out over the reader they open, rather than
    /// it vanishing. The fade is opacity only, so Reduce Motion keeps it, shorter. The window's
    /// alpha is put back once it is gone, so **Show welcome again** opens it whole.
    private func finish(_ action: () -> Void) {
        action()
        guard let window else { return dismiss() }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? MotionToken.reducedDuration : 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().alphaValue = 0
        } completionHandler: {
            Task { @MainActor in
                dismiss()
                window.alphaValue = 1
            }
        }
    }

    /// H4: the Ready page's two buttons apply the Open at Login switch (`SetupOpenAtLoginCard`)
    /// before they finish, and wait for the Login Items sheet when macOS asks for approval.
    private func finishReady(_ action: @escaping () -> Void) {
        if model.applySetupOpenAtLogin() {
            pendingFinish = action
            askingLoginItems = true
        } else {
            finish(action)
        }
    }

    // MARK: Chrome

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Space.row) {
            HStack(alignment: .center) {
                SetupStepIndicator(page: model.setupPage)
                Spacer(minLength: Theme.Space.row)
                // G6: what used to be a sentence under every page, as one pill that follows
                // the scheduler. The sentence is its hover text.
                if let badge = SetupCaptureBadge(
                    scheduler: model.state.scheduler, setupPending: model.setupPending)
                {
                    SetupCapturePill(badge: badge)
                }
            }
            // #246: one sentence above the heading of a page that was come back to after the
            // relaunch Screen Recording forces — the fact first, and nothing else changed.
            if let resumed = model.setupResumeNote {
                Text(resumed)
                    .font(Theme.Text.rowBody)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // G5: the heading and its line move as one, a beat ahead of the body.
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.setupPage.title)
                        .font(ReaderTheme.serif(Theme.SetupWindow.titleSize))
                        .accessibilityAddTraits(.isHeader)
                    Text(summary)
                        .font(Theme.Text.rowBody)
                        .foregroundStyle(ReaderTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(model.setupPage)
                .transition(push(lag: 0))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Space.pane)
        .padding(.vertical, Theme.Space.section)
        .clipped()
    }

    /// G5: the push a page and its heading make, from the right on Continue and from the left on
    /// Back, on the `entrance` spring; `lag` holds the arrival back so the heading leads. Under
    /// Reduce Motion it is the plain crossfade.
    private func push(lag: Double) -> AnyTransition {
        guard !reduceMotion else { return .opacity.animation(Theme.Motion.crossfade) }
        let slide = SetupPageMotion.slide * Double(direction)
        return .asymmetric(
            insertion: .offset(x: slide).combined(with: .opacity)
                .animation(Theme.Motion.entrance.delay(lag)),
            removal: .offset(x: -slide).combined(with: .opacity)
                .animation(Theme.Motion.entrance)
        )
    }

    /// The line under the heading. The keys page's says which plan it found signed in (G3).
    private var summary: String {
        model.setupPage == .keys
            ? SetupSummaryChoice.summary(model.summaryConnections)
            : model.setupPage.summary(for: model.setupProgress)
    }

    @ViewBuilder
    private var page: some View {
        switch model.setupPage {
        case .privacy: SetupWelcomePage(model: model)
        case .screenRecording: SetupScreenRecordingPage(model: model)
        case .keys: SetupKeysPage(model: model, choice: keysChoice)
        case .calendar: SetupCalendarPage(model: model, integrations: integrations)
        case .ready: SetupReadyPage(
                model: model, calendarConnected: integrations.calendarConnected,
                calendarAccounts: integrations.macAccounts.map(\.title))
        }
    }

    /// One primary button per page, a plain Back, and — where a page can be left with its
    /// question unanswered — one plain button that says so in its own words.
    private var footer: some View {
        VStack(alignment: .leading, spacing: Theme.Space.row) {
            HStack {
                // The first page has nothing behind it, so it has no Back at all (G1).
                if let previous = model.setupPage.previous {
                    Button(SetupCopy.backLabel) { step(to: previous) }
                        .buttonStyle(.settings)
                }
                Spacer()
                if let skip = model.setupSkipLabel(
                    for: model.setupPage, calendarConnected: integrations.calendarConnected),
                    let next = model.setupPage.next
                {
                    Button(skip) { step(to: next) }
                        .buttonStyle(.settings)
                }
                if model.setupPage == .ready {
                    // G1: the tour is offered here, after setup, and leads; finishing without
                    // it is the plain button. Either one finishes the window and starts capture.
                    // G4: Skip tour opens your own Today, waiting for your first summary.
                    // H4: either one applies the Ready page's login switch first; macOS usually
                    // holds a new login item off, and then the sheet below finishes the window.
                    Button(SetupCopy.skipTour) { finishReady(model.skipTourToToday) }
                        .buttonStyle(.settings)
                    Button(SetupCopy.showMeAround) { finishReady(model.showMeAround) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.setupPrimary)
                    .setupLoginItemsApproval(isPresented: $askingLoginItems, model: model) {
                        guard let action = pendingFinish else { return }
                        pendingFinish = nil
                        finish(action)
                    }
                } else if model.setupPage == .keys, let next = model.setupPage.next {
                    keysPrimary(then: next)
                } else if let next = model.setupPage.next {
                    Button(SetupCopy.continueLabel) { step(to: next) }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.setupPrimary)
                        .disabled(!model.setupCanContinue(
                            from: model.setupPage, calendarConnected: integrations.calendarConnected))
                }
            }
        }
        .padding(.horizontal, Theme.Space.pane)
        .padding(.vertical, Theme.Space.section)
    }

    /// G3: **Use my Claude plan** connects the open tile and moves on, in one press; the label
    /// follows the open tile. Connecting starts sending screenshots to that company, so it
    /// takes this press, or a sign-in whose command you copied from the tile (UX 40).
    /// A refusal stays on the page, where the tile now says why.
    private func keysPrimary(then next: SetupPage) -> some View {
        let selected = model.summaryConnections.first { $0.provider == keysChoice.selected }
        let primary = SetupSummaryChoice.primary(
            selected: selected,
            anyConnected: SetupSummaryChoice.anyConnected(
                model.summaryConnections, geminiRefused: keysChoice.geminiRefused),
            geminiRefused: keysChoice.geminiRefused)
        return Button {
            guard let provider = primary.connects else { return step(to: next) }
            keysChoice.connecting = true
            Task {
                let connected = await model.connectSummaryProvider(provider)
                keysChoice.connecting = false
                if connected { step(to: next) }
            }
        } label: {
            Text(keysChoice.connecting ? SetupSummaryChoice.connecting : primary.label)
                .contentTransition(.opacity)
        }
        .keyboardShortcut(.defaultAction)
        .buttonStyle(.setupPrimary)
        .disabled(!primary.enabled || keysChoice.connecting)
        .animation(Theme.Motion.crossfade, value: primary.label)
    }

    private func step(to page: SetupPage?) {
        guard let page else { return }
        // Each page shows a live grant, and the answer may have been given in System Settings
        // while this window sat there.
        model.recheckPermissions()
        // G5: the direction is set first and the page changes a turn later. A leaving page keeps
        // the transition it was last drawn with, so setting both in one update would send it out
        // the way the previous move went.
        let way = SetupPageMotion.direction(from: model.setupPage, to: page)
        if way != 0, way != direction {
            direction = way
            DispatchQueue.main.async { move(to: page) }
        } else {
            move(to: page)
        }
    }

    private func move(to page: SetupPage) {
        // #246: `setupMove` writes the page name to `app_state`, so the relaunch macOS forces
        // for Screen Recording comes back here rather than to page one.
        withAnimation(Theme.Motion.animation(.entrance, reduceMotion: reduceMotion)) {
            model.setupMove(to: page)
        }
    }
}

/// Where you are, as one dot per page.
///
/// Drawn rather than written: "Step 2 of 5: Screen Recording" is above every page as its own
/// heading already, and a second copy of it in words is chrome. The sentence survives as the
/// accessibility label, so nothing is lost to VoiceOver. The dots scale with the user's text
/// size — #237's rule against hand-set point sizes is about type, and a dot that ignores Larger
/// Text is the same mistake in another shape.
struct SetupStepIndicator: View {
    let page: SetupPage
    @ScaledMetric(relativeTo: .caption) private var dot: CGFloat = 6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: dot - 1) {
            ForEach(SetupPage.allCases) { each in
                let state = SetupPageMotion.dot(each, current: page)
                // G5: the current page's dot stretches into a capsule and the stretch glides to
                // the next dot on the `select` spring; pages behind fill with the accent.
                Capsule()
                    .fill(color(state))
                    .frame(
                        width: state == .current ? dot * SetupPageMotion.currentDotStretch : dot,
                        height: dot)
            }
        }
        // Under Reduce Motion the capsule moves at once rather than sliding.
        .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select), value: page)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(page.stepLine)
    }

    private func color(_ state: SetupPageMotion.Dot) -> Color {
        switch state {
        case .done: ReaderTheme.accent
        case .current: ReaderTheme.accentInk
        case .ahead: ReaderTheme.bar
        }
    }
}

/// G5: the one-point line between the window's header, page and footer, in the reader's colour.
struct SetupRule: View {
    var body: some View {
        Rectangle().fill(ReaderTheme.line).frame(height: 1)
    }
}

/// G5: a card on the welcome window, the way the reader draws one: a white (in Dark, raised)
/// surface, a one-point line and the card radius.
struct SetupCard: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: ReaderTheme.Radius.card)
        content
            .padding(Theme.Space.section)
            .background(ReaderTheme.surface, in: shape)
            .overlay(shape.strokeBorder(ReaderTheme.line, lineWidth: 1))
    }
}

extension View {
    func setupCard() -> some View { modifier(SetupCard()) }
}

/// G5: a sentence on a soft wash, in place of Settings' system-coloured note: the accent ink on
/// its soft wash for something to act on, the reader's green for done, muted on the list colour
/// otherwise.
struct SetupNote: View {
    let text: String
    var level: StatusLevel = .neutral

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: Theme.Symbols.status(level))
        }
        .font(Theme.Text.metadata)
        .foregroundStyle(colors.ink)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colors.wash, in: RoundedRectangle(cornerRadius: ReaderTheme.Radius.field))
    }

    private var colors: (ink: Color, wash: Color) {
        switch level {
        case .ok: (ReaderTheme.ok, ReaderTheme.okSoft)
        case .attention, .problem: (ReaderTheme.accentInk, ReaderTheme.accentSoft)
        case .neutral, .muted: (ReaderTheme.muted, ReaderTheme.list)
        }
    }
}

/// G5: the welcome window's primary button, a terracotta pill with white words. It brightens a
/// little under the pointer and dips to `MotionToken.pressScale` while held, on the `press`
/// spring; under Reduce Motion it only changes tone.
struct SetupPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SetupPrimaryBody(label: configuration.label, isPressed: configuration.isPressed)
    }
}

private struct SetupPrimaryBody<Label: View>: View {
    let label: Label
    let isPressed: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        label
            .font(ReaderTheme.Size.control.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 15)
            .padding(.vertical, 5)
            .background(Capsule().fill(isEnabled && isPressed ? ReaderTheme.accentInk : ReaderTheme.accent))
            .brightness(isEnabled && hovered && !isPressed ? 0.04 : 0)
            .contentShape(Capsule())
            .scaleEffect(Theme.Motion.pressScale(isEnabled && isPressed, reduceMotion: reduceMotion))
            .opacity(isEnabled ? 1 : 0.5)
            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: hovered)
            .animation(Theme.Motion.animation(.press, reduceMotion: reduceMotion), value: isPressed)
            .onHover { hovered = $0 }
    }
}

extension ButtonStyle where Self == SetupPrimaryButtonStyle {
    static var setupPrimary: SetupPrimaryButtonStyle { SetupPrimaryButtonStyle() }
}

/// A heading and its bullets. Page 1's full detail is the last thing still drawn this way.
struct SetupList: View {
    let title: String
    let items: [String]
    @ScaledMetric(relativeTo: .callout) private var bullet: CGFloat = 5

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.row) {
            Text(title)
                .font(Theme.Text.sectionHeader)
                .foregroundStyle(ReaderTheme.muted)
                .accessibilityAddTraits(.isHeader)
            ForEach(items, id: \.self) { item in
                Label {
                    Text(item).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Circle()
                        .fill(ReaderTheme.faint)
                        .frame(width: bullet, height: bullet)
                        .padding(.top, Theme.Space.row)
                }
                .font(Theme.Text.rowBody)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The header's capture pill (G6): a pause glyph and "Not capturing yet" while the launch gate
/// holds the scheduler, a terracotta dot and "Capturing" once the loop is on, whether this
/// window started it or the menu did. The long sentence is the hover text and the spoken value.
struct SetupCapturePill: View {
    let badge: SetupCaptureBadge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var capturing: Bool { badge == .capturing }

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                if capturing {
                    Circle()
                        .fill(ReaderTheme.accent)
                        .frame(width: 7, height: 7)
                        .transition(Theme.Motion.transition(
                            .scale(scale: MotionToken.statusGlyphFrom).combined(with: .opacity),
                            reduceMotion: reduceMotion))
                } else {
                    Image(systemName: "pause.fill")
                        .imageScale(.small)
                        .transition(.opacity)
                }
            }
            Text(badge.label)
                .contentTransition(.opacity)
        }
        .font(ReaderTheme.Size.small.weight(.medium))
        .foregroundStyle(capturing ? ReaderTheme.accentInk : ReaderTheme.muted)
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background {
            Capsule().fill(capturing ? ReaderTheme.accentSoft : ReaderTheme.rail)
        }
        .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: badge)
        .help(badge.help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.label)
        .accessibilityValue(badge.help)
    }
}

/// G4: hands the hosting `NSWindow` to `SetupWindowView`, which SwiftUI's `Window` scene does not
/// expose, so finishing can fade it.
private struct SetupWindowFinder: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { window = view.window }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if nsView.window !== window { DispatchQueue.main.async { window = nsView.window } }
    }
}

extension Theme.SetupWindow {
    /// G5: the page heading, in the reader's serif a step under its own 32 pt page titles,
    /// which sit in a much wider column.
    static let titleSize: CGFloat = 26
}
