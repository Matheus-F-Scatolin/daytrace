import AppKit
import SwiftUI
import WorklensCore

/// Settings, inside the reader (#286): the section list beside one page, where the reading pages
/// are when the rail's gear is lit. It replaced the separate Settings window, which duplicated
/// controls, leaked key names, and fought the reader for the front (#279).
///
/// Nothing on it has a Save button: every control writes through `AppModel.saveSetting`, which is
/// the `applySetting` path the old panes used, and a small check beside the control says it was
/// saved (D7). A removal gets a toast at the foot with Undo.
struct SettingsPage: View {
    @ObservedObject var model: AppModel
    let section: SettingsSection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Connections' panel of ways to summarize not in the order yet (A1), over the whole page.
    @State private var connectPanel = false

    var body: some View {
        HStack(spacing: 0) {
            SettingsSectionList(model: model, selected: section)
            ZStack {
                // A new section starts at its top, not at the old one's scroll offset: the page
                // is a new view each time. D6: the page you leave fades out, the next fades in
                // and its groups rise in turn (`SettingsRise`); a plain crossfade under Reduce
                // Motion.
                SettingsContent(model: model, section: section)
                    .id(section)
                    .transition(pageTransition)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(Theme.Motion.crossfade, value: section)
        }
        .environment(\.settingsSaved, model.settingsSaved)
        .overlay { SummaryConnectPanelLayer(model: model, shown: $connectPanel) }
        .overlay(alignment: .bottom) { SettingsToastView(toast: model.settingsToast, announce: model.settingsAnnounce) }
        .environment(\.summaryConnectPanel, $connectPanel)
        // Esc closes the panel first, then the newest thing open on the page, then leaves Settings.
        .background(SettingsEscape {
            if connectPanel {
                connectPanel = false
            } else if !SettingsEscapeStack.shared.pressTop() {
                model.closeSettings()
            }
        })
        .onChange(of: section) { _, _ in connectPanel = false }
    }
}

extension SettingsPage {
    private var pageTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: SettingsEntrance.incomingFade).delay(SettingsEntrance.outgoingFade)),
            removal: .opacity.animation(.easeOut(duration: SettingsEntrance.outgoingFade))
        )
    }
}

/// The toast's text, and a counter so the same sentence twice is two toasts. With `undo` it is
/// the interactive one (D7).
struct SettingsToast: Equatable {
    let id: Int
    let text: String
    /// Whether it was undone: a refusal is told by whoever refused, so VoiceOver never hears "Undone".
    var undo: (@MainActor () -> Bool)?

    static func == (lhs: SettingsToast, rhs: SettingsToast) -> Bool {
        lhs.id == rhs.id && lhs.text == rhs.text
    }
}

/// D7: the setting just saved, by the title of its row, and a counter so saving it twice shows the
/// check twice.
struct SettingsSaved: Equatable {
    let id: Int
    let label: String?
}

private struct SettingsSavedKey: EnvironmentKey {
    static let defaultValue: SettingsSaved? = nil
}

extension EnvironmentValues {
    var settingsSaved: SettingsSaved? {
        get { self[SettingsSavedKey.self] }
        set { self[SettingsSavedKey.self] = newValue }
    }
}

// MARK: - The section list

/// About 208 pt of text rows on a tone between the rail and the canvas: a serif "Settings", the
/// six sections, a hairline, Advanced in the muted colour, and "Esc to go back" at the foot.
struct SettingsSectionList: View {
    @ObservedObject var model: AppModel
    let selected: SettingsSection
    /// D3: the one selected fill, shared by every row, so it glides between them.
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(localized: "Settings", comment: "Settings heading"))
                .font(ReaderTheme.Size.listTitle)
                .foregroundStyle(ReaderTheme.text)
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 16)
                .accessibilityAddTraits(.isHeader)
            ForEach(SettingsSection.primary) { row($0) }
            SettingsHairline()
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            row(.advanced)
            Spacer(minLength: 0)
            Text(String(localized: "Esc to go back", comment: "Settings hint"))
                .font(ReaderTheme.Size.small)
                .foregroundStyle(ReaderTheme.faint)
                .padding(10)
        }
        .animation(Theme.Motion.animation(.select, reduceMotion: reduceMotion), value: selected)
        .padding(.horizontal, 14)
        .padding(.vertical, 18)
        .frame(width: ReaderTheme.listWidth, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(ReaderTheme.list)
        .overlay(alignment: .trailing) {
            Rectangle().fill(ReaderTheme.line).frame(width: 1).accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Settings sections", comment: "VoiceOver"))
    }

    private func row(_ section: SettingsSection) -> some View {
        SettingsSectionRow(
            title: section.title,
            isSelected: section == selected,
            isAdvanced: section == .advanced,
            needsYou: model.settingsNeedsYou == section,
            highlight: highlight
        ) {
            model.settingsSection = section
        }
    }
}

private struct SettingsSectionRow: View {
    let title: String
    let isSelected: Bool
    let isAdvanced: Bool
    let needsYou: Bool
    let highlight: Namespace.ID
    let action: () -> Void
    @State private var hovered = false
    @State private var pulses = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(isSelected ? ReaderTheme.Size.rowTitle.weight(.medium) : ReaderTheme.Size.rowTitle)
                    .foregroundStyle(isAdvanced && !isSelected ? ReaderTheme.muted : ReaderTheme.text)
                Spacer(minLength: 0)
                if needsYou {
                    Circle().fill(ReaderTheme.accent).frame(width: 6, height: 6)
                        // D6: pulses once when it first appears, so the eye finds it.
                        .keyframeAnimator(initialValue: 1.0, trigger: pulses) { dot, scale in
                            dot.scaleEffect(scale)
                        } keyframes: { _ in
                            KeyframeTrack {
                                CubicKeyframe(1.6, duration: 0.24)
                                CubicKeyframe(1, duration: 0.36)
                            }
                        }
                        .onAppear {
                            guard !reduceMotion else { return }
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(300))
                                pulses += 1
                            }
                        }
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                // D3: the hover wash fades in over 100 ms and out over 180 ms…
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.field)
                    .fill(ReaderTheme.active.opacity(hovered && !isSelected ? 0.55 : 0))
                    .animation(Theme.Motion.wash(entering: hovered, reduceMotion: reduceMotion), value: hovered)
            }
            .background {
                // …and the selected fill is one shape that slides to the row you pick.
                if isSelected {
                    RoundedRectangle(cornerRadius: ReaderTheme.Radius.field)
                        .fill(ReaderTheme.active)
                        .slidingSelection("settings.section", in: highlight, reduceMotion: reduceMotion)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(needsYou ? String(format: String(localized: "%@, needs you", comment: "VoiceOver"), title) : title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - The page

/// A centred column about 640 pt wide: the configuration banner when there is one, a serif page
/// title, then the section's groups.
private struct SettingsContent: View {
    @ObservedObject var model: AppModel
    let section: SettingsSection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// D6: the order this page's groups rise in. A page is a new view per section, so a new one.
    @State private var entrance = SettingsEntrance()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    // #126: one banner above whichever section is showing. While a configuration
                    // error stands every control below is drawing `Config.defaults()`.
                    ConfigBanner(model: model)
                    header
                    SettingsSectionView(model: model, section: section)
                }
                // A11: the notice slides down into place and folds away once the fault clears.
                .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: ConfigBanner.isShown(model.state))
                .frame(maxWidth: ReaderTheme.settingsColumnWidth, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.top, 26)
                .padding(.bottom, 56)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.automatic)
            .environment(\.settingsEntrance, entrance)
            .onAppear {
                scroll(proxy)
                // AppKit hands a fronted window's focus to its first text field, which would put
                // the caret in Usage's budget and take Esc away from going back. A page opens with
                // nothing focused; a click puts the caret where you want it.
                DispatchQueue.main.async { NSApp.keyWindow?.makeFirstResponder(nil) }
            }
            .onChange(of: model.settingsHighlight) { _, _ in scroll(proxy) }
            // F3: a row inside a section (one project) can ask the page to bring another row into
            // view; `SettingsAnchor` names sections only.
            .environment(\.settingsScrollTo, SettingsScrollTo { id, anchor in
                withAnimation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.layout)) {
                    proxy.scrollTo(id, anchor: anchor)
                }
            })
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(section.title)
                    .font(ReaderTheme.Size.pageTitle)
                    .foregroundStyle(ReaderTheme.text)
                    .accessibilityAddTraits(.isHeader)
                if section == .advanced {
                    Text(String(localized: "For tuning and troubleshooting. You rarely need these.", comment: "Settings subtitle"))
                        .font(ReaderTheme.Size.rowTitle)
                        .foregroundStyle(ReaderTheme.muted)
                }
            }
            Spacer(minLength: 0)
            // #153: every page names the page that explains it.
            Button(String(localized: "Learn more\u{2026}", comment: "Button")) { model.openHelp(section.helpDoc) }
                .buttonStyle(.settingsMutedLink)
        }
    }

    /// To the row a route named, once the page has laid it out.
    private func scroll(_ proxy: ScrollViewProxy) {
        guard let anchor = model.settingsHighlight, anchor.section == section else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            withAnimation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.layout)) {
                proxy.scrollTo(anchor, anchor: .center)
            }
        }
    }
}

/// Which section's page to draw.
struct SettingsSectionView: View {
    @ObservedObject var model: AppModel
    let section: SettingsSection

    var body: some View {
        switch section {
        case .general: GeneralSection(model: model)
        case .capture: CaptureSection(model: model)
        case .privacy: PrivacySection(model: model)
        case .projects: ProjectsSection(model: model)
        case .connections: ConnectionsSection(model: model)
        case .usage: UsageSection(model: model)
        case .advanced: AdvancedSection(model: model)
        }
    }
}

// MARK: - The toast

/// A one-line confirmation at the foot of the page for a moment, then gone: "Copied JSON",
/// "Claude connected". D7: after a removal it is the interactive one — "Took Slack off Never look
/// at · Undo" — held five seconds, paused while the pointer is on it, with a thin line under it
/// draining as the time runs out.
///
/// UX 25: the detail window shows its own at its foot, so the toast is handed in.
struct SettingsToastView: View {
    let toast: SettingsToast?
    let announce: (String) -> Void
    @State private var shown: SettingsToast?
    /// Seconds left on the clock, counted from `runningSince`; nil while it is paused.
    @State private var remaining: Double = 0
    @State private var runningSince: Date?
    @State private var generation = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The pointer is on Undo, so a press there is for the change the toast names.
    static var isOnUndo = false

    private static let plainHold = 1.8
    private static let undoHold = 5.0

    var body: some View {
        ZStack {
            if let shown {
                toast(shown)
                    .transition(Theme.Motion.transition(
                        .asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity.combined(with: .offset(y: 8))),
                        reduceMotion: reduceMotion))
            }
        }
        .padding(.bottom, 22)
        .padding(.horizontal, 16)
        .allowsHitTesting(shown?.undo != nil)
        .animation(Theme.Motion.animation(.lift, reduceMotion: reduceMotion), value: shown)
        .onChange(of: toast) { _, toast in
            guard let toast else { return }
            show(toast)
        }
    }

    private func toast(_ toast: SettingsToast) -> some View {
        HStack(spacing: 10) {
            Text(toast.text)
                .font(ReaderTheme.Size.control)
                .foregroundStyle(ReaderTheme.canvas)
                .lineLimit(1)
                .truncationMode(.tail)
            if toast.undo != nil {
                Button(String(localized: "Undo", comment: "Button")) { undo(toast) }
                    .buttonStyle(UndoButtonStyle())
                    .onHover { Self.isOnUndo = $0 }
                    .onDisappear { Self.isOnUndo = false }
                    .accessibilityLabel(L10n.format("Undo: %@", toast.text))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, toast.undo == nil ? 14 : 7)
        .padding(.vertical, toast.undo == nil ? 7 : 6)
        .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.railItem).fill(ReaderTheme.text))
        .overlay(alignment: .bottom) {
            if toast.undo != nil { drain }
        }
        .clipShape(RoundedRectangle(cornerRadius: ReaderTheme.Radius.railItem))
        .shadow(color: ReaderTheme.tooltipShadow, radius: 9, y: 6)
        .onHover { inside in inside ? pause() : resume() }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// The thin accent line under an Undo toast, as long as the time left.
    private var drain: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: runningSince == nil)) { context in
            let left = runningSince.map { max(0, remaining - context.date.timeIntervalSince($0)) } ?? remaining
            GeometryReader { proxy in
                Rectangle()
                    .fill(ReaderTheme.accent)
                    .frame(width: proxy.size.width * left / Self.undoHold)
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }

    private func show(_ toast: SettingsToast) {
        shown = toast
        remaining = toast.undo == nil ? Self.plainHold : Self.undoHold
        announce(toast.text)
        run()
    }

    /// Starts the clock on what is left; the toast goes when it runs out.
    private func run() {
        guard let toast = shown else { return }
        generation += 1
        let mine = generation
        runningSince = Date()
        let left = remaining
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(left))
            guard mine == generation, shown == toast else { return }
            shown = nil
            runningSince = nil
        }
    }

    /// The pointer is on an Undo toast: the clock and the line stop where they are.
    private func pause() {
        guard shown?.undo != nil, let since = runningSince else { return }
        generation += 1
        remaining = max(0, remaining - Date().timeIntervalSince(since))
        runningSince = nil
    }

    private func resume() {
        guard shown?.undo != nil, runningSince == nil else { return }
        run()
    }

    private func undo(_ toast: SettingsToast) {
        generation += 1
        shown = nil
        runningSince = nil
        if toast.undo?() == true { announce(String(localized: "Undone", comment: "VoiceOver")) }
    }
}

/// Undo on the dark toast: canvas-coloured semibold text on a faint canvas wash that deepens on
/// hover and shrinks a little when pressed.
private struct UndoButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        UndoButtonBody(configuration: configuration)
    }
}

private struct UndoButtonBody: View {
    let configuration: ButtonStyle.Configuration
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .font(ReaderTheme.Size.control.weight(.semibold))
            .foregroundStyle(ReaderTheme.canvas)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: ReaderTheme.Radius.tooltip)
                    .fill(ReaderTheme.canvas.opacity(hovered || configuration.isPressed ? 0.28 : 0.16))
            )
            .scaleEffect(Theme.Motion.pressScale(configuration.isPressed, reduceMotion: reduceMotion, to: 0.94))
            .animation(Theme.Motion.animation(.press, reduceMotion: reduceMotion), value: configuration.isPressed)
            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: hovered)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}

// MARK: - Esc

/// Esc closes what is open on the page (`SettingsEscapeStack`), then leaves Settings for the
/// reading place you came from, except while a text field, a shortcut recorder or a menu has the
/// key, where Esc already means something.
///
/// A local key monitor rather than a `.keyboardShortcut(.escape)` button: a key equivalent fires
/// before the focused field sees the key, so it would take Esc away from a half-typed key, and
/// from the recorder that uses it to cancel.
private struct SettingsEscape: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> EscapeView {
        let view = EscapeView()
        view.action = action
        return view
    }

    func updateNSView(_ view: EscapeView, context: Context) { view.action = action }

    final class EscapeView: NSView {
        var action: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      event.keyCode == 53, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty
                else { return event }
                // A field being typed in, or a control that wants Esc for itself.
                if window.firstResponder is NSText { return event }
                if let recorder = window.firstResponder as? HotkeyRecorder.RecorderView, recorder.isListening {
                    return event
                }
                if window.attachedSheet != nil { return event }
                // An open Settings menu takes Escape to close itself, not the page.
                if MainActor.assumeIsolated({ SettingsFloatingMenu.isOpen }) { return event }
                if MainActor.assumeIsolated({ SettingsEscapeHold.isHeld }) { return nil }
                self.action?()
                return nil
            }
        }

        override func removeFromSuperview() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            super.removeFromSuperview()
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}

// MARK: - Scrolling to a row

/// Brings the view carrying `.id(value)` on the current Settings page into view. A no-op outside
/// a Settings page.
struct SettingsScrollTo {
    let perform: (AnyHashable, UnitPoint?) -> Void

    init(_ perform: @escaping (AnyHashable, UnitPoint?) -> Void) { self.perform = perform }

    /// A nil anchor scrolls only as far as it takes to see the row, and not at all when it shows.
    func callAsFunction(_ id: some Hashable, anchor: UnitPoint? = .center) { perform(AnyHashable(id), anchor) }
}

private struct SettingsScrollToKey: EnvironmentKey {
    static let defaultValue = SettingsScrollTo { _, _ in }
}

extension EnvironmentValues {
    var settingsScrollTo: SettingsScrollTo {
        get { self[SettingsScrollToKey.self] }
        set { self[SettingsScrollToKey.self] = newValue }
    }
}
