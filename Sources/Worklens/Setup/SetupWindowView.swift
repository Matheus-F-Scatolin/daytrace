import SwiftUI
import WorklensCore

/// The welcome window: the four steps of a new install (#131, #232, #352, #357, G1).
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

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        // Fixed, not resizable: four pages of one column each, sized so page 1 needs no
        // scrolling on a laptop screen. `Theme.SetupWindow` owns both numbers.
        .frame(width: Theme.SetupWindow.minWidth, height: Theme.SetupWindow.idealHeight)
        .task {
            model.setupWindow(isVisible: true)
            // Every page reads a live permission state, and the window can have been open while
            // the user answered a dialog in System Settings.
            model.recheckPermissions()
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
            Text(model.setupPage.title)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(summary)
                .font(Theme.Text.rowBody)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Space.pane)
        .padding(.vertical, Theme.Space.section)
        .background(.background)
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
        case .ready: SetupReadyPage(model: model)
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
                if let skip = model.setupSkipLabel(for: model.setupPage),
                    let next = model.setupPage.next
                {
                    Button(skip) { step(to: next) }
                        .buttonStyle(.settings)
                }
                if model.setupPage == .ready {
                    // G1: the tour is offered here, after setup, and leads; finishing without
                    // it is the plain button. Either one finishes the window and starts capture.
                    // G4: Skip tour opens your own Today, waiting for your first summary.
                    Button(SetupCopy.skipTour) { finish(model.skipTourToToday) }
                        .buttonStyle(.settings)
                    Button(SetupCopy.showMeAround) { finish(model.showMeAround) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.settingsPrimary)
                } else if model.setupPage == .keys, let next = model.setupPage.next {
                    keysPrimary(then: next)
                } else if let next = model.setupPage.next {
                    Button(SetupCopy.continueLabel) { step(to: next) }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.settingsPrimary)
                        .disabled(!model.setupCanContinue(from: model.setupPage))
                }
            }
        }
        .padding(.horizontal, Theme.Space.pane)
        .padding(.vertical, Theme.Space.section)
        .background(.background)
    }

    /// G3: **Use my Claude plan** connects the open tile and moves on, in one press; the label
    /// follows the open tile. Connecting stays this explicit press because it starts sending
    /// screenshots to that company. A refusal stays on the page, where the tile now says why.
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
        .buttonStyle(.settingsPrimary)
        .disabled(!primary.enabled || keysChoice.connecting)
        .animation(Theme.Motion.crossfade, value: primary.label)
    }

    private func step(to page: SetupPage?) {
        guard let page else { return }
        // Each page shows a live grant, and the answer may have been given in System Settings
        // while this window sat there.
        model.recheckPermissions()
        // #246: `setupMove` writes the page name to `app_state`, so the relaunch macOS forces
        // for Screen Recording comes back here rather than to page one.
        model.setupMove(to: page)
    }
}

/// Where you are, as one dot per page.
///
/// Drawn rather than written: "Step 2 of 4: Screen Recording" is above every page as its own
/// heading already, and a second copy of it in words is chrome. The sentence survives as the
/// accessibility label, so nothing is lost to VoiceOver. The dots scale with the user's text
/// size — #237's rule against hand-set point sizes is about type, and a dot that ignores Larger
/// Text is the same mistake in another shape.
struct SetupStepIndicator: View {
    let page: SetupPage
    @ScaledMetric(relativeTo: .caption) private var dot: CGFloat = 6

    var body: some View {
        HStack(spacing: Theme.Space.row) {
            ForEach(SetupPage.allCases) { each in
                Circle()
                    .fill(each == page ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary))
                    .frame(width: dot, height: dot)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(page.stepLine)
    }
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
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(items, id: \.self) { item in
                Label {
                    Text(item).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Circle()
                        .fill(.secondary)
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
        .foregroundStyle(capturing ? AnyShapeStyle(ReaderTheme.accentInk) : AnyShapeStyle(.secondary))
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background {
            Capsule().fill(capturing ? AnyShapeStyle(ReaderTheme.accentSoft) : AnyShapeStyle(.quaternary))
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
