import AppKit
import SwiftUI
import WorklensCore

/// Settings → Usage's plan cards (C1): how full your Claude plan is, window by window, read from
/// the last call (`ClaudePlanReading`), with a handle on each bar for where Daytrace stops in it.
///
/// C6: a strip at the top says when Daytrace is leaving the plan to you or the plan is at its
/// limit, in the words Settings → Connections uses, and goes when the window resets. "Live" beats
/// each time a summary lands while the page is open.
///
/// A handle's value is saved on release only, since a save rebuilds the summarizers.
struct ClaudePlanCard: View {
    @ObservedObject var model: AppModel
    let range: UsageSummary.Range
    /// UX 59: whether the windows fill in: the first visit to Usage only.
    let opens: Bool
    @State private var raised = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Each handle's stop while it is held, and after it is let go until the saved value comes
    /// back from the reload. Dropping it at once showed the old value for the length of the
    /// reload, so the knob sprang back to it and then forward again.
    @State private var draft: [PlanWindow: PlanStop] = [:]
    /// The stops last written to the file, until the reload brings them back. The loaded config
    /// trails a save by a moment, so comparing a release with it alone missed a quick drag back:
    /// 80 → 70 saved 70, and a release on 80 before the reload looked like no change.
    @State private var written: [PlanWindow: PlanStop] = [:]

    /// The stops shown: the saved ones, under any still held.
    private var stops: PlanStops {
        draft.reduce(into: model.config.planStops) { $0[$1.key] = $1.value }
    }

    var body: some View {
        // Re-read every quarter minute, so a window that resets while the page is open turns
        // into its stale sentence, and its strip goes, without waiting for a call.
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let strip = PlanMeter.strip(model.summaryRowProblem(.claude))
            PlanCardFrame(
                brand: .claude, title: String(localized: "Your Claude plan", comment: "Usage card"),
                accessory: { LiveBadge(beat: summariesToday) }
            ) {
                if let strip {
                    PlanStatusStrip(strip: strip) { model.openTroubleshooting(strip.help) }
                        .transition(Theme.Motion.transition(
                            .move(edge: .top).combined(with: .opacity), reduceMotion: reduceMotion))
                }
                if let meter = PlanMeter.claude(
                    model.claudePlan, model: model.config.claudeSummaryModel, stops: stops,
                    next: SummaryNotices.next(
                        after: .claude, order: SummaryProviders.effective(model.config),
                        skips: model.summarySkips, now: context.date),
                    sayWhy: strip == nil, now: context.date,
                    timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent
                ) {
                    ForEach(meter.windows) { window in
                        PlanWindowRow(
                            window: window, enabled: window.setting.map { !model.isSettingLocked($0.key) } ?? false,
                            opens: opens,
                            onChange: { stop in window.setting.map { draft[$0] = stop } },
                            onCommit: { stop in window.setting.map { commit($0, stop) } }
                        )
                        if let note = window.setting.flatMap({ model.settingNote($0.key) }) {
                            Text(note.text)
                                .font(ReaderTheme.Size.small)
                                .foregroundStyle(note.tone == .attention ? ReaderTheme.warn : ReaderTheme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 4)
                        }
                    }
                    Text(meter.footnote)
                        .font(ReaderTheme.Size.chip)
                        .foregroundStyle(ReaderTheme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                } else {
                    Text(PlanMeter.noReading)
                        .font(ReaderTheme.Size.rowDetail)
                        .foregroundStyle(ReaderTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                }
                ServiceLineView(model: model, provider: SummaryProvider.claude.rawValue, range: range, raised: $raised)
            }
            .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: strip)
        }
        .zIndex(raised ? 1 : 0)
        // The reload that follows a save lands a moment later; the held stop gives way only then.
        .onChange(of: model.config.planStops) { _, saved in
            for window in PlanWindow.allCases {
                if draft[window] == saved[window] { draft[window] = nil }
                if written[window] == saved[window] { written[window] = nil }
            }
        }
    }

    /// How long a saved stop is held if no reload brings it back as a change (a refused reload,
    /// or a drag back to the value already loaded).
    private static let draftHold: Duration = .seconds(5)

    /// Saves a handle's stop, once, as it is let go. The reload hands the summarizers the new stop
    /// and rebuilds nothing (`ConfigReload.onlyPlanStopsChanged`): the handle is still on its way
    /// when it lands, and a rebuild held the window still for half a second. Says "Saved" like every Settings change.
    /// The stop stays drawn until the reload brings the saved value back.
    private func commit(_ window: PlanWindow, _ stop: PlanStop) {
        // What the file holds now: the last stop written if its reload has not landed yet.
        guard stop != (written[window] ?? model.config.planStops[window]) else {
            if written[window] == nil { draft[window] = nil }
            return
        }
        draft[window] = stop
        let writes = PlanStops.writes(window, to: stop, in: model.config, weekWritten: written[.week] != nil)
        guard model.saveSettings(writes, as: nil) else {
            draft[window] = nil
            return
        }
        written[window] = stop
        // A reload that brings back the value already loaded changes nothing, so the held stop
        // and the record also give way after a while on their own.
        Task { @MainActor in
            try? await Task.sleep(for: Self.draftHold)
            if draft[window] == stop { draft[window] = nil }
            if written[window] == stop { written[window] = nil }
        }
    }

    /// Screenshots summarized today, every way: what makes "Live" beat.
    private var summariesToday: Int {
        model.summaryUsageToday.values.reduce(0) { $0 + $1.screenshots }
    }
}

/// The plan's status, pinned under the card's title: soft terracotta while Daytrace leaves the
/// plan to you, warn when the plan is at its limit.
private struct PlanStatusStrip: View {
    let strip: PlanMeter.Strip
    let learnMore: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: strip.kind == .limit ? "exclamationmark.triangle" : "info.circle")
                .font(ReaderTheme.Size.rowDetail)
                .accessibilityHidden(true)
            ControlsRow(alignment: .firstTextBaseline, spacing: 8, minimumText: 180) {
                Text(strip.text)
                    .font(ReaderTheme.Size.rowDetail)
                    .fixedSize(horizontal: false, vertical: true)
            } controls: {
                Button(String(localized: "Learn more\u{2026}", comment: "Button"), action: learnMore)
                    .buttonStyle(.settingsLink)
                    .font(ReaderTheme.Size.rowDetail)
            }
        }
        .foregroundStyle(strip.kind == .limit ? ReaderTheme.warn : ReaderTheme.accentInk)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: ReaderTheme.Radius.field)
                .fill(strip.kind == .limit ? ReaderTheme.warn.opacity(0.13) : ReaderTheme.accentSoft)
        )
        .padding(.top, 10)
        .accessibilityElement(children: .combine)
    }
}

/// "Live", with a dot that sends out one ring each time `beat` goes up. Still under Reduce Motion.
private struct LiveBadge: View {
    let beat: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0 as a ring leaves the dot, 1 once it has faded out: at rest there is no ring.
    @State private var phase: CGFloat = 1

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(ReaderTheme.ok)
                .frame(width: 7, height: 7)
                .background(
                    Circle()
                        .stroke(ReaderTheme.ok.opacity(0.6 * (1 - phase)), lineWidth: 1.5)
                        .scaleEffect(1 + 2.2 * phase)
                )
            Text(String(localized: "Live", comment: "Usage card: the page updates while open"))
                .font(ReaderTheme.Size.chip)
                .foregroundStyle(ReaderTheme.faint)
        }
        .help(String(localized: "This page updates while it is open.", comment: "Tooltip"))
        .onChange(of: beat) { old, new in
            guard new > old, !reduceMotion else { return }
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) { phase = 0 }
            // A ring spreading and fading is its own motion, like the tour's pulse: none of the
            // tokens is a 0.9 s fade-out.
            DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.9)) { phase = 1 } }
        }
    }
}

/// C7, UX 39: your ChatGPT plan. `codex exec` reports no plan windows, so there is no meter; an
/// info mark by the title says why, and after the plan says it is at its limit, a line says when
/// Daytrace tries again. No percentage and no estimate.
struct CodexPlanCard: View {
    @ObservedObject var model: AppModel
    let range: UsageSummary.Range
    @State private var raised = false
    @State private var explaining = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let limit = PlanMeter.codexLimitLine(
                skips: model.summarySkips, now: context.date,
                timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent
            )
            PlanCardFrame(
                brand: .openAI, title: String(localized: "Your ChatGPT plan", comment: "Usage card"),
                accessory: { notShared }
            ) {
                if let limit {
                    Label {
                        Text(limit)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                    }
                    .font(ReaderTheme.Size.small)
                    .foregroundStyle(ReaderTheme.warn)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                    .transition(.opacity)
                }
                ServiceLineView(model: model, provider: SummaryProvider.codex.rawValue, range: range, raised: $raised)
            }
            .animation(Theme.Motion.animation(.layout, reduceMotion: reduceMotion), value: limit)
        }
        .zIndex(raised || explaining ? 1 : 0)
    }

    private var notShared: some View {
        Image(systemName: "info.circle")
            .font(ReaderTheme.Size.rowDetail)
            .foregroundStyle(ReaderTheme.faint)
            .contentShape(Rectangle())
            .onHover { explaining = $0 }
            .overlay(alignment: .topTrailing) {
                if explaining {
                    ReaderTooltip(title: PlanMeter.codexNotShared, value: "")
                        .fixedSize()
                        .alignmentGuide(.top) { _ in -22 }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(Theme.Motion.animation(.hover, reduceMotion: reduceMotion), value: explaining)
            .accessibilityElement()
            .accessibilityLabel(PlanMeter.codexNotShared)
    }
}

/// The boxed card a plan sits in: its brand mark and name, then whatever it shows.
struct PlanCardFrame<Content: View, Accessory: View>: View {
    /// None for a summarizer Daytrace has no mark for.
    let brand: BrandMark?
    let title: String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(
        brand: BrandMark?, title: String,
        @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content
    ) {
        self.brand = brand
        self.title = title
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let brand {
                    Image(nsImage: brand.image)
                        .resizable()
                        .renderingMode(brand.isTemplate ? .template : .original)
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 16, height: 16)
                        .foregroundStyle(ReaderTheme.text)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(ReaderTheme.Size.rowTitle.weight(.semibold))
                    .foregroundStyle(ReaderTheme.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                accessory
            }
            content
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: ReaderTheme.Radius.card).fill(ReaderTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: ReaderTheme.Radius.card).strokeBorder(ReaderTheme.line))
        .accessibilityElement(children: .contain)
    }
}

extension PlanCardFrame where Accessory == EmptyView {
    init(brand: BrandMark?, title: String, @ViewBuilder content: () -> Content) {
        self.init(brand: brand, title: title, accessory: { EmptyView() }, content: content)
    }
}

/// One window: its name and how much is used, where Daytrace stops in it, the bar with its handle,
/// and when it resets. A new reading rolls the figure, slides the fill, and floats the change
/// beside the figure.
private struct PlanWindowRow: View {
    let window: PlanMeter.Window
    /// Whether the handle can move; false while its setting is locked by a file.
    let enabled: Bool
    let onChange: (PlanStop) -> Void
    let onCommit: (PlanStop) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Bool
    @State private var delta: Int?

    init(
        window: PlanMeter.Window, enabled: Bool, opens: Bool,
        onChange: @escaping (PlanStop) -> Void, onCommit: @escaping (PlanStop) -> Void
    ) {
        self.window = window
        self.enabled = enabled
        self.onChange = onChange
        self.onCommit = onCommit
        _shown = State(initialValue: !opens)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(window.label)
                    .font(ReaderTheme.Size.control)
                    .foregroundStyle(ReaderTheme.text)
                Text(window.value)
                    .font(ReaderTheme.Size.control.weight(window.stale ? .medium : .semibold))
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                    .contentTransition(reduceMotion ? .opacity : .numericText(value: window.fraction))
                if let delta {
                    Text(delta > 0 ? "+\(delta)" : "\(delta)")
                        .font(ReaderTheme.Size.axis.weight(.semibold))
                        .foregroundStyle(ReaderTheme.accentInk)
                        .monospacedDigit()
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 4)),
                            removal: .opacity.combined(with: .offset(y: -6))
                        ))
                }
                Spacer(minLength: 0)
                if let stopLabel {
                    Text(stopLabel)
                        .font(ReaderTheme.Size.control)
                        .monospacedDigit()
                        .foregroundStyle(ReaderTheme.muted)
                }
            }
            if window.setting != nil, let stop = window.stop {
                PlanStopBar(
                    window: window, fraction: shown ? window.fraction : 0, stop: stop,
                    enabled: enabled, onChange: onChange, onCommit: onCommit
                )
                .padding(.top, 1)
            } else {
                PlanMeterBar(
                    fraction: shown ? window.fraction : 0, threshold: window.threshold, tick: true, stale: window.stale
                )
                .padding(.vertical, 8)
            }
            Text(window.line)
                .foregroundStyle(ReaderTheme.muted)
                .font(ReaderTheme.Size.small)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 17, alignment: .topLeading)
                .padding(.top, window.setting == nil ? 0 : 3)
        }
        .padding(.top, 14)
        .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: window.fraction)
        .animation(Theme.Motion.animation(.number, reduceMotion: reduceMotion), value: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(window.label)
        .accessibilityValue([window.value, stopLabel, window.line].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAdjustableAction { direction in
            guard enabled, let stop = window.stop else { return }
            switch direction {
            case .increment: onCommit(PlanThreshold.step(from: stop, by: 1))
            case .decrement: onCommit(PlanThreshold.step(from: stop, by: -1))
            @unknown default: break
            }
        }
        .onAppear {
            // The meters fill in on the first visit (UX 59); under Reduce Motion they are simply there.
            guard !shown else { return }
            if reduceMotion { shown = true } else { DispatchQueue.main.async { shown = true } }
        }
        .onChange(of: window.fraction) { old, new in
            guard !reduceMotion, !window.stale else { return }
            let change = Int((new * 100).rounded()) - Int((old * 100).rounded())
            guard change != 0 else { return }
            withAnimation(Theme.Motion.lift) { delta = change }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                withAnimation(Theme.Motion.crossfade) { if delta == change { delta = nil } }
            }
        }
    }

    private var stopLabel: String? {
        window.stop.map { PlanThreshold.label($0, locale: .autoupdatingCurrent) }
    }

    private var valueColor: Color {
        if window.stale { return ReaderTheme.faint }
        return window.atStop ? ReaderTheme.warn : ReaderTheme.text
    }
}

/// An 8 pt track: terracotta up to the stop, hatched warn past it, and faint stripes on the share
/// left out. A stale window is an empty dashed outline: its use since the reset is unknown.
private struct PlanMeterBar: View {
    let fraction: Double
    let threshold: Double?
    /// A line at the stop, for a bar with no handle to show it.
    var tick = false
    var stale = false

    static let height: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let cut = threshold ?? 1
            ZStack(alignment: .leading) {
                if stale {
                    Capsule()
                        .strokeBorder(ReaderTheme.faint, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                } else {
                    Capsule().fill(ReaderTheme.line)
                    // C5: past the stop, faint stripes: the share left for your own work.
                    // Both hatches are drawn once, the length of the track, and uncovered from the
                    // stop on: every edge at the stop is then the one moving value, so it keeps
                    // up with the handle, and no stripe is redrawn on the way.
                    ZoneHatch()
                        .mask(alignment: .leading) { Rectangle().offset(x: width * cut) }
                    // One clipped strip, so the fill and the hatch read as one bar with round ends.
                    ZStack(alignment: .leading) {
                        Rectangle().fill(ReaderTheme.accent)
                            .frame(width: width * cut)
                        HatchFill()
                            .mask(alignment: .leading) { Rectangle().offset(x: width * cut) }
                    }
                    .frame(width: width, alignment: .leading)
                    .mask(alignment: .leading) { Capsule().frame(width: width * fraction) }
                }
            }
            .frame(width: width, height: Self.height, alignment: .leading)
            // The track's own round end clips the stripes past the stop.
            .clipShape(Capsule())
            // An overlay: inside the stack, a height of its own would stretch the capsules.
            .overlay(alignment: .leading) {
                if tick, let threshold {
                    Rectangle()
                        .fill(ReaderTheme.text.opacity(stale ? 0.25 : 0.55))
                        .frame(width: 2, height: Self.height)
                        .offset(x: width * threshold - 1)
                }
            }
        }
        .frame(height: Self.height)
        .accessibilityHidden(true)
    }
}

/// The part of a window past the stop: diagonal warn stripes.
private struct HatchFill: View {
    var body: some View {
        Canvas { context, size in
            // The stripes start a height before the left edge to meet it at a slant; keep them
            // inside, or they run over the fill beside this strip.
            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ReaderTheme.warn.opacity(0.62)))
            var stripes = Path()
            var x: CGFloat = -size.height
            while x < size.width + size.height {
                stripes.move(to: CGPoint(x: x, y: size.height))
                stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 6
            }
            context.stroke(stripes, with: .color(ReaderTheme.warn), lineWidth: 3)
        }
    }
}

/// The share of a window past the stop, left for your own work (C5): faint diagonal stripes
/// on the track, under any fill.
private struct ZoneHatch: View {
    var body: some View {
        Canvas { context, size in
            // The stripes start a height before the left edge to meet it at a slant; keep them
            // inside, or they run over the fill beside this strip.
            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            var stripes = Path()
            var x: CGFloat = -size.height
            while x < size.width + size.height {
                stripes.move(to: CGPoint(x: x, y: size.height))
                stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 5
            }
            context.stroke(stripes, with: .color(ReaderTheme.muted.opacity(0.3)), lineWidth: 2)
        }
    }
}

/// A window's bar with the handle that sets where Daytrace stops in it. The handle goes through
/// `PlanThreshold.stops` with a tick of the trackpad, follows a drag or a click anywhere on the
/// bar, and is saved only when let go. At the end of the bar, a click on it switches between
/// stopping here and no stop (`PlanHandlePress`). The arrow keys, Home and End move it too, and
/// save at once; VoiceOver adjusts it on the row.
private struct PlanStopBar: View {
    let window: PlanMeter.Window
    let fraction: Double
    /// The stop shown: the held one while dragging, else the saved one.
    let stop: PlanStop
    let enabled: Bool
    let onChange: (PlanStop) -> Void
    let onCommit: (PlanStop) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var press: PlanHandlePress?
    /// Down while the button is: a drag the system takes away ends here without `onEnded`.
    @GestureState private var pressing = false
    @State private var hovered = false
    @State private var overKnob = false
    @FocusState private var focused: Bool

    private static let knob = CGFloat(PlanThreshold.knobRadius * 2)
    private static let height: CGFloat = 22
    private static let barTop = (height - PlanMeterBar.height) / 2

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let knobX = PlanThreshold.position(Double(stop.percent), width: width)
            ZStack(alignment: .topLeading) {
                PlanMeterBar(fraction: fraction, threshold: window.threshold, stale: window.stale)
                    .offset(y: Self.barTop)
                ForEach(PlanThreshold.stops.dropLast(), id: \.self) { mark in
                    Rectangle().fill(ReaderTheme.text.opacity(0.26))
                        .frame(width: 2, height: PlanMeterBar.height)
                        .offset(x: width * CGFloat(mark) / 100 - 1, y: Self.barTop)
                }
                .opacity(enabled && (hovered || press != nil) ? 1 : 0)
                .animation(Theme.Motion.crossfade, value: hovered || press != nil)
                Circle()
                    .fill(ReaderTheme.surface)
                    .overlay(Circle().strokeBorder(enabled ? ReaderTheme.accent : ReaderTheme.faint, lineWidth: 2))
                    .background(Circle().stroke(ReaderTheme.accentSoft, lineWidth: focused ? 6 : 0))
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                    .frame(width: Self.knob, height: Self.knob)
                    .scaleEffect(knobScale)
                    // Before the offset, so it times the size alone. A click changes the size and
                    // the place at once, and around both it sent the knob ahead of the stripes.
                    .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.press), value: knobScale)
                    .offset(x: knobX - Self.knob / 2, y: (Self.height - Self.knob) / 2)
            }
            // The handle and the stripes go to the new stop together; at once under Reduce Motion.
            .animation(Theme.Motion.animation(reduceMotion: reduceMotion, Theme.Motion.select), value: stop)
            .frame(width: width, height: Self.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard enabled, case let .active(point) = phase else {
                    hovered = false
                    overKnob = false
                    return
                }
                hovered = true
                overKnob = abs(point.x - knobX) <= PlanThreshold.reach
            }
            .thresholdCursor(over: overKnob || press != nil, holding: press != nil)
            .gesture(drag(width: width), including: enabled ? .all : .none)
            .onChange(of: pressing) { _, down in
                // A turn later, so a press that was let go has already been through `onEnded`.
                if !down { DispatchQueue.main.async { if !pressing { abandon() } } }
            }
        }
        .frame(height: Self.height)
        .focusable(enabled)
        .focused($focused)
        .focusEffectDisabled()
        .help(enabled && stop.percent == 100
            ? String(localized: "Click the handle to switch between stopping here and no stop.", comment: "Usage: tooltip on a plan bar")
            : "")
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { press in
            let next: PlanStop = switch press.key {
            case .leftArrow, .downArrow: PlanThreshold.step(from: stop, by: -1)
            case .rightArrow, .upArrow: PlanThreshold.step(from: stop, by: 1)
            case .home: .at(PlanThreshold.stops[0])
            default: .at(100)
            }
            move(to: next)
            onCommit(next)
            return .handled
        }
    }

    private var knobScale: CGFloat {
        if reduceMotion || !enabled { return 1 }
        return press != nil ? 1.25 : hovered ? 1.12 : 1
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($pressing) { _, down, _ in down = true }
            .onChanged { gesture in
                var now = press ?? PlanHandlePress(x: gesture.startLocation.x, width: width, stop: stop)
                now.move(x: gesture.location.x, width: width)
                press = now
                focused = true
                move(to: now.stop)
            }
            .onEnded { _ in
                guard let released = press?.released else { return }
                press = nil
                move(to: released)
                // The card saves only a change, and lets go of the held stop either way.
                onCommit(released)
            }
    }

    /// The press ended without being let go: back to the stop it began on, with nothing saved.
    private func abandon() {
        guard let start = press?.start else { return }
        press = nil
        onCommit(start)
    }

    /// Shows a new stop, with a tick of the trackpad; nothing is saved here.
    private func move(to next: PlanStop) {
        guard next != stop else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        onChange(next)
    }
}

extension View {
    /// The open hand over the knob, closed while it is held (macOS 15 and later).
    @ViewBuilder
    fileprivate func thresholdCursor(over: Bool, holding: Bool) -> some View {
        if #available(macOS 15.0, *) {
            pointerStyle(over ? (holding ? .grabActive : .grabIdle) : nil)
        } else {
            self
        }
    }
}
